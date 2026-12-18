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

    init(pid: pid_t) {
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
        guard let value = get(focus, kAXVisibleCharacterRangeAttribute),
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
    let moment: Moment?
    let status: String
    var visual: VisualHint?
}

actor Reader {
    private var gate = ChangeGate()
    private var delta = TextDelta()
    private var lastOCR: [String] = []
    private var lastKey = ""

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

    func sample(_ front: FrontWindow, second: Int, hints: String, includeVisual: Bool) async -> Reading {
        let ax = AccessibleText(pid: front.pid)
        let skipped = Reading(moment: nil, status: "已跳过私密窗口")
        guard !ax.secure, !Privacy.isPrivate(ax.title) else { return skipped }
        var title = ax.title
        var status = "未授权屏幕录制"
        var ocr: [String] = []
        var visual: VisualHint?
        if CGPreflightScreenCaptureAccess() {
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                let windows = content.windows.filter {
                    $0.owningApplication?.processID == front.pid && $0.windowLayer == 0 &&
                    $0.frame.width >= 100 && $0.frame.height >= 70
                }
                // CGWindowList is ordered front to back. Do not use the largest window
                // or main display, both can belong to a different task.
                let order = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                    as? [[String: Any]] ?? []
                let ids = order.compactMap { $0[kCGWindowNumber as String] as? CGWindowID }
                if let window = ids.lazy.compactMap({ id in windows.first { $0.windowID == id } }).first {
                    guard !Privacy.isPrivate(window.title ?? "") else { return skipped }
                    if title.isEmpty { title = window.title ?? "" }
                    try Task.checkCancellation()
                    let image = try await snapshot(window)
                    try Task.checkCancellation()
                    let key = "\(window.windowID):\(title)"
                    if gate.wantsOCR(LocalVision.thumbnail(image), window: key, second: second) {
                        lastOCR = try LocalVision.read(image)
                        lastKey = key
                        if includeVisual { visual = VisualHint.make(image, second: second) }
                    }
                    if lastKey == key { ocr = lastOCR }
                    status = ocr.isEmpty ? "窗口暂未识别到文字" : "本机识别中"
                } else { status = "等待可读取的前台窗口" }
            } catch {
                status = "读取受限，将自动重试"
                lastOCR = []
                gate = ChangeGate()
            }
        }
        let sources = [ax.lines.isEmpty ? nil : "AX", ocr.isEmpty ? nil : "OCR"].compactMap { $0 }
        let source = sources.isEmpty ? (title.isEmpty ? "应用" : "标题") : sources.joined(separator: " + ")
        let excerpt = delta.excerpt(ax.lines + ocr, in: "\(front.pid) \(title)", hints: hints)
        return Reading(moment: Moment(second: second, app: front.app, window: title, excerpt: excerpt, source: source),
                       status: "\(front.app) · \(source) · \(status)", visual: visual)
    }
}
