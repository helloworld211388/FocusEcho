import Foundation
import Testing
@testable import FocusEcho

private let origin = Date(timeIntervalSinceReferenceDate: 800_000_000)
private func event(_ index: Int) -> Moment {
    Moment(second: index * 3, app: "IDE", window: "project", excerpt: "text \(index)", source: "OCR")
}

@Test func countdownExcludesPauseAndClamps() {
    var timer = Countdown(minutes: 1, now: origin)
    #expect(timer.remaining(origin.addingTimeInterval(0.95)) == 60)
    timer.toggle(origin.addingTimeInterval(10))
    #expect(timer.remaining(origin.addingTimeInterval(200)) == 50)
    timer.toggle(origin.addingTimeInterval(200))
    #expect(timer.remaining(origin.addingTimeInterval(249.9)) == 1)
    #expect(timer.remaining(origin.addingTimeInterval(310)) == 0)
    #expect(clockText(3600) == "60:00")
}

@Test func samplingUsesWindowChangesAndHeartbeat() {
    var gate = ChangeGate()
    let blank = [UInt8](repeating: 0, count: 1000)
    #expect((gate.wantsOCR(blank, window: "Editor", second: 0)) == true)
    #expect((!gate.wantsOCR(blank, window: "Editor", second: 2)) == true)
    var edit = blank
    edit[0] = 40
    #expect((!gate.wantsOCR(edit, window: "Editor", second: 4)) == true)
    edit[1] = 20
    #expect((gate.wantsOCR(edit, window: "Editor", second: 6)) == true)
    #expect((gate.wantsOCR(edit, window: "Browser", second: 7)) == true)
    #expect((gate.wantsOCR(edit, window: "Browser", second: 31)) == true)
}

@Test func noveltyAndPrivacy() {
    var delta = TextDelta()
    let first = ["sidebar", "Build 1", "password: should_be_hidden", "https://example.test?q=hidden"]
    let note = delta.excerpt(first, in: "Editor", hints: "")
    #expect(!note.contains("hidden"))
    #expect(delta.excerpt(first, in: "Editor", hints: "").isEmpty)
    #expect(delta.excerpt(first + ["tests passed"], in: "Editor", hints: "") == "tests passed")
    #expect(Privacy.clean("联系 a+b@example.org 和 名字@example.org") == "联系 ••• 和 •••")
    #expect(Privacy.isPrivate("News - Incognito"))
    #expect(Settings().excludes("微信", bundle: "chat"))
    #expect(!Settings().excludes("Code", bundle: "code"))
}

@Test func pagedTimelineKeepsEveryChangeAcrossCheckpoints() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let archive = Archive(folder: folder)
    var work = Session(goals: ["测试"], minutes: 60, rules: [])
    for i in 0..<1440 {
        work.timeline.append(event(i))
        if i % 5 == 0 { try archive.flush(&work) }
    }
    work.timeline.append(event(1439))
    try archive.flush(&work)
    #expect(work.timeline.entries.count <= 120)
    #expect(work.timeline.count == 1440)
    try archive.save(work, as: Archive.file(work.id))
    let loaded = try #require(archive.loadSessions().first)
    let all = try archive.moments(loaded)
    #expect(all.map(\.second) == (0..<1440).map { $0 * 3 })
    #expect(all[710].excerpt == "text 710")
    try archive.removeMoments(work.id)
    #expect(throws: (any Error).self) { try archive.moments(loaded) }
}

@Test func uncertainEvidenceAndManualCorrections() {
    var work = Session(goals: ["写实验报告", "先复算"], minutes: 30, rules: ["先拟计划", "站起来活动"])
    work.timeline.append(Moment(second: 5, app: "笔记", window: "计划", excerpt: "先复算", source: "OCR"))
    let response = Reflection(review: "整理了材料。", memory: "", checks: [
        .init(rule: 1, result: .kept, evidence: 1, reason: "写了先复算"),
        .init(rule: 2, result: .missed, evidence: -1, reason: "没看到")
    ], suggestion: "多休息", obstacle: -1)
    response.apply(to: &work)
    #expect(work.review == "整理了材料。")
    #expect(work.judgments[0].effective == .kept)
    #expect(work.judgments[1].effective == .unknown)
    #expect(!work.kept)
    work.judgments[1].manual = .kept
    response.apply(to: &work)
    #expect(work.kept)
}

@Test func historyIsPriorAndSummaryOnly() throws {
    var past = Session(goals: ["写文档"], minutes: 1, rules: [], now: origin)
    past.end = origin.addingTimeInterval(60)
    past.memory = "第一章已完成"
    past.timeline.append(event(101))
    past.chat.append(Chat(user: true, text: "private_chat"))
    let now = Session(goals: ["第二章"], minutes: 1,rules: [],now:origin.addingTimeInterval(100))
    let future = Session(goals: ["之后"], minutes: 1,rules: [],now:origin.addingTimeInterval(200))
    let input = try Coach.material(now, history: [past, now, future], chat: false, moments: []).text
    #expect(input.contains("第一章已完成"))
    #expect(!input.contains("private_chat"))
    #expect(!input.contains("text 101"))
    #expect(!input.contains("之后"))
    #expect(!input.contains("image_url"))
    #expect(try !Coach.material(now, history: [], chat: false, moments: []).text.contains("第一章已完成"))
}

