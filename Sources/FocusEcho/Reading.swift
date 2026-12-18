import Foundation

struct ReadingLine {
    let text: String
    let evidence: Set<Int>

    init(_ text: String, evidence: Set<Int> = []) {
        self.text = text
        self.evidence = evidence
    }

    // A long plan, pasted chat message or rule can exceed one entire request.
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
    static let initialBudget = 48_000
    private static let minimum = 1_500

    private static func cited(_ text: String, in rows: [ReadingLine]) -> Set<Int> {
        let allowed = Set(rows.flatMap(\.evidence))
        let ids = text.matches(of: #/#([0-9]+)/#).compactMap { Int($0.1) }
        return allowed.intersection(ids)
    }

    // The model can select at most three existing ranges from this session.
    // A response never supplies a file path, a command, or another session ID.
    static func followUp(_ material: ReadingMaterial, notes: [ReadingNote],
                         submit: (Charge.Kind, String, [VisualHint]) async throws -> String) async throws -> ReadingResult {
        var index = ReadingMaterial(header: material.header, rows: material.rows.filter { $0.evidence.isEmpty })
        for (i, note) in notes.enumerated() {
            index.rows.append(ReadingLine("段\(i + 1)（#\(note.from) 至 #\(note.through)）\(note.text)"))
        }
        let plan = try await run(index, kind: .lookup, submit: submit)
        let ids = (try? JSONDecoder().decode([Int].self, from: Data(plan.answer.utf8))) ?? []
        var ranges: [ClosedRange<Int>] = []
        for id in ids where id > 0 && id <= notes.count {
            let note = notes[id-1]
            guard note.from > 0, note.from <= note.through else { continue }
            let range = note.from...note.through
            if !ranges.contains(range) { ranges.append(range) }
            if ranges.count == 3 { break }
        }
        if ranges.isEmpty {
            index.rows.append(ReadingLine("本次仅有分段摘要。缺少细节请直说，不要推测。"))
        } else {
            index.rows.append(ReadingLine("以下为按问题调取的本次原文节选，优先核对。"))
            index.rows += material.rows.filter { row in
                row.evidence.contains { id in ranges.contains { $0.contains(id) } }
            }
        }
        return try await run(index, kind: .chat, submit: submit)
    }

    static func run(_ material: ReadingMaterial, kind: Charge.Kind, images: [VisualHint] = [],
                    submit: (Charge.Kind, String, [VisualHint]) async throws -> String) async throws -> ReadingResult {
        var input = material
        var budget = initialBudget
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
            if size <= budget {
                do {
                    let mode: Charge.Kind = kind == .visual && visuals.isEmpty ? .review : kind
                    let answer = try await submit(mode, input.text, visuals)
                    return ReadingResult(notes: notes, answer: answer, evidence: Set(input.rows.flatMap(\.evidence)),
                                         skippedImages: !images.isEmpty && visuals.isEmpty)
                } catch CoachError.context {
                    if !visuals.isEmpty { visuals = []; continue }
                    // Force the next attempt to do less work, even for short inputs.
                    budget = min(budget / 2, size / 2)
                    guard budget >= minimum else { throw CoachError.context }
                    continue
                }
            }
            guard levels < 8 else { throw CoachError.context }
            levels += 1
            var reduced: [ReadingLine] = []
            var rows = input.rows
            var cursor = 0
            while cursor < rows.count {
                try Task.checkCancellation()
                let room = budget - input.header.utf8.count - 1
                if rows[cursor].text.utf8.count > room {
                    let pieces = rows[cursor].split(at: room)
                    rows.replaceSubrange(cursor...cursor, with: pieces)
                }
                var end = cursor, bytes = input.header.utf8.count
                while end < rows.count && bytes + 1 + rows[end].text.utf8.count <= budget {
                    // Keep historical memories out of reusable screen notes.
                    if collecting && levels == 1 && rows[end].evidence.isEmpty != rows[cursor].evidence.isEmpty { break }
                    bytes += 1 + rows[end].text.utf8.count
                    end += 1
                }
                let batch = ReadingMaterial(header: input.header, rows: Array(rows[cursor..<end]))
                do {
                    let summary = try await submit(.reading, batch.text, [])
                    let clean = Privacy.clean(summary)
                    if collecting && levels == 1, let first = batch.rows.first?.evidence.min(),
                       let last = batch.rows.last?.evidence.max() {
                        notes.append(ReadingNote(from: first, through: last, text: clean))
                    }
                    reduced.append(ReadingLine(clean, evidence: cited(clean, in: batch.rows)))
                    cursor = end
                } catch CoachError.context {
                    // Retry only the rejected slice. Preserve successful reductions.
                    budget = min(budget / 2, bytes - 1)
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
