import AppKit
import Combine

enum Page: String, CaseIterable {
    case focus = "专注", history = "工作记录", growth = "成长报告", rules = "我的原则", awards = "勋章", settings = "设置"
}

@MainActor
final class Workspace: ObservableObject {
    @Published var includeVisuals = false {
        didSet { if !includeVisuals { visuals = VisualBuffer() } }
    }
    private var visuals = VisualBuffer()
    @Published var page: Page = .focus
    @Published var goal = ""
    @Published var plan = ""
    @Published var minutes = "60"
    @Published var settings = Settings() {
        didSet {
            guard ready else { return }
            persist { try archive.save(settings, as: "settings.json") }
            if oldValue.record != settings.record || oldValue.multiDisplay != settings.multiDisplay ||
                oldValue.exclusions != settings.exclusions ||
                oldValue.activeService?.endpoint != settings.activeService?.endpoint ||
                oldValue.activeService?.id != settings.activeService?.id {
                includeVisuals = false
                resetReader()
            }
            if oldValue.activeService != settings.activeService || oldValue.online != settings.online ||
                oldValue.useHistory != settings.useHistory {
                cancelGrowth()
                growthChat = []
                for task in requests.values { task.cancel() }
            }
            if (!settings.online && oldValue.online) || (oldValue.canReview && !settings.canReview) {
                includeVisuals = false
            }
        }
    }
    @Published private(set) var active: Session?
    @Published private(set) var sessions: [Session] = [] {
        didSet {
            if growth != nil {
                refreshGrowth()
            }
        }
    }
    @Published private(set) var calls: [UUID: Int] = [:]
    @Published private(set) var growth: GrowthReport?
    @Published private(set) var growthChat: [Chat] = []
    @Published private(set) var growthTask: Task<Void, Never>?
    @Published private(set) var growthError = ""
    @Published private(set) var growthCalls = 0
    private var growthRange: (Date, Date)?
    private var growthID = UUID()
    @Published private(set) var charges: [Charge] = []
    private(set) var billingReadable = true
    @Published private(set) var remaining = 0
    @Published private(set) var status = ""
    @Published private(set) var requests: [UUID: Task<Void, Never>] = [:]
    @Published private(set) var failures: [UUID: String] = [:]
    @Published var selected: UUID?
    @Published var notice = ""
    @Published var tinted = false
    var onTime: ((Int?, Bool) -> Void)?
    var onFinish: ((FinishAction) -> Void)?

    private var ready = false
    private let archive: Archive
    private var reader = Reader()
    private var sampleTask: Task<Void, Never>?
    private var lastSample = Date.distantPast
    private var lastCheckpoint = Date.distantPast
    private var lastPID: pid_t?
    private var ticker: Timer?

    init(archive: Archive = Archive()) {
        self.archive = archive
        do {
            settings = try archive.read("settings.json") ?? Settings()
            sessions = try archive.loadSessions()
            if var draft: Session = try archive.read("active.json"),
               !sessions.contains(where: { $0.id == draft.id }) {
                active = draft
                if !draft.timer.paused {
                    draft.timer.toggle(Date())
                    active = draft
                }
                remaining = draft.timer.remaining(Date())
                notice = "已恢复上次的专注。你可以继续计时，或提前结束并复盘。"
            }
        } catch { notice = "本地记录无法读取，请检查 FocusEcho 数据目录。\(error.localizedDescription)" }
        do {
            charges = try archive.read("ai-usage.json") ?? []
        } catch {
            billingReadable = false
            notice = "费用记录无法读取。为保护原有数据，已暂停记账，其他功能可继续使用。"
        }
        ready = true
    }

    var canStart: Bool { !goal.trimmed.isEmpty && (1...480).contains(Int(minutes.trimmed) ?? 0) && active == nil }

    func start(selectedRules: [String] = [], now: Date = Date()) {
        guard canStart, let length = Int(minutes.trimmed) else { return }
        let selected = Set(selectedRules)
        let rules = settings.rules.filter { selected.contains($0) }
        active = Session(goal: goal, plan: plan, minutes: length, rules: rules, now: now)
        remaining = length * 60
        plan = ""
        page = .focus
        checkpoint(now)
        resetReader()
        onTime?(remaining, false)
    }

    func runClock() {
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
        if active != nil { onTime?(remaining, true) }
    }

