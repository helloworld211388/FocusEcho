import Foundation

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

func clockText(_ seconds: Int) -> String {
    String(format: "%02d:%02d", max(0, seconds) / 60, max(0, seconds) % 60)
}

func durationText(_ seconds: Int) -> String {
    if seconds < 60 { return "\(seconds) 秒" }
    let minutes = seconds / 60
    if minutes < 60 { return "\(minutes) 分钟" }
    return "\(minutes / 60) 小时" + (minutes % 60 == 0 ? "" : " \(minutes % 60) 分钟")
}

enum FinishAction: String, CaseIterable, Codable {
    case lock = "锁定屏幕"
    case quiet = "仅结束计时"
    case tint = "图标变色"
}

struct Settings: Codable {
    var rules: [String] = []
    var ruleTags: [String: [String]]?
    var finish: FinishAction = .lock
    var record = true
    var multiDisplay: Bool?
    var online = true
    var useHistory = true
    var customServices: [AIService]?
    var defaultServiceID: UUID?
    var excluded = "微信, WeChat, 信息, Messages, Mail, 邮件, 1Password, Bitwarden, Passwords, 密码, Keychain Access, 钥匙串访问"
    var excludedFolders: [String]?

    // Rule text is the stable key used by the existing library and growth reports.
    // Tags only organize the library. A started session has its own list of rules.
    mutating func saveRule(_ text: String, tags: [String]) {
        let name = text.trimmed
        guard !name.isEmpty else { return }
        if !rules.contains(name) { rules.append(name) }
        var labels = ruleTags ?? [:]
        var known: [String: String] = [:]
        for tag in labels.values.joined() { known[tag.lowercased()] = tag }
        var seen = Set<String>()
        let selected = tags.compactMap { value -> String? in
            let tag = value.trimmed
            guard !tag.isEmpty, seen.insert(tag.lowercased()).inserted else { return nil }
            return known[tag.lowercased()] ?? tag
        }
        labels[name] = selected.isEmpty ? nil : selected
        ruleTags = labels.isEmpty ? nil : labels
    }

    mutating func removeRule(_ name: String) {
        rules.removeAll { $0 == name }
        ruleTags?[name] = nil
        if ruleTags?.isEmpty == true { ruleTags = nil }
    }
}

struct Countdown: Codable {
    let seconds: Int
    var resumed: Date?
    private var accumulated: TimeInterval = 0

    init(minutes: Int, now: Date) {
        seconds = minutes * 60
        resumed = now
    }

    var paused: Bool { resumed == nil }
    func elapsed(_ now: Date) -> TimeInterval {
        min(Double(seconds), accumulated + max(0, resumed.map { now.timeIntervalSince($0) } ?? 0))
    }
    func remaining(_ now: Date) -> Int { Int(ceil(Double(seconds) - elapsed(now))) }
    mutating func toggle(_ now: Date) {
        accumulated = elapsed(now)
        resumed = paused ? now : nil
    }
}

enum Verdict: String, Codable {
    case kept, missed, unknown
    var label: String {
        switch self {
        case .kept: return "做到了"
        case .missed: return "没做到"
        case .unknown: return "待确认"
        }
    }
}

struct Judgment: Codable {
    var result: Verdict = .unknown
    var reason = ""
    var manual: Verdict?
    var effective: Verdict { manual ?? result }
}

struct Chat: Codable, Identifiable {
    var id = UUID()
    let user: Bool
    let text: String
}

struct Session: Codable, Identifiable {
    let id: UUID
    let start: Date
    var end: Date?
    let goals: [String]
    var goalSummary: String { goals.joined(separator: " · ") }
    let rules: [String]
    var timer: Countdown
    var timeline = Timeline()
    var judgments: [Judgment]
    var review = ""
    var memory = ""
    var chat: [Chat] = []
    var readingNotes: [ReadingNote]?

    init(goals: [String], minutes: Int, rules: [String], now: Date = Date()) {
        id = UUID()
        start = now
        self.goals = goals.map(\.trimmed).filter { !$0.isEmpty }
        self.rules = rules
        timer = Countdown(minutes: minutes, now: now)
        judgments = rules.map { _ in Judgment() }
    }

    // Decode old records in memory. Only the new goals array is encoded on save.
    private enum LegacyKeys: String, CodingKey { case goal, plan }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        if fields.contains(.goals) {
            goals = try fields.decode([String].self, forKey: .goals)
        } else {
            let old = try decoder.container(keyedBy: LegacyKeys.self)
            let text = try old.decode(String.self, forKey: .goal)
            var items = text.split(whereSeparator: \.isNewline).map { String($0).trimmed }.filter { !$0.isEmpty }
            // A plan can contain a checklist. Its line breaks are not goal separators.
            if let plan = try old.decodeIfPresent(String.self, forKey: .plan)?.trimmed,
               !plan.isEmpty, !items.contains(plan) {
                items.append(plan)
            }
            goals = items
        }
        id = try fields.decode(UUID.self, forKey: .id)
        start = try fields.decode(Date.self, forKey: .start)
        end = try fields.decodeIfPresent(Date.self, forKey: .end)
        rules = try fields.decode([String].self, forKey: .rules)
        timer = try fields.decode(Countdown.self, forKey: .timer)
        timeline = try fields.decode(Timeline.self, forKey: .timeline)
        judgments = try fields.decode([Judgment].self, forKey: .judgments)
        review = try fields.decode(String.self, forKey: .review)
        memory = try fields.decode(String.self, forKey: .memory)
        chat = try fields.decode([Chat].self, forKey: .chat)
        readingNotes = try fields.decodeIfPresent([ReadingNote].self, forKey: .readingNotes)
    }

    var spent: Int { Int(timer.elapsed(end ?? Date())) }
    var completed: Bool { end != nil && spent == timer.seconds }
    var kept: Bool {
        !judgments.isEmpty && judgments.allSatisfy { $0.effective == .kept }
    }
}

struct Awards {
    let total: Int
    let days: Int
    let faithful: Int
    let streak: Int

    init(_ history: [Session], calendar: Calendar = .current) {
        let completed = history.filter(\.completed)
        total = completed.reduce(0) { $0 + $1.spent }
        let dates = Set(completed.map { calendar.startOfDay(for: $0.start) }).sorted()
        days = dates.count
        faithful = completed.filter(\.kept).count
        var longest = 0, run = 0
        for (i, day) in dates.enumerated() {
            let consecutive = i > 0 && calendar.dateComponents([.day], from: dates[i - 1], to: day).day == 1
            run = consecutive ? run + 1 : 1
            longest = max(longest, run)
        }
        streak = longest
    }
}

// Keep each review independent. Updating a chat never rewrites earlier sessions.
struct Archive {
    var folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Shike", isDirectory: true)

    func read<T: Decodable>(_ name: String) throws -> T? {
        let url = folder.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder().decode(T.self, from: Data(contentsOf: url))
    }

    func save<T: Encodable>(_ value: T, as name: String) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let url = folder.appendingPathComponent(name)
        try JSONEncoder().encode(value).write(to: url, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    func loadSessions() throws -> [Session] {
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .filter { $0.hasPrefix("session-") && $0.hasSuffix(".json") }
            .compactMap { try read($0) as Session? }
            .sorted { $0.start > $1.start }
    }

    func remove(_ name: String) throws {
        let path = folder.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: path.path) { try FileManager.default.removeItem(at: path) }
    }

    static func file(_ id: UUID) -> String { "session-\(id).json" }
}
