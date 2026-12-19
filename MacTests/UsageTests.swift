import Foundation
import Testing
@testable import FocusEcho

private let work = Session(goals: ["private goal"], minutes: 30, rules: [])
private let workID = work.id
private let standard = AIService(name: "Example", address: "https://example.net", model: "example-large", api: .responses,
    rates: Rates(input: 8, output: 40, cached: 0.4, shortWrite: 10, longWrite: 20),
    longContext: LongContext(threshold: 272_000, rates: Rates(input: 16, output: 60, cached: 0.8, shortWrite: 20, longWrite: 40)))

private func sample(id: String = "resp_1", model: String = "example-large",
                    input: Int = 12_000, cached: Int = 4000, short: Int = 5000, long: Int = 2000,
                    output: Int = 1000) -> [String: Any] {
    [
        "id": id, "model": model, "created_at": 1704067200, "service_tier": "default",
        "status": "completed", "output": [["content": [["text": "private answer"]]]],
        "usage": [
            "input_tokens": input, "output_tokens": output,
            "input_tokens_details": [
                "cached_tokens": cached, "cache_write_tokens": short + long,
                "cache_write_tokens_details": ["ttl_30m_tokens": short, "ttl_12h_tokens": long]
            ],
            "output_tokens_details": ["reasoning_tokens": 400]
        ] as [String: Any]
    ]
}

private func reply(_ json: [String: Any], chat: Bool = false, images: Bool = false, service: AIService = standard) -> CoachReply {
    CoachReply(json: json, status: 200, sessionID: workID, service: service, kind: chat ? .chat : (images ? .visual : .review))
}

@Test func standardAstraChargesEveryTokenOnce() throws {
    let response = reply(sample(), images: true)
    let item = try #require(response.charge)
    // $0.008 ordinary + $0.0016 reads + $0.05 short writes + $0.04 long writes + $0.04 output.
    #expect(item.usd == Decimal(string: "0.1396"))
    #expect(item.kind == .visual)
    #expect(item.sessionID == workID)
    #expect(try response.text() == "private answer")
    #expect(item.date == Date(timeIntervalSince1970: 1704067200))
}

@Test func longAstraRateAppliesToEntireRequestBeyondThreshold() {
    let boundary = sample(input: 272_000, cached: 0, short: 0, long: 0)
    let above = sample(input: 272_001, cached: 1000, short: 1000, long: 1000)
    #expect(reply(boundary).charge?.usd == Decimal(string: "2.216"))
    #expect(reply(above).charge?.usd == Decimal(string: "4.424816"))
}

@Test func miniSnapshotIncludesCachedDiscountAndTinyAmounts() throws {
    let mini = sample(model: "example-small-2026-03-17", input: 2000, cached: 1000, short: 0, long: 0)
    var service = standard
    service.model = "example-small"
    service.rates = Rates(input: 0.75, output: 4.5, cached: 0.075)
    let charge = try #require(reply(mini, chat: true, service: service).charge)
    #expect(charge.usd == Decimal(string: "0.005325"))
    #expect(charge.kind == .chat)
    #expect(dollars(charge.usd) == "$0.005325")
    #expect(dollars(Decimal(string: "0.000000075")) == "<$0.000001")
    #expect(dollars(nil) == "未统计")
}

@Test func billedIncompleteResponseRetainsUsage() {
    var raw = sample()
    raw["status"] = "incomplete"
    let response = reply(raw)
    #expect(response.charge?.usd == Decimal(string: "0.1396"))
    #expect(throws: CoachError.self) { try response.text() }
    let rejected = CoachReply(json: [:], status: 401, sessionID: workID, service: standard, kind: .review)
    #expect(rejected.charge == nil)
    #expect(throws: CoachError.self) { try rejected.text() }
}

@Test func missingOrInvalidDataDoesNotInventPriceOrLoseReply() throws {
    var missing = sample()
    missing.removeValue(forKey: "usage")
    let unknown = reply(missing)
    #expect(unknown.charge?.usd == nil)
    #expect(try unknown.text() == "private answer")
    #expect(reply(sample(cached: 15000)).charge?.usd == nil)
    var noPrice = standard
    noPrice.rates = nil
    #expect(reply(sample(), service: noPrice).charge?.usd == nil)
}

@MainActor @Test func costsPersistAndSurviveDeletionWithoutKeepingContent() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let archive = Archive(folder: folder)
    try archive.save(work, as: Archive.file(workID))
    let workspace = Workspace(archive: archive)
    #expect(workspace.sessions.count == 1)
    let first = try #require(reply(sample()).charge)
    var next = sample(id: "resp_2")
    next["created_at"] = 1704067200 - 1
    let second = try #require(reply(next, chat: true).charge)
    workspace.record(first)
    workspace.record(first)
    workspace.record(second)
    workspace.delete(workID)
    let loaded = Workspace(archive: archive)
    #expect(loaded.sessions.isEmpty)
    #expect(loaded.charges.count == 2)
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let today = CostPeriod.today.entries(in: loaded.charges, at: first.date, calendar: calendar)
    let month = CostPeriod.month.entries(in: loaded.charges, at: first.date, calendar: calendar)
    #expect(today.map(\.id) == [first.id])
    #expect(month.map(\.id) == [first.id])
    #expect(loaded.charges.totalUSD == Decimal(string: "0.2792"))
    let text = try String(contentsOf: folder.appendingPathComponent("ai-usage.json"), encoding: .utf8)
    #expect(!text.contains("private answer"))
    #expect(!text.contains("private goal"))
}

@Test func unpricedCallsAreVisibleButNotAddedToTheEstimate() throws {
    var other = sample(id: "resp_priority")
    other["service_tier"] = "priority"
    let unknown = try #require(reply(other).charge)
    let standard = try #require(reply(sample()).charge)
    #expect([unknown].totalUSD == nil)
    #expect([unknown, standard].unpriced == 1)
    #expect([unknown, standard].totalUSD == standard.usd)
    #expect(dollars([Charge]().totalUSD) == "$0.00")
}

@MainActor @Test func unreadableLedgerIsNeverOverwritten() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let path = folder.appendingPathComponent("ai-usage.json")
    let broken = Data("[{".utf8)
    try broken.write(to: path)
    let model = Workspace(archive: Archive(folder: folder))
    #expect(!model.billingReadable)
    #expect(!model.notice.isEmpty)
    model.record(try #require(reply(sample()).charge))
    #expect(try Data(contentsOf: path) == broken)
}
