import AppKit

enum ScreenLock {
    // Same loginwindow action as the Apple menu. Avoid silently substituting
    // display sleep, which may leave a grace period before a password is required.
    static func lock() -> Bool {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/A/login", RTLD_LAZY)
        else { return false }
        defer { dlclose(handle) }
        guard let function = dlsym(handle, "SACLockScreenImmediate") else { return false }
        let lockScreen = unsafeBitCast(function, to: (@convention(c) () -> Int32).self)
        return lockScreen() == 0
    }
}

final class ClockPanel: NSPanel {
    private let label = NSTextField(labelWithString: "")
    private let dot = NSView()
    var reveal: (() -> Void)?
    init() {
        let bounds = NSRect(x: 0, y: 0, width: 108, height: 38)
        super.init(contentRect: bounds, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        canHide = false
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        hasShadow = true
        backgroundColor = .clear
        let surface = NSView(frame: bounds)
        surface.wantsLayer = true
        surface.layer?.backgroundColor = NSColor(srgbRed: 0.075, green: 0.17, blue: 0.32, alpha: 0.95).cgColor
        surface.layer?.cornerRadius = 19
        contentView = surface
        dot.frame = NSRect(x: 15, y: 15, width: 8, height: 8)
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 4
        surface.addSubview(dot)
        label.font = .monospacedDigitSystemFont(ofSize: 18, weight: .medium)
        label.textColor = .white
        label.alignment = .center
        label.frame = NSRect(x: 26, y: 7, width: 74, height: 24)
        surface.addSubview(label)
        surface.toolTip = "拖动调整位置，双击打开 FocusEcho"
        align()
    }

    func align() {
        guard let frame = NSScreen.main?.visibleFrame else { return }
        setFrameOrigin(NSPoint(x: frame.maxX - self.frame.width - 18, y: frame.maxY - self.frame.height - 14))
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown {
            if event.clickCount == 2 { reveal?() }
            else { performDrag(with: event) }
        } else { super.sendEvent(event) }
    }

    func show(_ seconds: Int?, paused: Bool) {
        guard let seconds else { orderOut(nil); return }
        label.stringValue = clockText(seconds)
        dot.layer?.backgroundColor = (paused ? NSColor.systemOrange : NSColor.systemCyan).cgColor
        if !isVisible {
            if !NSScreen.screens.contains(where: { $0.visibleFrame.intersects(frame) }) { align() }
            orderFrontRegardless()
        }
    }
}

@main
@MainActor
final class Desktop: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var window: NSWindow!
    private var ui: DesktopUI!
    private var panel: ClockPanel!
    private var model: Workspace!
    private var original: NSImage?

    static func main() {
        let app = NSApplication.shared
        let delegate = Desktop()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        makeMenu()
        model = Workspace()
        original = NSApp.applicationIconImage
        panel = ClockPanel()
        panel.reveal = { [weak self] in self?.model.page = .focus; self?.reveal() }
        model.onTime = { [weak self] seconds, paused in
            self?.panel.show(seconds, paused: paused)
            if seconds != nil { self?.clearTint() }
        }
        model.onFinish = { [weak self] action in
            switch action {
            case .lock:
                if !ScreenLock.lock() {
                    self?.model.notice = "未能调用系统锁屏，请按 Control + Command + Q 手动锁屏。"
                    self?.reveal()
                }
            case .tint:
                let icon = NSImage(size: NSSize(width: 512, height: 512))
                icon.lockFocus()
                self?.original?.draw(in: NSRect(x: 0, y: 0, width: 512, height: 512))
                NSColor.systemOrange.withAlphaComponent(0.72).setFill()
                NSRect(x: 0, y: 0, width: 512, height: 512).fill(using: .sourceAtop)
                icon.unlockFocus()
                NSApp.applicationIconImage = icon
                NSApp.dockTile.badgeLabel = "✓"
            case .quiet: break
            }
        }
        let rect = NSRect(x: 0, y: 0, width: 970, height: 706)
        window = NSWindow(contentRect: rect, styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.title = "FocusEcho"
        window.isReleasedWhenClosed = false
        window.delegate = self
        ui = DesktopUI(model: model)
        window.contentView = ui.view
        window.minSize = NSSize(width: 852, height: 620)
        window.setContentSize(rect.size)
        window.center()
        window.setFrameAutosaveName("ShikeMain")
        model.runClock()
        reveal()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.orderOut(nil)
        return false
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        reveal()
        return true
    }
    func applicationWillTerminate(_ notification: Notification) { model?.checkpoint(Date()) }
    func applicationDidChangeScreenParameters(_ notification: Notification) { panel?.align() }

    private func clearTint() {
        if NSApp.dockTile.badgeLabel != nil || model.tinted {
            NSApp.applicationIconImage = original
            NSApp.dockTile.badgeLabel = nil
            model.tinted = false
        }
    }
    @objc private func reveal() {
        clearTint()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    @objc private func preferences() { model.page = .settings; reveal() }
    private func makeMenu() {
        let menu = NSMenu()
        func section(_ name: String) -> NSMenu {
            let submenu = NSMenu(title: name)
            let item = NSMenuItem()
            menu.addItem(item)
            item.submenu = submenu
            return submenu
        }
        let app = section("FocusEcho")
        app.addItem(withTitle: "设置…", action: #selector(preferences), keyEquivalent: ",").target = self
        app.addItem(.separator())
        app.addItem(withTitle: "隐藏 FocusEcho", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "退出 FocusEcho", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let edit = section("编辑")
        for (name, selector, key) in [("撤销","undo:","z"), ("重做","redo:","Z"), ("剪切","cut:","x"),
                                      ("拷贝","copy:","c"), ("粘贴","paste:","v"), ("全选","selectAll:","a")] {
            edit.addItem(withTitle: name, action: NSSelectorFromString(selector), keyEquivalent: key)
        }
        let windows = section("窗口")
        windows.addItem(withTitle: "打开 FocusEcho", action: #selector(reveal), keyEquivalent: "1").target = self
        windows.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windows.addItem(withTitle: "关闭", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        NSApp.mainMenu = menu
    }
}
