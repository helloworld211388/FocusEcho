import Foundation
import Testing
@testable import FocusEcho

@MainActor @Test func goalsShareOneTimerSurviveRestoreAndReachReviewInOrder() throws {
    let archive = Archive(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    defer { try? FileManager.default.removeItem(at: archive.folder) }
    let model = Workspace(archive: archive)
    model.settings.online = false
    model.settings.record = false
    model.goals = [" \n  \r\n"]
    #expect(!model.canStart)
    model.goals = [" 录视频 ", "", " 试用产品 ", " 找书看 "]
    model.minutes = "45"
    let now = Date()
    model.start(now: now)
    let expected = ["录视频", "试用产品", "找书看"]
    let restored = try #require(Workspace(archive: archive).active)
    #expect(restored.goals == expected)
    #expect(restored.timer.paused && restored.timer.seconds == 2700)
    let material = try Coach.material(restored, history: [], chat: false, moments: [])
    let input = try JSONSerialization.jsonObject(with: Data(material.header.utf8)) as? [String: Any]
    #expect(input?["目标"] as? [String] == expected)
    #expect(input?["开始前写下的计划 #0"] == nil)
    model.finish(now: now.addingTimeInterval(120))
    let saved = try archive.loadSessions()
    #expect(saved.count == 1 && saved.first?.goals == expected)
    let report = GrowthReport(saved, from: now, through: now)
    #expect(report.total == 120 && report.entries.first?.goal == "录视频 · 试用产品 · 找书看")
}

// Use the actual old JSON keys so these fixtures do not accidentally test only new archives.
private func oldSession(goal: String, plan: String?) throws -> Data {
    var work = Session(goals: ["原目标"], minutes: 30, rules: ["交付前核对"])
    work.judgments[0].manual = .kept
    work.review = "已保存的复盘"
    work.chat = [Chat(user: true, text: "核对结果")]
    let data = try JSONEncoder().encode(work)
    var json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    json["goals"] = nil
    json["goal"] = goal
    json["plan"] = plan
    return try JSONSerialization.data(withJSONObject: json)
}

@Test func migratePlanAsOneGoalAndKeepOnlyGoalsOnWrite() throws {
    let plan = "整理参考资料\n检查引用，发送给同事"
    let data = try oldSession(goal: "写稿\n校对", plan: plan)
    let migrated = try JSONDecoder().decode(Session.self, from: data)
    let expected = ["写稿", "校对", plan]
    #expect(migrated.goals == expected)
    #expect(migrated.judgments.first?.effective == .kept)
    #expect(migrated.review == "已保存的复盘" && migrated.chat.first?.text == "核对结果")
    let material = try Coach.material(migrated, history: [], chat: false, moments: [])
    let input = try JSONSerialization.jsonObject(with: Data(material.header.utf8)) as? [String: Any]
    #expect(input?["目标"] as? [String] == expected && input?["开始前写下的计划 #0"] == nil)
    let next = try JSONEncoder().encode(migrated)
    let record = try #require(JSONSerialization.jsonObject(with: next) as? [String: Any])
    #expect(record["goals"] as? [String] == expected && record["plan"] == nil && record["goal"] == nil)
    let again = try JSONDecoder().decode(Session.self, from: next)
    #expect(again.goals == expected && again.id == migrated.id)
}

@Test func migrationSkipsBlankAndDuplicatePlans() throws {
    for plan: String? in [nil, "  \n", " 写稿，发给同事 "] {
        let data = try oldSession(goal: "写稿，发给同事", plan: plan)
        let work = try JSONDecoder().decode(Session.self, from: data)
        #expect(work.goals == ["写稿，发给同事"])
    }
    let onlyPlan = try oldSession(goal: "", plan: "核对\n发布")
    #expect(try JSONDecoder().decode(Session.self, from: onlyPlan).goals == ["核对\n发布"])
}

@MainActor @Test func legacyActiveSessionResumesWithItsPlanAsOneGoal() throws {
    let archive = Archive(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    defer { try? FileManager.default.removeItem(at: archive.folder) }
    try FileManager.default.createDirectory(at: archive.folder, withIntermediateDirectories: true)
    let data = try oldSession(goal: "发版", plan: "检查\n归档")
    try data.write(to: archive.folder.appendingPathComponent("active.json"))
    let model = Workspace(archive: archive)
    #expect(model.active?.goals == ["发版", "检查\n归档"])
    model.checkpoint(Date())
    #expect(Workspace(archive: archive).active?.goals == ["发版", "检查\n归档"])
}

@Test func tagsAreOptionalReusableEditableAndRemovedWithTheirRule() throws {
    var legacy = Settings()
    legacy.rules = ["先计划"]
    let original = try JSONEncoder().encode(legacy)
    var prefs = try JSONDecoder().decode(Settings.self, from: original)
    #expect(prefs.ruleTags == nil)
    prefs.saveRule("先计划", tags: ["  vibecoding ", "VibeCoding", "", "写作"])
    prefs.saveRule(" 跑测试 ", tags: ["VibeCoding"])
    prefs.saveRule(" ", tags: ["忽略"])
    #expect(prefs.rules == ["先计划", "跑测试"])
    #expect(prefs.ruleTags?["先计划"] == ["vibecoding", "写作"])
    #expect(prefs.ruleTags?["跑测试"] == ["vibecoding"])
    let data = try JSONEncoder().encode(prefs)
    var restored = try JSONDecoder().decode(Settings.self, from: data)
    #expect(restored.ruleTags == prefs.ruleTags)
    restored.saveRule("先计划", tags: [])
    #expect(restored.ruleTags?["先计划"] == nil && restored.rules.count == 2)
    restored.removeRule("跑测试")
    #expect(restored.rules == ["先计划"] && restored.ruleTags?["跑测试"] == nil)
}

@MainActor @Test func onlyConfirmedRulesReachReviewReportsAndAwards() throws {
    let archive = Archive(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    defer { try? FileManager.default.removeItem(at: archive.folder) }
    let model = Workspace(archive: archive)
    model.settings.online = false
    model.settings.record = false
    model.settings.finish = .quiet
    model.settings.saveRule("先计划", tags: ["vibecoding", "写作"])
    model.settings.saveRule("核对引用", tags: ["写作"])
    model.settings.saveRule("跑测试", tags: ["vibecoding"])
    model.goals = ["修复导出"]
    model.minutes = "1"
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    model.start(selectedRules: ["跑测试", "已删除", "先计划", "跑测试"], now: now)
    model.settings.removeRule("跑测试")
    let restored = try #require(Workspace(archive: archive).active)
    #expect(restored.rules == ["先计划", "跑测试"] && restored.judgments.count == 2)
    var past = Session(goals: ["旧工作"], minutes: 1, rules: ["核对引用"], now: now.addingTimeInterval(-180))
    past.end = now.addingTimeInterval(-120)
    let material = try Coach.material(restored, history: [past], chat: false, moments: [])
    #expect(material.header.contains("1. 先计划") && material.header.contains("2. 跑测试"))
    #expect(!material.text.contains("核对引用") && !material.text.contains("vibecoding"))
    model.finish(now: now.addingTimeInterval(60))
    model.goals = ["看书"]
    model.minutes = "1"
    model.start(now: now.addingTimeInterval(120))
    #expect(model.active?.rules == [] && model.active?.judgments.isEmpty == true)
    model.finish(now: now.addingTimeInterval(180))
    var saved = try archive.loadSessions()
    let i = try #require(saved.firstIndex { $0.id == restored.id })
    saved[i].judgments = [Judgment(manual: .kept), Judgment(manual: .kept)]
    #expect(Awards(saved).faithful == 1)
    let report = GrowthReport(saved, from: now, through: now.addingTimeInterval(180))
    #expect(Set(report.rules.map(\.name)) == Set(["先计划", "跑测试"]))
    #expect(report.rules.allSatisfy { $0.kept == 1 && $0.unknown == 0 })
}
