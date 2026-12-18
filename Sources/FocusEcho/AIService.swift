import Foundation

enum APIStyle: String, CaseIterable, Codable {
    case chat = "Chat Completions"
    case responses = "Responses"

    var path: String { self == .chat ? "/chat/completions" : "/responses" }
    static func explicit(in address: String) -> APIStyle? {
        guard var path = URLComponents(string: address.trimmed)?.percentEncodedPath else { return nil }
        while path.hasSuffix("/") { path.removeLast() }
        return allCases.first { path.hasSuffix($0.path) }
    }
}

enum Effort: String, CaseIterable, Codable {
    case auto, none, minimal, low, medium, high, xhigh, max
}

struct Rates: Codable, Equatable {
    let input: Decimal
    let output: Decimal
    var cached: Decimal?
    var write: Decimal?
    var shortWrite: Decimal?
    var longWrite: Decimal?

    func missingPrice(_ tokens: TokenUse) -> String? {
        if tokens.cached > 0 && cached == nil { return "缺少缓存读取单价" }
        if write == nil && tokens.written > 0 {
            if shortWrite == nil && longWrite == nil { return "缺少缓存写入单价" }
            if (tokens.untimedWrites ?? 0) > 0 { return "服务未报告写入时长" }
            if tokens.shortWrites > 0 && shortWrite == nil { return "缺少 30 分钟写入单价" }
            if tokens.longWrites > 0 && longWrite == nil { return "缺少 12 小时写入单价" }
        }
        return nil
    }

    func cost(_ tokens: TokenUse) -> Decimal? {
        guard missingPrice(tokens) == nil else { return nil }
        let reads = Decimal(tokens.cached) * (cached ?? 0)
        let writes: Decimal
        if let write { writes = Decimal(tokens.written) * write }
        else { writes = Decimal(tokens.shortWrites) * (shortWrite ?? 0) + Decimal(tokens.longWrites) * (longWrite ?? 0) }
        let base = Decimal(tokens.ordinary) * input + Decimal(tokens.output) * output
        return (base + reads + writes) / 1_000_000
    }
}

struct LongContext: Codable, Equatable {
    let threshold: Int
    let rates: Rates
}

struct AIService: Identifiable, Codable, Equatable {
    var id = UUID()
    var name = ""
    var address = ""
    var model = ""
    var api: APIStyle = .chat
    var effort: Effort = .auto
    var rates: Rates?

    var longContext: LongContext?

    func rates(for input: Int) -> Rates? {
        if let longContext, input > longContext.threshold { return longContext.rates }
        return rates
    }

    private static let local = ["localhost", "127.0.0.1", "::1", "[::1]"]
    var isLocal: Bool { Self.local.contains(endpoint?.host?.lowercased() ?? "") }

    var endpoint: URL? {
        guard var parts = URLComponents(string: address.trimmed), let host = parts.host?.lowercased(), !host.isEmpty,
              let scheme = parts.scheme?.lowercased(),
              scheme == "https" || (scheme == "http" && Self.local.contains(host)),
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              !address.trimmed.contains(where: { $0.isWhitespace || $0 == "\\" }) else { return nil }
        var path = parts.percentEncodedPath
        while path.hasSuffix("/") { path.removeLast() }
        if path.isEmpty { path = "/v1" }
        if let full = APIStyle.explicit(in: address) {
            guard api == full else { return nil }
        } else { path += api.path }
        parts.percentEncodedPath = path
        return parts.url
    }

    var destination: String { endpoint?.host ?? name }

    func validated() throws -> AIService {
        var clean = self
        clean.name = name.trimmed
        clean.address = address.trimmed
        clean.model = model.trimmed
        guard !clean.name.isEmpty, !clean.model.isEmpty else { throw CoachError.configuration("请填写服务名称和模型 ID。") }
        guard clean.endpoint != nil else {
            throw CoachError.configuration("请使用 HTTPS 地址或本机 HTTP 地址，检查接口类型，不要附带账号和查询参数。")
        }
        return clean
    }
}

extension Settings {
    var services: [AIService] { customServices ?? [] }
    var activeService: AIService? { services.first { $0.id == defaultServiceID } }
    var canReview: Bool { online && activeService != nil }
}

// Keep API keys out of settings, session exports and usage history. A saved key is
// valid only for the exact endpoint confirmed by the user.
extension Archive {
    private struct Credential: Codable {
        let endpoint: URL
        let key: String
    }

    private func credentialFile(_ service: AIService) -> String { "credential-\(service.id).json" }

    func apiKey(for service: AIService, replacement: String = "") throws -> String {
        guard let endpoint = service.endpoint else { throw CoachError.configuration("服务地址无效。") }
        if !replacement.trimmed.isEmpty {
            guard !replacement.trimmed.contains(where: \.isWhitespace) else {
                throw CoachError.configuration("密钥不能包含空格或换行。")
            }
            return replacement.trimmed
        }
        if let saved: Credential = try read(credentialFile(service)), saved.endpoint == endpoint { return saved.key }
        if service.isLocal { return "" }
        throw CoachError.key
    }

    func storeKey(_ key: String, for service: AIService) throws {
        guard let endpoint = service.endpoint else { return }
        if key.isEmpty { try removeKey(for: service) }
        else { try save(Credential(endpoint: endpoint, key: key), as: credentialFile(service)) }
    }

    func removeKey(for service: AIService) throws { try remove(credentialFile(service)) }
}
