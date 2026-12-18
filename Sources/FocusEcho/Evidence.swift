import Foundation

enum Privacy {
    private static let rules = [
        #"(?i)\b(?:sk[-_]|gh[pousr]_|github_pat_|xox[baprs]-)[a-z0-9_\-]{8,}"#,
        #"(?i)(?:bearer|authorization|password|passwd|secret|token|api[-_ ]?key|验证码|密码)\s*["']?\s*[:=：]?\s*\S+"#,
        #"(?i)https?://[^\s/]+@[^\s]+"#,
        #"(?i)(?:\?|#)[a-z0-9_.-]+=[^\s]+"#,
        #"[a-zA-Z0-9_\-+/=]{36,}"#,
        // Only try the beginning of each word. Retrying from every character
        // makes long CJK paragraphs quadratic even when no address is present.
        #"(?<![\w.+-])[\w.+-]+@[\w.-]+\.[a-zA-Z]{2,}"#
    ].map { try! NSRegularExpression(pattern: $0) }

    static func clean(_ text: String) -> String {
        rules.reduce(text) { value, regex in
            regex.stringByReplacingMatches(in: value, range: NSRange(value.startIndex..., in: value), withTemplate: "•••")
        }
    }

    static func isPrivate(_ title: String) -> Bool {
        ["incognito", "inprivate", "private browsing", "无痕", "隐私浏览", "无痕式", "隐身模式", "private window"]
            .contains { title.localizedCaseInsensitiveContains($0) }
    }
}

struct Moment: Codable, Identifiable {
    let id: UUID
    let second: Int
    let app: String
    let window: String
    let excerpt: String
    let source: String
    let display: String?
    let ambient: Bool?

    init(second: Int, app: String, window: String, excerpt: String, source: String,
         display: String? = nil, ambient: Bool = false) {
        id = UUID()
        self.second = second
        self.app = Privacy.clean(app)
        self.window = String(Privacy.clean(window).prefix(110))
        self.excerpt = String(Privacy.clean(excerpt).prefix(330))
        self.source = source
        self.display = display
        self.ambient = ambient ? true : nil
    }
}

struct Timeline: Codable {
    private(set) var entries: [Moment] = []
    private(set) var readings = 0
    private(set) var textReadings = 0

    // Older timelines were thinned. Their historical switch counts are unknowable.
    private(set) var switches: Int?
    private(set) var archivedCount: Int?
    private var lastFocusedApp: String?
    var count: Int { (archivedCount ?? 0) + entries.count }

    mutating func append(_ moment: Moment) {
        readings += 1
        if !moment.excerpt.isEmpty { textReadings += 1 }
        let previous = entries.last { $0.ambient == moment.ambient && (moment.ambient != true || $0.display == moment.display) }
        if let last = previous, last.app == moment.app, last.window == moment.window, last.display == moment.display,
           moment.excerpt == last.excerpt || moment.excerpt.isEmpty { return }
        if readings == 1 { switches = 0 }
        if moment.ambient != true {
            if let prior = lastFocusedApp ?? previous?.app, prior != moment.app { switches? += 1 }
            lastFocusedApp = moment.app
        }
        entries.append(moment)
    }

    // Write complete pages first. The checkpoint only references pages already on disk.
    // Leave at least one entry in memory for de-duplication at page boundaries.
    static let pageSize = 120
    mutating func flush(_ write: (Int, [Moment]) throws -> Void) rethrows {
        while entries.count > Self.pageSize {
            let offset = archivedCount ?? 0
            try write(offset, Array(entries.prefix(Self.pageSize)))
            archivedCount = offset + Self.pageSize
            entries.removeFirst(Self.pageSize)
        }
    }
}

extension Archive {
    func flush(_ work: inout Session) throws {
        let id = work.id
        try work.timeline.flush { offset, page in
            try save(page, as: "moments-\(id)-\(offset).json")
        }
    }

    func moments(_ work: Session, offset: Int? = nil) throws -> [Moment] {
        var result: [Moment] = []
        let archived = work.timeline.archivedCount ?? 0
        for start in stride(from: 0, to: archived, by: Timeline.pageSize) where offset == nil || offset == start {
            guard let page: [Moment] = try read("moments-\(work.id)-\(start).json"),
                  page.count == Timeline.pageSize else {
                throw CoachError.configuration("部分工作片段无法读取，请检查本机数据目录。")
            }
            result.append(contentsOf: page)
        }
        if offset == nil || offset == archived { result.append(contentsOf: work.timeline.entries) }
        return result
    }

    func removeMoments(_ id: UUID) throws {
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        for name in names where name.hasPrefix("moments-\(id)-") && name.hasSuffix(".json") {
            try remove(name)
        }
    }
}

// Only the temporary reader holds the previous frame's lines. Keep novel content,
// de-emphasize permanent toolbars and include changes near the bottom of a terminal.
struct TextDelta {
    private var last: Set<String> = []
    private var lastWindow = ""

    mutating func excerpt(_ lines: [String], in window: String, hints: String) -> String {
        var seen = Set<String>()
        let candidates = lines.compactMap { line -> String? in
            let clean = Privacy.clean(line.trimmed).split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard clean.count >= 2, clean.rangeOfCharacter(from: .letters) != nil || clean.contains(":"),
                  seen.insert(clean).inserted else { return nil }
            guard window != lastWindow || !last.contains(clean) else { return nil }
            return clean
        }
        last = seen
        lastWindow = window
        let keywords = hints.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count > 1 } + ["计划", "下一步", "完成", "通过", "失败", "error", "failed", "passed", "todo", "plan", "commit"]
        let ranked = candidates.enumerated().map { index, line -> (Int, Int, String) in
            let relevant = keywords.contains { line.localizedCaseInsensitiveContains($0) }
            let score = (relevant ? 100 : 0) - (line.hasPrefix("≈") ? 15 : 0) + min(line.count, 35) + (index >= candidates.count - 4 ? 10 : 0)
            return (score, index, line)
        }.sorted { $0.0 > $1.0 }
        var length = 0
        var chosen: [(Int, String)] = []
        for (_, index, line) in ranked where length < 310 {
            let clipped = line.count > 135 ? String(line.prefix(78)) + "…" + line.suffix(55) : line
            let part = String(clipped.prefix(320 - length))
            chosen.append((index, part))
            length += part.count + 3
        }
        return chosen.sorted { $0.0 < $1.0 }.map(\.1).joined(separator: " · ")
    }
}

// Compare against the last image actually read, so slow incremental edits accumulate.
struct ChangeGate {
    private var reference: [UInt8] = []
    private var context = ""
    private var lastRead = -100

    mutating func wantsOCR(_ gray: [UInt8], window: String, second: Int) -> Bool {
        let changed = reference.count != gray.count || zip(reference, gray).lazy.filter {
            abs(Int($0) - Int($1)) >= 10
        }.prefix(max(2, gray.count / 500)).count >= max(2, gray.count / 500)
        guard window != context || changed || second - lastRead >= 24 else { return false }
        reference = gray
        context = window
        lastRead = second
        return true
    }
}
