import Foundation

struct ReadingLine {
    let text: String
    let evidence: Set<Int>
    let screen: ScreenLine?

    init(_ moment: Moment, id: Int) {
        let line = ScreenLine(moment, id: id)
        text = line.text
        evidence = [id]
        screen = line
    }

    init(_ text: String, evidence: Set<Int> = []) {
        self.text = text
        self.evidence = evidence
        screen = nil
    }

    // A long goal, pasted chat message or rule can exceed one entire request.
    func split(at bytes: Int) -> [ReadingLine] {
        guard text.utf8.count > bytes else { return [self] }
        var parts: [ReadingLine] = []
        var piece = ""
        for scalar in text.unicodeScalars {
            if piece.utf8.count + scalar.utf8.count > bytes {
                parts.append(ReadingLine(piece, evidence: evidence))
                piece = ""
            }
            piece.unicodeScalars.append(scalar)
        }
        parts.append(ReadingLine(piece, evidence: evidence))
        return parts
    }
}

struct ReadingMaterial {
    var header: String
    var rows: [ReadingLine]
    var text: String { ([header] + rows.map(\.text)).joined(separator: "\n") }
}

struct ReadingNote: Codable {
    let from: Int
    let through: Int
    let text: String
}

struct ReadingResult {
    let notes: [ReadingNote]
    let answer: String
    let evidence: Set<Int>
    let skippedImages: Bool
}

enum ReaderLoop {
    // Bound the material in UTF-8 bytes independently of the provider's tokenizer.
    // Instructions, the response schema and output tokens are additional overhead.
    static let initialBudget = 160_000
    private static let minimum = 1_500

    // The configured price threshold is in tokens. Use a conservative byte cap
    // with room for instructions. Never go below the old batch size on price alone.
    static func budget(for service: AIService) -> Int {
        guard let threshold = service.longContext?.threshold, threshold > 0 else { return initialBudget }
        return min(initialBudget, max(48_000, threshold - 4_096))
    }

