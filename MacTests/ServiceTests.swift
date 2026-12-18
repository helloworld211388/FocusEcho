import Foundation
import Testing
@testable import FocusEcho

private func example() -> AIService {
    AIService(name: "本机模型", address: "http://localhost:11434/v1", model: "custom/reader", effort: .medium)
}

@MainActor @Test func firstServiceIsAnOrdinaryEditableAndRemovableEntry() throws {
    let archive = Archive(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    defer { try? FileManager.default.removeItem(at: archive.folder) }
    let w = Workspace(archive: archive)
    #expect(w.settings.services.isEmpty && !w.settings.canReview)
    var service = AIService(name: "Test", address: "https://api.openai.com/v1", model: "my-model",
                            api: .responses, effort: .low)
    #expect(throws: CoachError.self) { try archive.apiKey(for: service) }
    try w.saveService(service, key: "fixture", makeDefault: false)
    #expect(w.settings.activeService == service && w.settings.canReview)
    service.name = "Updated"
    service.effort = .high
    try w.saveService(service, key: "replacement", makeDefault: false)
    #expect(try archive.apiKey(for: service) == "replacement")
    #expect(Workspace(archive: archive).settings.activeService == service)
    try w.removeService(service)
    #expect(throws: CoachError.self) { try archive.apiKey(for: service) }
    #expect(!Workspace(archive: archive).settings.canReview)
    #expect(!Page.allCases.map(\.rawValue).contains("AI 费用"))
}

@Test func resolvesCompatibleEndpointsWithoutSendingSecretsToUnsafeURLs() {
    var s = example()
    #expect(s.endpoint?.absoluteString == "http://localhost:11434/v1/chat/completions")
    s.address = "https://gateway.example/api/v1/chat/completions/"
    #expect(s.endpoint?.absoluteString == "https://gateway.example/api/v1/chat/completions")
    s.address = "https://gateway.example"
    s.api = .responses
    #expect(s.endpoint?.absoluteString == "https://gateway.example/v1/responses")
    s.address = "https://gateway.example/openai/v1/responses"
    #expect(s.endpoint?.absoluteString == s.address)
    for address in ["https://gateway.example/v1/chat/completions", "https://username@example.net", "http://localhost.example",
                    "http://gateway.example", "file:///etc/passwd", "https://example.net?key=leak", "https://example.net/#fragment"] {
        s.address = address
        #expect(s.endpoint == nil)
    }
}

@MainActor @Test func servicesSaveSwitchDeleteAndKeepKeysIsolated() throws {
    let archive = Archive(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    defer { try? FileManager.default.removeItem(at: archive.folder) }
    let w = Workspace(archive: archive)
    let first = example()
    try w.saveService(first, key: "", makeDefault: true)
    var s = example()
    s.address = "https://example.net/v1"
    try w.saveService(s, key: "test-secret-123", makeDefault: false)
    #expect(w.settings.activeService == first)
    w.includeVisuals = true
    w.settings.defaultServiceID = s.id
    #expect(!w.includeVisuals)
    s.name = "更新名称"
    try w.saveService(s, key: "", makeDefault: false)
    let reloaded = Workspace(archive: archive)
    #expect(reloaded.settings.activeService == s)
    #expect(try archive.apiKey(for: s) == "test-secret-123")
    let settingsText = try String(contentsOf: archive.folder.appendingPathComponent("settings.json"), encoding: .utf8)
    #expect(!settingsText.contains("test-secret-123"))
    var changed = s
    changed.address = "https://other.example"
    #expect(throws: CoachError.self) { try archive.apiKey(for: changed) }
    #expect(throws: CoachError.self) { try reloaded.saveService(changed, key: "", makeDefault: true) }
    #expect(throws: CoachError.self) { try reloaded.removeService(s) }
    reloaded.settings.defaultServiceID = first.id
    try reloaded.removeService(s)
    #expect(throws: CoachError.self) { try archive.apiKey(for: s) }
    #expect(Workspace(archive: archive).settings.services.count == 1)
}

@Test func customPayloadSendsEffortAndImagesOnlyAsSelected() throws {
    let work = Session(goal: "test", minutes: 20, rules: [])
    let images = [VisualHint(second: 1, jpeg: Data([11,22]))]
    var s = example()
    let first = try Coach.payload(work, history: [], chat: false, images: images, service: s)
    #expect(first["reasoning_effort"] as? String == "medium")
    #expect(first["model"] as? String == s.model)
    #expect(first["input"] == nil)
    let messages = try #require(first["messages"] as? [[String: Any]])
    #expect(messages.last?["content"] is [[String: Any]])
    s.effort = .auto
    let chat = try Coach.payload(work, history: [], chat: true, images: images, service: s)
    #expect(chat["reasoning_effort"] == nil)
    #expect((chat["messages"] as? [[String: Any]])?.last?["content"] is String)
    s.api = .responses
    s.effort = .high
    let alt = try Coach.payload(work, history: [], chat: false, images: images, service: s)
    #expect((alt["reasoning"] as? [String: String])?["effort"] == "high")
    #expect(alt["input"] != nil)
    #expect(alt["messages"] == nil)
}

@Test func pricingRequiresExplicitCustomRatesEvenForAnOpenAIModelName() throws {
    let raw: [String: Any] = [
        "id": "r1", "model": "example-large", "choices": [["message": ["content": "ok"], "finish_reason": "stop"]],
        "usage": ["prompt_tokens": 1000, "completion_tokens": 200, "prompt_tokens_details": ["cached_tokens": 100]] as [String: Any]
    ]
    var s = example()
    let free = CoachReply(json: raw, status: 200, sessionID: nil, service: s, kind: .test)
    #expect(try free.text() == "ok")
    #expect(free.charge?.usd == nil)
    #expect(free.charge?.tokens?.cached == 100)
    #expect(free.charge?.kind == .test)
    s.rates = Rates(input: 2, output: 4, cached: 1)
    let priced = CoachReply(json: raw, status: 200, sessionID: UUID(), service: s, kind: .chat)
    #expect(priced.charge?.usd == Decimal(string: "0.0027"))
    s.rates = nil
    #expect(priced.charge?.usd == Decimal(string: "0.0027"))
}

@Test func cacheCountersDistinguishExplicitZeroFromMissingAndPositive() throws {
    let missing = try #require(TokenUse(["input_tokens": 100, "output_tokens": 3]))
    #expect(missing.cacheSummary == "缓存读取 服务未报告  ·  缓存写入 服务未报告")
    let none = try #require(TokenUse(["input_tokens": 100, "output_tokens": 3,
                                      "input_tokens_details": ["cached_tokens": 0, "cache_write_tokens": 0]]))
    #expect(none.cacheSummary == "缓存读取 未触发  ·  缓存写入 未触发")
    let read = try #require(TokenUse(["prompt_tokens": 100, "completion_tokens": 3,
                                      "prompt_tokens_details": ["cached_tokens": 10]]))
    #expect(read.cacheSummary == "缓存读取 10 tokens  ·  缓存写入 服务未报告")
    let flat = Rates(input: 3, output: 5)
    #expect(flat.cost(read) == nil)
    #expect(flat.cost(none) == Decimal(string: "0.000315"))
}

