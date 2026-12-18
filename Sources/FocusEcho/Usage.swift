import Foundation

struct TokenUse: Codable {
    let input: Int
    let output: Int
    let cached: Int
    let shortWrites: Int
    let longWrites: Int
    // Missing counters are different from explicit zeroes. Legacy records did
    // not preserve the distinction, so only positive legacy counts are certain.
    let readReported: Bool?
    let writeReported: Bool?
    let untimedWrites: Int?
    var written: Int { shortWrites + longWrites + (untimedWrites ?? 0) }
    var ordinary: Int { input - cached - written }
    var cacheSummary: String {
        func status(_ count: Int, reported: Bool?) -> String {
            if count > 0 { return "\(count) tokens" }
            return reported == true ? "未触发" : "服务未报告"
        }
        return "缓存读取 \(status(cached, reported: readReported))  ·  缓存写入 \(status(written, reported: writeReported))"
    }

    init?(_ usage: [String: Any]) {
        guard let input = (usage["input_tokens"] ?? usage["prompt_tokens"]) as? Int,
              let output = (usage["output_tokens"] ?? usage["completion_tokens"]) as? Int,
              input >= 0, output >= 0 else { return nil }
        let detail = (usage["input_tokens_details"] ?? usage["prompt_tokens_details"]) as? [String: Any]
        let writes = detail?["cache_write_tokens_details"] as? [String: Any]
        let read = (detail?["cached_tokens"] ?? usage["prompt_cache_hit_tokens"]) as? Int
        let total = (detail?["cache_write_tokens"] ?? usage["cache_write_tokens"]) as? Int
        let long = writes?["ttl_12h_tokens"] as? Int
        let short = writes?["ttl_30m_tokens"] as? Int
        readReported = read != nil
        writeReported = total != nil || long != nil || short != nil
        cached = read ?? 0
        shortWrites = short ?? 0
        longWrites = long ?? 0
        guard cached >= 0, cached <= input, shortWrites >= 0, shortWrites <= input - cached,
              longWrites >= 0, longWrites <= input - cached - shortWrites else { return nil }
        let known = shortWrites + longWrites
        let sum = total ?? known
        guard sum >= known, sum <= input - cached, short == nil || long == nil || sum == known else { return nil }
        untimedWrites = sum - known
        self.input = input
        self.output = output
    }
}

struct Charge: Identifiable, Codable {
    enum Kind: String, Codable {
        case review, visual, chat, test, reading, growth, lookup
        var label: String {
            switch self {
            case .review: return "文字复盘"
            case .visual: return "图文复盘"
            case .chat: return "复盘对话"
            case .lookup: return "摘要问答与定位"
            case .reading: return "分段阅读"
            case .growth: return "成长报告"
            case .test: return "测试服务"
            }
        }
    }

    let id: String
    let sessionID: UUID?
    let serviceName: String?
    let date: Date
    let model: String
    let kind: Kind
    let tokens: TokenUse?
    // Freeze the estimate at request time so a future price change won't rewrite history.
    let usd: Decimal?
    let priceNote: String?
    var cacheSummary: String { tokens?.cacheSummary ?? "缓存读取和写入 服务未报告" }

    init(json: [String: Any], sessionID: UUID?, service: AIService, kind: Kind) {
        let responseID = (json["id"] as? String)?.trimmed
        let rawID = responseID.flatMap { $0.isEmpty ? nil : $0 } ?? UUID().uuidString
        id = service.id.uuidString + "/" + rawID
        self.sessionID = sessionID
        serviceName = service.name
        date = ((json["created_at"] ?? json["created"]) as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) } ?? Date()
        model = json["model"] as? String ?? service.model
        self.kind = kind
        tokens = (json["usage"] as? [String: Any]).flatMap(TokenUse.init)
        let tier = json["service_tier"] as? String ?? "default"
        if tokens != nil, !["default", "standard", "auto"].contains(tier) {
            usd = nil
            priceNote = "未配置此服务等级的单价"
        } else if let tokens, let rates = service.rates(for: tokens.input) {
            usd = rates.cost(tokens)
            priceNote = rates.missingPrice(tokens)
        } else {
            usd = nil
            priceNote = tokens == nil ? "服务未报告完整用量" : "未设置单价"
        }
    }
}

enum CostPeriod: String, CaseIterable {
    case today = "今天", month = "本月", all = "累计"

    func entries(in charges: [Charge], at now: Date, calendar: Calendar = .current) -> [Charge] {
        guard self != .all else { return charges }
        return charges.filter { calendar.isDate($0.date, equalTo: now, toGranularity: self == .today ? .day : .month) }
    }
}

extension Array where Element == Charge {
    var totalUSD: Decimal? {
        let amounts = compactMap(\.usd)
        if amounts.isEmpty && !isEmpty { return nil }
        return amounts.reduce(0, +)
    }
    var unpriced: Int { filter { $0.usd == nil }.count }
}

func dollars(_ usd: Decimal?) -> String {
    guard let usd else { return "未统计" }
    if usd > 0 && usd < 0.000001 { return "<$0.000001" }
    return usd.formatted(.currency(code: "USD").locale(Locale(identifier: "en_US"))
        .precision(.fractionLength(2...6)))
}
