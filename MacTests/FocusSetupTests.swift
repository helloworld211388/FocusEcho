import Foundation
import Testing
@testable import FocusEcho

@MainActor @Test func goalsShareOneTimerSurviveRestoreAndReachReviewInOrder() throws {
    let archive = Archive(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    defer { try? FileManager.default.removeItem(at: archive.folder) }
    let model = Workspace(archive: archive)
    model.settings.online = false
    model.settings.record = false
    model.goal = " \n  \r\n"
    #expect(!model.canStart)
    model.goal = " 录视频 \r\n\n 试用产品 \n 找书看 "
    model.minutes = "45"
    let now = Date()
    model.start(now: now)
    let expected = ["录视频", "试用产品", "找书看"]
    let restored = try #require(Workspace(archive: archive).active)
    #expect(restored.goals == expected && restored.plan.isEmpty)
    #expect(restored.timer.paused && restored.timer.seconds == 2700)
    let material = try Coach.material(restored, history: [], chat: false, moments: [])
    let input = try JSONSerialization.jsonObject(with: Data(material.header.utf8)) as? [String: Any]
    #expect(input?["目标"] as? [String] == expected)
    #expect(input?["开始前写下的计划 #0"] == nil)
    model.finish(now: now.addingTimeInterval(120))
    let saved = try archive.loadSessions()
    #expect(saved.count == 1 && saved.first?.goals == expected)
    #expect(saved.first?.plan == "")
    let report = GrowthReport(saved, from: now, through: now)
    #expect(report.total == 120 && report.entries.first?.goal == "录视频 · 试用产品 · 找书看")
}

@Test func singleGoalArchivesNeedNoMigration() throws {
    let old = Session(goal: "写稿，发给同事", plan: "先列提纲", minutes: 30, rules: [])
    let data = try JSONEncoder().encode(old)
    let loaded = try JSONDecoder().decode(Session.self, from: data)
    #expect(loaded.goals == ["写稿，发给同事"] && loaded.plan == "先列提纲")
    let material = try Coach.material(loaded, history: [], chat: false, moments: [])
    #expect(material.header.contains("先列提纲"))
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
    model.goal = "修复导出"
    model.minutes = "1"
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    model.start(selectedRules: ["跑测试", "已删除", "先计划", "跑测试"], now: now)
    model.settings.removeRule("跑测试")
    let restored = try #require(Workspace(archive: archive).active)
    #expect(restored.rules == ["先计划", "跑测试"] && restored.judgments.count == 2)
    var past = Session(goal: "旧工作", minutes: 1, rules: ["核对引用"], now: now.addingTimeInterval(-180))
    past.end = now.addingTimeInterval(-120)
    let material = try Coach.material(restored, history: [past], chat: false, moments: [])
    #expect(material.header.contains("1. 先计划") && material.header.contains("2. 跑测试"))
    #expect(!material.text.contains("核对引用") && !material.text.contains("vibecoding"))
    model.finish(now: now.addingTimeInterval(60))
    model.goal = "看书"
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