@Test func writesWithNoLifetimeDoNotPretendToBeShortWrites() throws {
    let tokens = try #require(TokenUse(["prompt_tokens": 1000, "completion_tokens": 100,
        "prompt_tokens_details": ["cached_tokens": 50, "cache_write_tokens": 250]]))
    #expect(tokens.shortWrites == 0 && tokens.longWrites == 0)
    #expect(tokens.ordinary == 700)
    #expect(tokens.cacheSummary == "缓存读取 50 tokens  ·  缓存写入 250 tokens")
    #expect(Rates(input: 2, output: 8, cached: 1).cost(tokens) == nil)
    #expect(Rates(input: 2, output: 8, cached: 1, write: 4).cost(tokens) == Decimal(string: "0.00325"))
    #expect(Rates(input: 2, output: 8, cached: 1, shortWrite: 4, longWrite: 10).cost(tokens) == nil)
}

@Test func customTimedWritesAreCountedExactlyOnce() throws {
    let usage: [String: Any] = ["input_tokens": 1000, "output_tokens": 100, "input_tokens_details": [
        "cached_tokens": 50, "cache_write_tokens": 250,
        "cache_write_tokens_details": ["ttl_30m_tokens": 200, "ttl_12h_tokens": 50]
    ] as [String: Any]]
    let tokens = try #require(TokenUse(usage))
    #expect(tokens.ordinary == 700)
    #expect(tokens.written == 250)
    #expect(Rates(input: 2, output: 8, cached: 1, shortWrite: 4, longWrite: 10).cost(tokens) == Decimal(string: "0.00355"))
    #expect(Rates(input: 2, output: 8, cached: 1, write: 4).cost(tokens) == Decimal(string: "0.00325"))
    #expect(Rates(input: 2, output: 8, cached: 1, shortWrite: 4).cost(tokens) == nil)
}

@Test func preServiceLedgerKeepsFrozenAmountWithoutInventingCacheStatuses() throws {
    let data = Data(#"[{"id":"old","model":"example-large","kind":"review","usd":0.123,"sessionID":"38BBACE3-A535-4885-B575-682025F01BB0","date":82,"tokens":{"input":1400,"cached":200,"shortWrites":0,"longWrites":0,"output":8}}]"#.utf8)
    let items = try JSONDecoder().decode([Charge].self, from: data)
    #expect(items.totalUSD == Decimal(string: "0.123"))
    #expect(items.first?.cacheSummary == "缓存读取 200 tokens  ·  缓存写入 服务未报告")
}

@MainActor @Test func twoServicesKeepIndependentSettings() throws {
    let archive = Archive(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    defer { try? FileManager.default.removeItem(at: archive.folder) }
    let w = Workspace(archive: archive)
    let first = example()
    try w.saveService(first, key: "", makeDefault: false)
    var custom = example()
    custom.rates = Rates(input: 2, output: 5, cached: 0, shortWrite: 4, longWrite: 8)
    custom.longContext = LongContext(threshold: 50000, rates: Rates(input: 10, output: 20))
    try w.saveService(custom, key: "", makeDefault: true)
    let loaded = Workspace(archive: archive)
    #expect(loaded.settings.activeService == custom)
    #expect(loaded.settings.services.first == first)
    loaded.settings.defaultServiceID = first.id
    #expect(Workspace(archive: archive).settings.activeService == first)
}

@Test func missingConfiguredServiceNeverRedirectsWork() {
    var settings = Settings()
    settings.defaultServiceID = UUID()
    #expect(settings.activeService == nil && !settings.canReview)
}
