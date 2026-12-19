import Foundation

struct GrowthReport: Encodable {
    struct Rule: Encodable {
        let name: String
        var kept = 0, missed = 0, unknown = 0
        mutating func add(_ verdict: Verdict) {
            switch verdict {
            case .kept: kept += 1
            case .missed: missed += 1
            case .unknown: unknown += 1
            }
        }
        var description: String { "\(name) 做到\(kept) 未做到\(missed) 待确认\(unknown)" }
    }

    struct Month: Encodable {
        let name: String
        var count = 0, total = 0, completed = 0, observed = 0, switches = 0
        var rules: [String: Rule] = [:]
    }

    struct Entry: Encodable {
        let id: UUID
        let date: String
        let goal: String
        let spent: Int
        let completed: Bool
        let summary: String
        let judgments: String

        enum CodingKeys: String, CodingKey { case id, date, goal, spent, completed }
    }

    let from: String
    let through: String
    let days: Int
    let total: Int
    let completed: Int
    let rules: [Rule]
    let months: [Month]
    let entries: [Entry]

    static func formatter(_ calendar: Calendar) -> DateFormatter {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.calendar = calendar
        format.timeZone = calendar.timeZone
        format.dateFormat = "yyyy-MM-dd"
        return format
    }

    init(_ history: [Session], from start: Date, through end: Date, calendar: Calendar = .current) {
        let format = Self.formatter(calendar)
        let first = calendar.startOfDay(for: start)
        let after = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: end))!
        from = format.string(from: first)
        through = format.string(from: end)
        let selected = history.filter { $0.end != nil && $0.start >= first && $0.start < after }
            .sorted { $0.start < $1.start }
        days = Set(selected.map { calendar.startOfDay(for: $0.start) }).count
        total = selected.reduce(0) { $0 + $1.spent }
        completed = selected.filter(\.completed).count
        var totals: [String: Rule] = [:], groups: [String: Month] = [:]
        var date = calendar.dateInterval(of: .month, for: first)!.start
        while date < after {
            let name = String(format.string(from: date).prefix(7))
            groups[name] = Month(name: name)
            date = calendar.date(byAdding: .month, value: 1, to: date)!
        }
        format.dateFormat = "yyyy-MM-dd HH:mm"
        entries = selected.map { work in
            let stamp = format.string(from: work.start)
            let name = String(stamp.prefix(7))
            var group = groups[name] ?? Month(name: name)
            group.count += 1
            group.total += work.spent
            if work.completed { group.completed += 1 }
            if let switches = work.timeline.switches {
                group.observed += 1
                group.switches += switches
            }
            let judgments = zip(work.rules, work.judgments).map { rule, judgment in
                totals[rule, default: Rule(name: rule)].add(judgment.effective)
                group.rules[rule, default: Rule(name: rule)].add(judgment.effective)
                return "\(rule) · \(judgment.effective.label)"
            }
            groups[name] = group
            return Entry(id: work.id, date: stamp, goal: work.goalSummary, spent: work.spent, completed: work.completed,
                         summary: String((work.memory.isEmpty ? work.review : work.memory).prefix(240)),
                         judgments: judgments.joined(separator: "，"))
        }
        rules = totals.values.sorted { $0.name < $1.name }
        months = groups.values.sorted { $0.name < $1.name }
    }

    // Only the same summary fields as historical recall. Never read archived screen text or private session chat.
    func material(question: String, conversation: [Chat] = []) -> ReadingMaterial {
        let overview = "\(from) 至 \(through)，按开始日统计，共 \(days) 天有记录，计时 \(total) 秒，\(entries.count) 次中到时 \(completed) 次。"
        let header = overview + "全期原则：" + rules.map(\.description).joined(separator: "，") + "\n当前问题：" + question
        var rows = conversation.suffix(6).map { ReadingLine(Privacy.clean(($0.user ? "上次问题 " : "上次答复 ") + $0.text)) }
        for month in months {
            let switches = month.observed == 0 ? "无切换数据" : "\(month.observed) 次有采样，观察到应用切换 \(month.switches) 次"
            let checks = month.rules.values.sorted { $0.name < $1.name }.map(\.description).joined(separator: "，")
            let stats = "\(month.name) 区间内 \(month.total) 秒，\(month.count) 次中到时 \(month.completed) 次，\(switches)。\(checks)"
            rows.append(ReadingLine(Privacy.clean(stats)))
            for e in entries where e.date.hasPrefix(month.name) {
                let state = e.completed ? "到时" : "提前结束"
                rows.append(ReadingLine(Privacy.clean("\(e.date) \(e.goal) \(e.spent)秒 \(state) \(e.judgments) 摘要：\(e.summary)")))
            }
        }
        return ReadingMaterial(header: Privacy.clean(header), rows: rows)
    }
}