    func tick(_ now: Date = Date()) {
        guard let work = active, !work.timer.paused else { return }
        let left = work.timer.remaining(now)
        if left == 0 { finish(now: now); return }
        if left != remaining {
            remaining = left
            onTime?(left, false)
        }
        if now.timeIntervalSince(lastCheckpoint) >= 15 { checkpoint(now) }
        guard settings.record, sampleTask == nil, now.timeIntervalSince(lastSample) >= 0.5 else { return }
        guard let front = FrontWindow.current(settings: settings) else {
            lastPID = nil
            lastSample = now
            if status != "等待工作窗口 · 空闲和排除项不记录" { status = "等待工作窗口 · 空闲和排除项不记录" }
            return
        }
        guard lastPID != front.pid || now.timeIntervalSince(lastSample) >= 2.5 else { return }
        lastSample = now
        lastPID = front.pid
        let second = work.timer.seconds - left
        let needsImage = includeVisuals && settings.canReview && second - (visuals.hints.last?.second ?? -30) >= 30
        sampleTask = Task { [weak self, reader, settings] in
            let reading = await reader.sample(front, second: second, hints: ([work.goal] + work.rules).joined(separator: " "),
                                              includeVisual: needsImage, settings: settings)
            guard !Task.isCancelled, let self, self.active?.id == work.id else { return }
            self.sampleTask = nil
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == front.pid else { return }
            self.status = reading.status
            if self.includeVisuals, let visual = reading.visual { self.visuals.add(visual) }
            for moment in reading.moments { self.active?.timeline.append(moment) }
        }
    }

    private func resetReader() {
        sampleTask?.cancel()
        sampleTask = nil
        reader = Reader()
        lastSample = .distantPast
        lastPID = nil
        status = settings.record ? "等待工作窗口" : "仅计时 · 屏幕记录已关闭"
    }

    func toggle(_ now: Date = Date()) {
        guard let work = active else { return }
        guard work.timer.remaining(now) > 0 else { finish(now: now); return }
        active?.timer.toggle(now)
        remaining = work.timer.remaining(now)
        resetReader()
        checkpoint(now)
        onTime?(remaining, !work.timer.paused)
    }

    func finish(now: Date = Date()) {
        guard var work = active else { return }
        work.end = now
        persist { try archive.flush(&work) }
        resetReader()
        active = nil
        onTime?(nil, false)
        sessions.insert(work, at: 0)
        selected = work.id
        page = .history
        goal = ""
        persist {
            try archive.save(work, as: Archive.file(work.id))
            try archive.remove("active.json")
        }
        if settings.canReview { ask(work.id, images: visuals.hints) }
        includeVisuals = false
        if work.completed {
            tinted = settings.finish == .tint
            onFinish?(settings.finish)
        }
    }

    func checkpoint(_ now: Date) {
        guard var draft = active else { return }
        persist {
            try archive.flush(&draft)
            if draft.timeline.archivedCount != active?.timeline.archivedCount { active = draft }
        }
        // Restoring a checkpoint must never lock the Mac on the next launch.
        if !draft.timer.paused { draft.timer.toggle(now) }
        persist { try archive.save(draft, as: "active.json") }
        lastCheckpoint = now
    }

    func update(_ id: UUID, _ edit: (inout Session) -> Void) {
        guard let i = sessions.firstIndex(where: { $0.id == id }) else { return }
        edit(&sessions[i])
        persist { try archive.save(sessions[i], as: Archive.file(id)) }
    }

    func moments(_ id: UUID, offset: Int) throws -> [Moment] {
        guard let work = sessions.first(where: { $0.id == id }) else { return [] }
        return try archive.moments(work, offset: offset)
    }

    func delete(_ id: UUID) {
        requests[id]?.cancel()
        persist {
            try archive.removeMoments(id)
            try archive.remove(Archive.file(id))
            sessions.removeAll { $0.id == id }
            failures[id] = nil
            selected = nil
        }
    }

    private func persist(_ work: () throws -> Void) {
        do { try work() }
        catch { notice = "本地更改未能保存。\(error.localizedDescription)" }
    }

    func record(_ charge: Charge) {
        guard billingReadable, !charges.contains(where: { $0.id == charge.id }) else { return }
        charges.insert(charge, at: 0)
        persist { try archive.save(charges, as: "ai-usage.json") }
    }

    func saveService(_ draft: AIService, key: String, makeDefault: Bool) throws {
        let service = try draft.validated()
        var next = settings
        let secret = try archive.apiKey(for: service, replacement: key)
        var list = next.services
        if let i = list.firstIndex(where: { $0.id == service.id }) { list[i] = service }
        else { list.append(service) }
        next.customServices = list
        try archive.storeKey(secret, for: service)
        if makeDefault || settings.activeService == nil { next.defaultServiceID = service.id }
        settings = next
    }

    func removeService(_ service: AIService) throws {
        guard settings.defaultServiceID != service.id || settings.services.count == 1 else {
            throw CoachError.configuration("请先将其他服务设为默认。")
        }
        var next = settings
        next.customServices?.removeAll { $0.id == service.id }
        if next.defaultServiceID == service.id { next.defaultServiceID = nil }
        try archive.removeKey(for: service)
        settings = next
    }