    private static func cited(_ text: String, in rows: [ReadingLine]) -> Set<Int> {
        let allowed = Set(rows.flatMap(\.evidence))
        let ids = text.matches(of: #/#([0-9]+)/#).compactMap { Int($0.1) }
        return allowed.intersection(ids)
    }

    // A larger first pass can now finish without generating any notes. For a
    // subsequent question, use an inexpensive time/window directory in that case.
    static func localIndex(_ material: ReadingMaterial) -> [ReadingNote] {
        let events = material.rows.filter { $0.screen != nil }
        let first = ReadingBatch(header: "", rows: events, start: 0, budget: 48_000,
                                 repeated: ReadingBatch.repetitions(events))
        guard first.end < events.count else { return [] }
        return stride(from: 0, to: events.count, by: 96).compactMap { start in
            let page = events[start...].prefix(96)
            guard let begin = page.first, let end = page.last,
                  let low = begin.evidence.first, let high = end.evidence.first,
                  let from = begin.screen, let to = end.screen else { return nil }
            var seen = Set<String>()
            let titles = page.compactMap(\.screen).map(\.window).filter { seen.insert($0).inserted }
            let label = titles.prefix(5).map { String($0.prefix(56)) }.joined(separator: "、")
            return ReadingNote(from: low, through: high, text: "窗口索引（非结论）\(from.stamp) 到 \(to.stamp) \(label)")
        }
    }

    private struct Lookup: Decodable {
        let answer: String?
        let evidence: [Int]?
    }

    // The model can select at most three existing ranges from this session.
    // A response never supplies a file path, a command, or another session ID.
    static func followUp(_ material: ReadingMaterial, notes: [ReadingNote], maxBytes: Int = initialBudget,
                         submit: (Charge.Kind, String, [VisualHint]) async throws -> String) async throws -> ReadingResult {
        var index = ReadingMaterial(header: material.header, rows: material.rows.filter { $0.evidence.isEmpty })
        for (i, note) in notes.enumerated() {
            index.rows.append(ReadingLine("段\(i + 1)（#\(note.from) 至 #\(note.through)）\(note.text)"))
        }
        let plan = try await run(index, kind: .lookup, maxBytes: maxBytes, submit: submit)
        let data = Data(plan.answer.utf8)
        let decision = try? JSONDecoder().decode(Lookup.self, from: data)
        if let answer = decision?.answer?.trimmed, !answer.isEmpty, decision?.evidence?.isEmpty != false {
            return ReadingResult(notes: [], answer: answer, evidence: [], skippedImages: false)
        }
        // Accept a short neighborhood only for IDs present in this session.
        // Older services can still return an array of segment numbers.
        let valid = Set(material.rows.flatMap(\.evidence))
        var ranges: [ClosedRange<Int>] = []
        for id in decision?.evidence ?? [] where id > 0 && id <= Int.max - 5 && valid.contains(id) {
            if ranges.contains(where: { $0.contains(id) }) { continue }
            ranges.append(max(1, id - 5)...(id + 5))
            if ranges.count == 3 { break }
        }
        let ids = (try? JSONDecoder().decode([Int].self, from: data)) ?? []
        for id in ids where id > 0 && id <= notes.count {
            let note = notes[id-1]
            guard note.from > 0, note.from <= note.through else { continue }
            let range = note.from...note.through
            if !ranges.contains(range) { ranges.append(range) }
            if ranges.count == 3 { break }
        }
        if ranges.isEmpty {
            index.rows.append(ReadingLine("本次仅有索引和已有摘要。缺少细节请直说，不要推测。"))
        } else {
            index.rows.append(ReadingLine("以下为按问题调取的本次原文节选，优先核对。"))
            index.rows += material.rows.filter { row in
                row.evidence.contains { id in ranges.contains { $0.contains(id) } }
            }
        }
        return try await run(index, kind: .chat, maxBytes: maxBytes, submit: submit)
    }

    static func run(_ material: ReadingMaterial, kind: Charge.Kind, images: [VisualHint] = [],
                    maxBytes: Int = initialBudget,
                    submit: (Charge.Kind, String, [VisualHint]) async throws -> String) async throws -> ReadingResult {
        var input = material
        var budget = min(initialBudget, max(minimum, maxBytes))
        var visuals = images
        var levels = 0
        var notes: [ReadingNote] = []
        let collecting = kind == .review || kind == .visual
        while true {
            try Task.checkCancellation()
            // Keep the usual goal and question in each pass. Oversize metadata
            // goes through the same reader as other records, never prefix-clipped.
            if input.header.utf8.count > budget / 2 {
                input.rows.insert(ReadingLine(input.header), at: 0)
                input.header = ""
            }
            let size = input.header.utf8.count + input.rows.reduce(0) { $0 + 1 + $1.text.utf8.count }
            let repeated = ReadingBatch.repetitions(input.rows)
            let direct = ReadingBatch(header: input.header, rows: input.rows, start: 0, budget: budget, repeated: repeated)
            if direct.end == input.rows.count {
                do {
                    let mode: Charge.Kind = kind == .visual && visuals.isEmpty ? .review : kind
                    let answer = try await submit(mode, direct.text, visuals)
                    return ReadingResult(notes: notes, answer: answer, evidence: Set(input.rows.flatMap(\.evidence)),
                                         skippedImages: !images.isEmpty && visuals.isEmpty)
                } catch CoachError.context {
                    if !visuals.isEmpty { visuals = []; continue }
                    // Force the next attempt to do less work, even for short inputs.
                    budget = min(budget / 2, direct.text.utf8.count / 2)
                    guard budget >= minimum else { throw CoachError.context }
                    continue
                }
            }
            guard levels < 8 else { throw CoachError.context }
            levels += 1
            var reduced: [ReadingLine] = []
            var rows = input.rows
            // A handful of past summaries can go straight to the final review.
            // Never send them to a dedicated reading call or mix them into screen notes.
            if collecting && levels == 1 {
                let past = rows.prefix { $0.evidence.isEmpty }
                if past.count < rows.count && past.reduce(0, { $0 + $1.text.utf8.count + 1 }) <= budget / 4 {
                    reduced.append(contentsOf: past)
                    rows.removeFirst(past.count)
                }
            }
            var cursor = 0
            while cursor < rows.count {
                try Task.checkCancellation()
                let room = budget - input.header.utf8.count - 1
                let batch = ReadingBatch(header: input.header, rows: rows, start: cursor, budget: budget,
                                         repeated: repeated, separateHistory: collecting && levels == 1)
                let end = batch.end
                if end == cursor {
                    // A single too-large row loses its optional shorthand before splitting.
                    let row = rows[cursor]
                    let plain = ReadingLine(row.text, evidence: row.evidence)
                    rows.replaceSubrange(cursor...cursor, with: plain.split(at: room))
                    continue
                }
                let batchRows = Array(rows[cursor..<end])
                do {
                    let summary = try await submit(.reading, batch.text, [])
                    let clean = Privacy.clean(summary)
                    if collecting && levels == 1, let first = batchRows.first?.evidence.min(),
                       let last = batchRows.last?.evidence.max() {
                        notes.append(ReadingNote(from: first, through: last, text: clean))
                    }
                    reduced.append(ReadingLine(clean, evidence: cited(clean, in: batchRows)))
                    cursor = end
                } catch CoachError.context {
                    // Retry only the rejected slice. Preserve successful reductions.
                    budget = min(budget / 2, batch.text.utf8.count - 1)
                    guard budget >= minimum else { throw CoachError.context }
                    if input.header.utf8.count > budget / 2 {
                        rows.insert(ReadingLine(input.header), at: cursor)
                        input.header = ""
                    }
                }
            }
            guard reduced.reduce(0, { $0 + 1 + $1.text.utf8.count }) < size else { throw CoachError.context }
            input.rows = reduced
        }
    }
}
