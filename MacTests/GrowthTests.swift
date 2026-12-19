import Foundation
import Testing
@testable import FocusEcho

@Test func halfYearUsesAllSessionsAndRespectsCorrections() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
    let start = calendar.date(from: DateComponents(year: 2026, month: 1, day: 1))!
    let end = calendar.date(from: DateComponents(year: 2026, month: 6, day: 30))!
    let history = (-1...181).map { i -> Session in
        let date = start.addingTimeInterval(Double(i * 86400 + 86399))
        var s = Session(goals: ["任务 \(i)"], minutes: 1, rules: ["先计划"], now: date)
        s.end = date.addingTimeInterval(i == 0 ? 10 : 60)
        s.memory = "进展记录\(i)"
        s.chat.append(Chat(user: true, text: "不得发送私聊"))
        for app in ["A", "A", "B", "A"] {
            s.timeline.append(Moment(second: 1, app: app, window: "", excerpt: "不得发送原文", source: "OCR"))
        }
        if i < 10 { s.judgments[0].result = .missed }
        if i == 0 { s.judgments[0].manual = .kept }
        return s
    }
    let report = GrowthReport(history, from: start, through: end, calendar: calendar)
    #expect(report.days == 181 && report.total == 180 * 60 + 10)
    #expect(report.months.count == 6 && report.completed == 180)
    #expect(report.months.first?.switches == 62)
    let rule = try #require(report.rules.first)
    #expect(rule.kept == 1 && rule.missed == 9 && rule.unknown == 171)
    let input = report.material(question: "有变化吗？").text
    #expect(input.contains("进展记录0") && input.contains("进展记录180"))
    #expect(!input.contains("不得发送") && !input.contains("进展记录181"))
}

@Test func legacyTimelineDoesNotInventSwitches() throws {
    let old = #"{"entries":[],"readings":2000,"textReadings":1300}"#
    let timeline = try JSONDecoder().decode(Timeline.self, from: Data(old.utf8))
    #expect(timeline.switches == nil)
    #expect(timeline.count == 0)
}

@MainActor @Test func localReportsRespectPrivacyAndRecalculateAfterDeletion() throws {
    let store = Archive(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    defer { try? FileManager.default.removeItem(at: store.folder) }
    var work = Session(goals: ["整理"], minutes: 60, rules: ["先计划"], now: Date().addingTimeInterval(-3600))
    work.end = Date()
    for i in 0..<250 {
        work.timeline.append(Moment(second: i, app: "IDE", window: "测试", excerpt: "内容 \(i)", source: "OCR"))
    }
    try store.flush(&work)
    try store.save(work, as: Archive.file(work.id))
    let model = Workspace(archive: store)
    model.settings.useHistory = false
    model.refreshGrowth()
    model.askGrowth("分析")
    #expect(model.growthTask == nil && model.growth?.total == 3600)
    model.update(work.id) { $0.judgments[0].manual = .kept }
    #expect(model.growth?.rules.first?.kept == 1)
    model.delete(work.id)
    #expect(model.growth?.entries.isEmpty == true)
    #expect(try FileManager.default.contentsOfDirectory(atPath: store.folder.path).allSatisfy { !$0.hasPrefix("moments-") })
}