@Test func medalsRequireFinishedSessionsAndConfirmedRules() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let history = (0..<8).map { i -> Session in
        let start = origin.addingTimeInterval(Double(i) * 86400)
        var work = Session(goals: ["测试"], minutes:60,rules: ["跑测试"],now:start)
        work.end = start.addingTimeInterval(i == 7 ? 600 : 3600)
        if i > 0 { work.judgments[0].manual = .kept }
        return work
    }
    let awards = Awards(history, calendar: calendar)
    #expect(awards.streak == 7)
    #expect(awards.faithful == 6)
    #expect(awards.total == 7 * 3600)
}

@MainActor @Test func archiveRestoresPausedAndLocksOnlyOnExpiry() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let archive = Archive(folder: folder)
    let workspace = Workspace(archive: archive)
    #expect(!workspace.canStart)
    #expect(workspace.minutes == "60")
    #expect(workspace.settings.finish == .lock)
    workspace.settings.online = false
    workspace.settings.record = false
    var actions: [FinishAction] = []
    workspace.onFinish = { actions.append($0) }
    workspace.goals = ["写计划"]
    workspace.minutes = "1"
    workspace.start(now: origin)
    workspace.tick(origin.addingTimeInterval(20))
    let reopened = Workspace(archive: archive)
    #expect(reopened.active?.timer.paused == true)
    #expect(reopened.remaining == 40)
    workspace.finish(now: origin.addingTimeInterval(30))
    #expect(actions.isEmpty)
    workspace.goals = ["跑完测试"]
    workspace.start(now: origin.addingTimeInterval(45))
    workspace.tick(origin.addingTimeInterval(106))
    workspace.tick(origin.addingTimeInterval(107))
    #expect(actions == [.lock])
    #expect(try archive.loadSessions().count == 2)
    #expect(Workspace(archive: archive).active == nil)
    let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
    #expect(files.allSatisfy { $0.hasSuffix(".json") })
    workspace.delete(workspace.sessions[0].id)
    #expect(try archive.loadSessions().count == 1)
}

@Test func relevanceCanRecallAnOlderProject() {
    let now = Session(goals: ["重算实验组的置信区间"], minutes: 30, rules: ["先计划"], now: origin)
    var prior: [Session] = []
    for i in 1...20 {
        let date = origin.addingTimeInterval(-3600 * Double(i))
        var past = Session(goals: [i == 20 ? "论文实验组数据" : "例会"], minutes: 1, rules: ["先计划"], now: date)
        past.end = date.addingTimeInterval(60)
        prior.append(past)
    }
    let found = Coach.memories(for: now, history: prior)
    #expect(found.count == 8)
    #expect(found.first?.id == prior.first?.id)
    #expect(found.contains { $0.goals == ["论文实验组数据"] })
}

@Test func imagesAreBoundedAndNotArchived() throws {
    let bytes = Data("private-visual".utf8)
    var buffer = VisualBuffer()
    for i in 0...60 { buffer.add(VisualHint(second: 30 * i, jpeg: bytes)) }
    #expect(buffer.hints.count == 4)
    #expect(buffer.hints.first?.second == 0)
    #expect(buffer.hints.last?.second == 1800)
    let session = Session(goals: ["看图"], minutes: 30, rules: [])
    let serialized = String(decoding: try JSONEncoder().encode(session), as: UTF8.self)
    #expect(!serialized.contains("jpeg"))
    #expect(!serialized.contains("visual"))
}

@MainActor @Test func visualOptInIsClearedOnPrivacyChanges() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let model = Workspace(archive: Archive(folder: folder))
    #expect(!model.includeVisuals)
    model.includeVisuals = true
    model.settings.online = false
    #expect(!model.includeVisuals)
    model.includeVisuals = true
    model.settings.record = false
    #expect(!model.includeVisuals)
}

@Test func oldSettingsPreservePrivacyWithoutImplicitService() throws {
    let old = #"{"rules":["先写计划"],"finish":"仅结束计时","record":false,"online":true,"useHistory":true,"excluded":"邮件"}"#
    let migrated = try JSONDecoder().decode(Settings.self, from: Data(old.utf8))
    #expect(!migrated.record && migrated.rules == ["先写计划"] && migrated.finish == .quiet)
    let work = Session(goals: ["测试"], minutes: 30, rules: [])
    let sample = VisualHint(second: 10, jpeg: Data([1, 2, 3]))
    #expect(migrated.activeService == nil)
    let service = AIService(name: "Test", address: "https://example.org/v1", model: "example-large", api: .responses, effort: .low)
    for chat in [false, true] {
        let body = Coach.payload(work.goalSummary, kind: chat ? .chat : .visual, images: [sample], service: service)
        #expect(body["model"] as? String == "example-large")
        #expect((body["reasoning"] as? [String: String])?["effort"] == "low")
        #expect(body["store"] as? Bool == false)
        #expect((body["input"] is String) == chat)
        #expect((body["text"] != nil) == !chat)
    }
}
