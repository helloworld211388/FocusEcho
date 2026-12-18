import AppKit
import ApplicationServices
import ScreenCaptureKit
import Vision
import ImageIO
import UniformTypeIdentifiers

struct FrontWindow {
    let pid: pid_t
    let app: String
    let bundle: String

    @MainActor static func current(settings: Settings) -> FrontWindow? {
        guard let front = NSWorkspace.shared.frontmostApplication,
              front.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              front.activationPolicy == .regular, let name = front.localizedName,
              !settings.excludes(name, bundle: front.bundleIdentifier ?? "", url: front.bundleURL ?? front.executableURL),
              [CGEventType.keyDown, .leftMouseDown, .rightMouseDown, .mouseMoved, .scrollWheel].contains(where: {
                  CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) < 180
              })
        else { return nil }
        return FrontWindow(pid: front.processIdentifier, app: name, bundle: front.bundleIdentifier ?? "")
    }
}

// Read visible text, never a whole document, clipboard, keystrokes or secure fields.
private struct AccessibleText {
    var title = ""
    var lines: [String] = []
    var secure = false

    init(pid: pid_t, readLines: Bool = true) {
        guard AXIsProcessTrusted() else { return }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        func get(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
            return value
        }
        func element(_ key: String) -> AXUIElement? {
            guard let value = get(app, key), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
            return (value as! AXUIElement)
        }
        if let window = element(kAXFocusedWindowAttribute) {
            title = get(window, kAXTitleAttribute) as? String ?? ""
        }
        guard let focus = element(kAXFocusedUIElementAttribute) else { return }
        if get(focus, kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole {
            secure = true
            return
        }
        guard readLines, let value = get(focus, kAXVisibleCharacterRangeAttribute),
              CFGetTypeID(value) == AXValueGetTypeID() else { return }
        var range = CFRange()
        guard AXValueGetValue(value as! AXValue, .cfRange, &range), range.location >= 0, range.length > 0 else { return }
        range.location += max(0, range.length - 3200)
        range.length = min(range.length, 3200)
        var visible: CFTypeRef?
        guard let parameter = AXValueCreate(.cfRange, &range),
              AXUIElementCopyParameterizedAttributeValue(focus, kAXStringForRangeParameterizedAttribute as CFString,
                                                       parameter, &visible) == .success,
              let text = visible as? String else { return }
        lines = text.components(separatedBy: .newlines)
    }
}

enum LocalVision {
    static func thumbnail(_ image: CGImage) -> [UInt8] {
        let width = 128, height = 80
        var data = [UInt8](repeating: 0, count: width * height)
        data.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                    bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
            context?.interpolationQuality = .medium
            context?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return data
    }

    static func read(_ image: CGImage) throws -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        try VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap {
            guard let best = $0.topCandidates(1).first else { return nil }
            if best.confidence >= 0.35 { return best.string }
            // Vision often assigns low confidence to a correct Chinese label
            // adjacent to a sidebar icon. Keep it as a hint, not a firm fact.
            let han = best.string.unicodeScalars.filter { (0x4e00...0x9fff).contains($0.value) }
            return han.count >= 2 ? "≈" + best.string : nil
        }
    }
}

// Selected only for a single explicitly opted-in review. Never Codable.
struct VisualHint {
    let second: Int
    let jpeg: Data

    static func make(_ image: CGImage, second: Int) -> VisualHint? {
        let ratio = min(1, 1500 / CGFloat(max(image.width, image.height)))
        let width = Int(CGFloat(image.width) * ratio), height = Int(CGFloat(image.height) * ratio)
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let bytes = NSMutableData()
        guard let scaled = ctx.makeImage(),
              let target = CGImageDestinationCreateWithData(bytes, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(target, scaled, [kCGImageDestinationLossyCompressionQuality: 0.78] as CFDictionary)
        guard CGImageDestinationFinalize(target) else { return nil }
        return VisualHint(second: second, jpeg: bytes as Data)
    }
}

struct VisualBuffer {
    private(set) var hints: [VisualHint] = []

