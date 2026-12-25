import AppKit
import Combine
import UniformTypeIdentifiers
import WebKit

// Only the packaged UI may initiate commands. Keys are accepted on save/test
// and are never part of a response or state snapshot.
@MainActor
final class DesktopUI: NSObject, WKScriptMessageHandlerWithReply, WKNavigationDelegate {
    typealias Object = [String: Any]
    let view: WKWebView
    let model: Workspace
    private let entry: URL
    private var updates: AnyCancellable?
    private var ready = false
    private var installed: [AppChoice] = []
    private var running: [AppChoice] = []
    private var picked: [AppChoice] = []
    private var icons: [String: String] = [:]

    init(model: Workspace) {
        self.model = model
        if Bundle.main.bundleURL.pathExtension == "app" {
            entry = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/UI/index.html")
        } else {
            entry = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".build/ui/index.html")
        }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        view = WKWebView(frame: .zero, configuration: config)
        super.init()
        config.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "focusEcho")
        view.navigationDelegate = self
        view.loadFileURL(entry, allowingReadAccessTo: entry.deletingLastPathComponent())
        updates = model.objectWillChange.debounce(for: .milliseconds(36), scheduler: RunLoop.main)
            .sink { [weak self] in self?.refresh() }
        NotificationCenter.default.addObserver(self, selector: #selector(refresh),
            name: NSApplication.didBecomeActiveNotification, object: nil)
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(action.request.url?.absoluteString == entry.absoluteString && action.targetFrame?.isMainFrame == true ? .allow : .cancel)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        ready = false
        webView.reload()
    }

    @objc func refresh() {
        guard ready else { return }
        view.callAsyncJavaScript("window.focusEchoUpdate(state)", arguments: ["state": snapshot()],
                                 in: nil, in: .page, completionHandler: nil)
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        guard message.frameInfo.isMainFrame, message.webView === view, view.url?.absoluteString == entry.absoluteString,
              let input = message.body as? Object, let action = input["action"] as? String else {
            replyHandler(nil, "界面请求无效。")
            return
        }
        Task {
            do { replyHandler(try await handle(action, input), nil) }
            catch { replyHandler(nil, error.localizedDescription) }
        }
    }

    private func json<T: Encodable>(_ value: T) -> Any {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        guard let data = try? encoder.encode(value), let result = try? JSONSerialization.jsonObject(with: data) else {
            return NSNull()
        }
        return result
    }

    private func snapshot() -> Object {
        let s = model.settings
        let today = model.sessions.filter { Calendar.current.isDateInToday($0.start) }
        let chosen = s.activeService
        var result: Object = [
            "page": model.page.rawValue, "remaining": model.remaining, "status": model.status,
            "notice": model.notice, "todayCount": today.count, "todaySpent": today.reduce(0) { $0 + $1.spent },
            "settings": json(s), "visuals": model.includeVisuals, "service": chosen?.destination ?? "",
            "canReview": s.canReview, "screen": CGPreflightScreenCaptureAccess(),
            "ax": AXIsProcessTrusted(), "exclusionCount": s.exclusions.entries.count
        ]
        if let work = model.active {
            result["active"] = ["goals": work.goals, "rules": work.rules,
                                "seconds": work.timer.seconds, "paused": work.timer.paused,
                                "entries": work.timeline.count] as Object
        }
        if model.page == .history {
            let fees = Dictionary(grouping: model.charges, by: \.sessionID)
            result["sessions"] = model.sessions.map { work -> Object in
                ["id": work.id.uuidString, "goal": work.goalSummary, "start": work.start.timeIntervalSince1970 * 1000,
                 "spent": work.spent, "completed": work.completed, "review": String(work.review.prefix(100)),
                 "fee": fees[work.id]?.totalUSD.map { dollars($0) } ?? "", "waiting": model.requests[work.id] != nil]
            }
            if let id = model.selected, let work = model.sessions.first(where: { $0.id == id }) {
                var visible = work
                visible.readingNotes = nil
                result["work"] = json(visible)
                result["calls"] = model.calls[id] ?? 0
                result["pageSize"] = Timeline.pageSize
                result["failure"] = model.failures[id] ?? ""
                result["usage"] = usage(fees[id] ?? [])
            }
        }
        if model.page == .growth, let report = model.growth {
            result["growth"] = json(report)
            result["growthChat"] = json(model.growthChat)
            result["growthWaiting"] = model.growthTask != nil
            result["growthCalls"] = model.growthCalls
            result["growthError"] = model.growthError
        }
        if model.page == .awards {
            let a = Awards(model.sessions)
            result["awards"] = [a.days, a.total / 60, a.streak, a.faithful]
            let dates = Set(model.sessions.filter(\.completed).map { Calendar.current.startOfDay(for: $0.start) })
            result["completedDays"] = dates.map { $0.timeIntervalSince1970 * 1000 }
        }
        return result
    }

    private func usage(_ items: [Charge]) -> Object {
        let rows: [Object] = items.map { item in
            var row = json(item) as? Object ?? [:]
            row["cacheSummary"] = item.cacheSummary
            row["kindLabel"] = item.kind.label
            row["amount"] = item.usd.map { dollars($0) }
            row["ordinary"] = item.tokens?.ordinary
            return row
        }
        return ["items": rows, "periods": CostPeriod.allCases.map { period -> Object in
            let group = period.entries(in: items, at: Date())
            return ["name": period.rawValue, "ids": group.map(\.id), "unpriced": group.unpriced,
                    "total": group.isEmpty ? "" : group.totalUSD.map { dollars($0) } ?? ""]
        }, "readable": model.billingReadable]
    }

    private func handle(_ action: String, _ p: Object) async throws -> Any {
        func str(_ key: String) -> String { p[key] as? String ?? "" }
        func flag(_ key: String) -> Bool { p[key] as? Bool == true }
        let id = UUID(uuidString: str("id"))
        let s = model.settings
        switch action {
        case "ready":
            ready = true
            return snapshot()
        case "navigate":
            if let page = Page(rawValue: str("page")) {
                if page == .growth, model.growth == nil { model.refreshGrowth() }
                model.page = page
                model.selected = id
            }
        case "growthRange":
            let formatter = GrowthReport.formatter(.current)
            guard let from = formatter.date(from: str("from")), let through = formatter.date(from: str("through")),
                  from <= through, through <= Date(), from >= Date(timeIntervalSince1970: 0) else {
                throw CoachError.configuration("请选择有效的起止日期。")
            }
            model.refreshGrowth(from: from, through: through)
        case "askGrowth": model.askGrowth(str("question"))
        case "cancelGrowth": model.cancelGrowth()
        case "stop": if let id { model.requests[id]?.cancel() }
        case "moments":
            if let id, let offset = p["offset"] as? Int { return json(try model.moments(id, offset: offset)) }
        case "notice": model.notice = ""
        case "start":
            model.goals = p["goals"] as? [String] ?? []
            model.minutes = str("minutes")
            guard model.canStart else { throw CoachError.configuration("请填写目标和 1 至 480 分钟的时长。") }
            model.start(selectedRules: p["selectedRules"] as? [String] ?? [])
        case "pause": model.toggle()
        case "finish": model.finish()
        case "visuals": model.includeVisuals = flag("value") && s.canReview && s.record && CGPreflightScreenCaptureAccess()
        case "saveRule":
            guard let tags = p["tags"] as? [String], !str("rule").trimmed.isEmpty else {
                throw CoachError.configuration("请填写原则和有效的标签。")
            }
            model.settings.saveRule(str("rule"), tags: tags)
        case "removeRule": model.settings.removeRule(str("rule"))
        case "delete": if let id { model.delete(id) }
        case "ask":
            if let id { model.ask(id, question: p["question"] as? String, retryChat: flag("retry")) }
        case "verdict":
            if let id, let index = p["index"] as? Int {
                model.update(id) { work in
                    if work.judgments.indices.contains(index) { work.judgments[index].manual = Verdict(rawValue: str("value")) }
                }
            }
        case "setting":
            switch str("key") {
            case "record": model.settings.record = flag("value")
            case "multiDisplay": model.settings.multiDisplay = flag("value")
            case "useHistory": model.settings.useHistory = flag("value")
            case "online": model.settings.online = flag("value")
            case "finish": if let value = FinishAction(rawValue: str("value")) { model.settings.finish = value }
            default: break
            }
        case "permission":
            let screen = str("type") == "screen"
            if screen { _ = CGRequestScreenCaptureAccess() }
            else { _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) }
            let pane = screen ? "ScreenCapture" : "Accessibility"
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(pane)") {
                NSWorkspace.shared.open(url)
            }
        case "folder":
            let folder = Archive().folder
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            NSWorkspace.shared.open(folder)
        case "newService": return json(AIService())
        case "saveService", "testService":
            let data = try JSONSerialization.data(withJSONObject: p["service"] ?? [:])
            let service = try JSONDecoder().decode(AIService.self, from: data)
            if action == "testService" { return try await model.testService(service, key: str("key")) }
            try model.saveService(service, key: str("key"), makeDefault: flag("makeDefault"))
        case "removeService":
            if let service = s.services.first(where: { $0.id == id }) { try model.removeService(service) }
        case "defaultService":
            if let id, s.services.contains(where: { $0.id == id }) { model.settings.defaultServiceID = id }
        case "usage":
            var result = usage(model.charges)
            result["reviews"] = model.sessions.map { $0.id.uuidString }
            return result
        case "appIcon":
            guard let app = (running + picked + installed).first(where: { $0.id == str("id") }) else { return "" }
            return icon(app)
        case "apps", "toggleApp", "pickApps", "saveExclusions":
            var rules = Exclusions(text: str("text"), folders: p["folders"] as? [String] ?? [])
            if action == "saveExclusions" { model.settings.exclusions = rules; break }
            if flag("refresh") { running = AppChoice.running() }
            if flag("scan") {
                running = AppChoice.running()
                installed = await Task.detached(priority: .userInitiated) { AppChoice.installed() }.value
                picked = []
            }
            if action == "pickApps" {
                let folder = flag("folder")
                let panel = NSOpenPanel()
                panel.directoryURL = URL(fileURLWithPath: "/Applications")
                panel.title = folder ? "排除文件夹中的应用" : "选择要排除的应用"
                panel.prompt = "添加"
                panel.allowsMultipleSelection = true
                panel.canChooseDirectories = folder
                panel.canChooseFiles = !folder
                panel.treatsFilePackagesAsDirectories = false
                if !folder { panel.allowedContentTypes = [.applicationBundle] }
                guard await panel.begin() == .OK else { return NSNull() }
                for url in panel.urls {
                    if folder { rules.addFolder(url) }
                    else if let app = AppChoice.application(at: url) {
                        picked.append(app)
                        rules.set(app, excluded: true)
                    }
                }
            }
            let all = AppChoice.unique(running + picked + installed)
            let unmatched = rules.entries.filter { term in !all.contains { $0.covers(term) } }
                .map { AppChoice(name: $0, bundle: "", url: nil) }
            if action == "toggleApp", let app = (all + unmatched).first(where: { $0.id == str("id") }) {
                rules.set(app, excluded: flag("value"))
            }
            let live = Set(running.map(\.id))
            let entries = rules.entries
            let rows: [Object] = (all + unmatched).map { app in
                ["id": app.id, "name": app.name, "bundle": app.bundle, "filename": app.url?.lastPathComponent ?? "",
                 "running": live.contains(app.id), "selected": entries.contains(where: app.covers),
                 "inFolder": rules.containsInFolder(app.url)]
            }
            return ["text": rules.text, "folders": rules.folders, "rows": rows] as Object
        default: throw CoachError.configuration("此操作不可用。")
        }
        return true
    }

    private func icon(_ app: AppChoice) -> String {
        guard let url = app.url else { return "" }
        if let icon = icons[app.id] { return icon }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        let thumbnail = NSImage(size: NSSize(width: 32, height: 32))
        thumbnail.lockFocus()
        icon.draw(in: NSRect(origin: .zero, size: thumbnail.size))
        thumbnail.unlockFocus()
        guard let data = thumbnail.tiffRepresentation, let rep = NSBitmapImageRep(data: data),
              let png = rep.representation(using: .png, properties: [:]) else { return "" }
        let value = "data:image/png;base64," + png.base64EncodedString()
        icons[app.id] = value
        return value
    }
}
