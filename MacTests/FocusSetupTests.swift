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
    #expect(restored.goals == expected)
    #expect(restored.timer.paused && restored.timer.seconds == 2700)
    let material = try Coach.material(restored, history: [], chat: false, moments: [])
    let input = try JSONSerialization.jsonObject(with: Data(material.header.utf8)) as? [String: Any]
    #expect(input?["目标"] as? [String] == expected)
    model.finish(now: now.addingTimeInterval(120))
    let saved = try archive.loadSessions()
    #expect(saved.count == 1 && saved.first?.goals == expected)
    let report = GrowthReport(saved, from: now, through: now)
    #expect(report.total == 120 && report.entries.first?.goal == "录视频 · 试用产品 · 找书看")
}

@Test func singleGoalArchivesNeedNoMigration() throws {
    let old = Session(goal: "写稿，发给同事", minutes: 30, rules: [])
    let data = try JSONEncoder().encode(old)
    let loaded = try JSONDecoder().decode(Session.self, from: data)
    #expect(loaded.goals == ["写稿，发给同事"])
}