    mutating func add(_ item: VisualHint) {
        hints.append(item)
        if hints.count > 4 {
            let closest = (1...3).min { i, j in
                hints[i+1].second - hints[i-1].second < hints[j+1].second - hints[j-1].second
            }
            if let closest { hints.remove(at: closest) }
        }
    }
}

struct Reading {
    var moments: [Moment] = []
    let status: String
    var visual: VisualHint?
}

private struct ScreenReader {
    var gate = ChangeGate()
    var delta = TextDelta()
    var lastOCR: [String] = []
}

actor Reader {
    private var states: [CGDirectDisplayID: ScreenReader] = [:]
    private var fallback = TextDelta()

    private func snapshot(_ window: SCWindow) async throws -> CGImage {
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let config = SCStreamConfiguration()
        let size = window.frame.size
        let scale = min(CGFloat(filter.pointPixelScale), 2500 / max(size.width, size.height))
        config.width = max(1, Int(size.width * scale))
        config.height = max(1, Int(size.height * scale))
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    @MainActor private static func companion(_ pid: pid_t, settings: Settings) -> String? {
        guard pid != ProcessInfo.processInfo.processIdentifier,
              let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular,
              let name = app.localizedName,
              !settings.excludes(name, bundle: app.bundleIdentifier ?? "", url: app.bundleURL ?? app.executableURL)
        else { return nil }
        return name
    }

    private func read(_ window: SCWindow, target: CaptureTarget, app: String, title: String,
                      lines: [String], second: Int, hints: String, multi: Bool, visual: Bool) async throws -> Reading {
        let screen = target.screen
        let key = "\(window.windowID):\(target.ambient):\(title)"
        var state = states[screen.id] ?? ScreenReader()
        try Task.checkCancellation()
        var image = try await snapshot(window)
        try Task.checkCancellation()
        // A companion window can be partly offscreen or straddle two displays.
        if target.ambient && !screen.frame.contains(window.frame) {
            let visible = screen.frame.intersection(window.frame)
            let region = visible.offsetBy(dx: -window.frame.minX, dy: -window.frame.minY).applying(
                CGAffineTransform(scaleX: CGFloat(image.width) / window.frame.width,
                                  y: CGFloat(image.height) / window.frame.height))
            guard !visible.isNull, let part = image.cropping(to: region) else { return Reading(status: "") }
            image = part
        }
        var photo: VisualHint?
        if state.gate.wantsOCR(LocalVision.thumbnail(image), window: key, second: second) {
            state.lastOCR = try LocalVision.read(image)
            if visual && !target.ambient { photo = VisualHint.make(image, second: second) }
        }
        let sources = [lines.isEmpty ? nil : "AX", state.lastOCR.isEmpty ? nil : "OCR"].compactMap { $0 }
        let source = sources.isEmpty ? (title.isEmpty ? "应用" : "标题") : sources.joined(separator: " + ")
        let text = state.delta.excerpt(lines + state.lastOCR, in: key, hints: hints)
        states[screen.id] = state
        let event = Moment(second: second, app: app, window: title, excerpt: text, source: source,
                           display: multi ? target.display : nil, ambient: target.ambient)
        let status = sources.isEmpty ? "窗口暂未识别到文字" : "本机识别中"
        return Reading(moments: target.ambient && text.isEmpty ? [] : [event],
                       status: "\(app) · \(source) · \(status)", visual: photo)
    }

    func sample(_ front: FrontWindow, second: Int, hints: String, includeVisual: Bool, settings: Settings) async -> Reading {
        let ax = AccessibleText(pid: front.pid)
        let skipped = Reading(status: "已跳过私密窗口")
        guard !ax.secure, !Privacy.isPrivate(ax.title) else { return skipped }
        let multi = settings.multiDisplay == true
        var title = ax.title
        var status = "未授权屏幕录制"
        if CGPreflightScreenCaptureAccess() {
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                let screens = CaptureScreen.current(content.displays.map(\.displayID))
                let targets = CaptureTarget.select(screens: screens, stack: WindowLayer.ordered(), front: front.pid, multi: multi)
                states = states.filter { id, _ in targets.contains { $0.screen.id == id } }
                let windows = content.windows.filter { $0.windowLayer == 0 && $0.frame.width >= 100 && $0.frame.height >= 70 }
                if let focus = targets.first,
                   let window = windows.first(where: { $0.windowID == focus.id && $0.owningApplication?.processID == front.pid }) {
                    guard !Privacy.isPrivate(window.title ?? "") else { return skipped }
                    if title.isEmpty { title = window.title ?? "" }
                    var reading = try await read(window, target: focus, app: front.app, title: title, lines: ax.lines,
                                                 second: second, hints: hints, multi: multi, visual: includeVisual)
                    var count = 1
                    for target in targets.dropFirst() {
                        try Task.checkCancellation()
                        guard let other = windows.first(where: { $0.windowID == target.id }),
                              let pid = other.owningApplication?.processID,
                              let name = await Self.companion(pid, settings: settings),
                              !Privacy.isPrivate(other.title ?? "") else { continue }
                        let check = AccessibleText(pid: pid, readLines: false)
                        guard !check.secure, !Privacy.isPrivate(check.title) else { continue }
                        // Never attribute the focused AX text or the optional visual to another screen.
                        if let extra = try? await read(other, target: target, app: name, title: other.title ?? "",
                                                       lines: [], second: second, hints: hints, multi: multi, visual: false) {
                            reading.moments += extra.moments
                            count += 1
                        }
                    }
                    let prefix = multi ? "\(focus.display)前台 · 已读 \(count)/\(screens.count) 屏 · " : ""
                    return Reading(moments: reading.moments, status: prefix + reading.status, visual: reading.visual)
                }
                status = "等待可读取的前台窗口"
            } catch {
                status = "读取受限，将自动重试"
                states.removeAll()
            }
        }
        let source = ax.lines.isEmpty ? (title.isEmpty ? "应用" : "标题") : "AX"
        let excerpt = fallback.excerpt(ax.lines, in: "\(front.pid) \(title)", hints: hints)
        return Reading(moments: [Moment(second: second, app: front.app, window: title, excerpt: excerpt, source: source)],
                       status: "\(front.app) · \(source) · \(status)")
    }
}