    func testService(_ draft: AIService, key: String) async throws -> String {
        let service = try draft.validated()
        let secret = try archive.apiKey(for: service, replacement: key)
        let reply = try await Coach.probe(service, key: secret)
        if let charge = reply.charge { record(charge) }
        _ = try reply.text()
        guard let charge = reply.charge else { return "连接成功 · 服务未报告用量" }
        let price = charge.usd.map { "本次测试预估 " + dollars($0) } ?? (charge.priceNote ?? "未计价")
        return "连接成功 · \(price)\n\(charge.cacheSummary)"
    }

    func ask(_ id: UUID, question: String? = nil, retryChat: Bool = false, images: [VisualHint] = []) {
        guard settings.online, let service = settings.activeService, requests[id] == nil else { return }
        if let question, !question.trimmed.isEmpty {
            update(id) { $0.chat.append(Chat(user: true, text: String(question.trimmed.prefix(2000)))) }
        }
        guard let current = sessions.first(where: { $0.id == id }) else { return }
        let chat = question != nil || retryChat
        failures[id] = nil
        calls[id] = 0
        requests[id] = Task {
            defer { requests[id] = nil; calls[id] = nil }
            do {
                let key = try archive.apiKey(for: service)
                let history = settings.useHistory ? sessions : []
                let (moments, material) = try await Self.prepare(current, archive: archive, history: history, chat: chat)
                let mode: Charge.Kind = chat ? .chat : (images.isEmpty ? .review : .visual)
                let result = try await Coach.request(material, kind: mode, id: id, images: images,
                                                     notes: current.readingNotes, service: service, key: key) { charge, count in
                    if let charge { self.record(charge) }
                    self.calls[id] = count
                }
                try Task.checkCancellation()
                let answer = result.answer
                if result.skippedImages { notice = "画面超出服务限制，本次已改为文字复盘。" }
                if chat {
                    update(id) { $0.chat.append(Chat(user: false, text: Privacy.clean(answer))) }
                } else {
                    guard let reflection = try? JSONDecoder().decode(Reflection.self, from: Data(answer.utf8)),
                          !reflection.review.trimmed.isEmpty else { throw CoachError.invalid }
                    update(id) {
                        reflection.apply(to: &$0, moments: moments, allowed: result.evidence)
                        $0.readingNotes = result.notes.isEmpty ? nil : result.notes
                    }
                }
            } catch {
                if !Task.isCancelled { failures[id] = "没有收到回复。\(error.localizedDescription)" }
            }
        }
    }

    private nonisolated static func prepare(_ current: Session, archive: Archive, history: [Session],
                                            chat: Bool) async throws -> ([Moment], ReadingMaterial) {
        let moments = try archive.moments(current)
        return (moments, try Coach.material(current, history: history, chat: chat, moments: moments))
    }

    func cancelGrowth() {
        growthID = UUID()
        growthTask?.cancel()
        growthTask = nil
        growthError = ""
        growthCalls = 0
    }

    func refreshGrowth(from: Date? = nil, through: Date? = nil) {
        if let from, let through { growthRange = (from, through) }
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let tomorrow = cal.date(byAdding: .day, value: 1, to: today)!
        let range = growthRange ?? (cal.date(byAdding: .month, value: -6, to: tomorrow)!, today)
        cancelGrowth()
        growthChat = []
        growth = GrowthReport(sessions, from: range.0, through: range.1)
    }

    private nonisolated static func prepareGrowth(_ report: GrowthReport, prompt: String, conversation: [Chat]) async -> ReadingMaterial {
        report.material(question: prompt, conversation: conversation)
    }

    func askGrowth(_ question: String) {
        guard let report = growth, !report.entries.isEmpty, growthTask == nil, settings.online, settings.useHistory,
              let service = settings.activeService else { return }
        let prompt = question.trimmed.isEmpty ? "这段时间有哪些习惯变化和反复遇到的效率问题？" : String(question.trimmed.prefix(2000))
        let prior = growthChat
        let run = UUID()
        growthID = run
        growthCalls = 0
        growthError = ""
        growthTask = Task {
            defer { if growthID == run { growthTask = nil } }
            do {
                let key = try archive.apiKey(for: service)
                let material = await Self.prepareGrowth(report, prompt: prompt, conversation: prior)
                let result = try await Coach.request(material, kind: .growth, service: service, key: key) { charge, count in
                    if let charge { self.record(charge) }
                    if self.growthID == run { self.growthCalls = count }
                }
                try Task.checkCancellation()
                growthChat.append(Chat(user: true, text: prompt))
                growthChat.append(Chat(user: false, text: Privacy.clean(result.answer)))
            } catch {
                if !Task.isCancelled { growthError = error.localizedDescription }
            }
        }
    }
}
