import Foundation

// Keep this representation local. References are defined when first used in a
// request, so a retry or a follow-up never depends on a previous request's text.
struct ScreenLine {
    let stamp: String
    let window: String
    let fragments: [String]

    init(_ event: Moment, id: Int) {
        stamp = "#\(id) +\(clockText(event.second))"
        let location = event.display.map { $0 + (event.ambient == true ? "·旁屏 " : "·前台 ") } ?? ""
        window = Self.clean("\(location)\(event.app) | \(event.window) | \(event.source)")
        fragments = Self.clean(event.excerpt).components(separatedBy: " · ")
    }

    private static func clean(_ text: String) -> String {
        Privacy.clean(text).components(separatedBy: .newlines).joined(separator: " ")
    }
    var text: String { "\(stamp) \(window) | " + fragments.joined(separator: " · ") }
}

struct ReadingBatch {
    let text: String
    let end: Int

    static func repetitions(_ rows: [ReadingLine]) -> Set<String> {
        var seen = Set<String>(), repeated = Set<String>()
        for row in rows {
            guard let screen = row.screen else { continue }
            for fragment in screen.fragments where fragment.utf8.count >= 18 {
                if !seen.insert(fragment).inserted { repeated.insert(fragment) }
            }
        }
        return repeated
    }

    init(header: String, rows: [ReadingLine], start: Int, budget: Int,
         repeated: Set<String>, separateHistory: Bool = false) {
        var windows = [String: Int](), phrases = [String: Int]()
        var result = header
        var index = start
        while index < rows.count {
            let row = rows[index]
            if separateHistory && row.evidence.isEmpty != rows[start].evidence.isEmpty { break }
            let line: String
            if let screen = row.screen {
                let name: String
                if let id = windows[screen.window] {
                    name = "W\(id)"
                } else {
                    let id = windows.count + 1
                    windows[screen.window] = id
                    name = "W\(id)=\(screen.window)"
                }
                let parts = screen.fragments.map { fragment -> String in
                    guard repeated.contains(fragment) else { return fragment }
                    if let id = phrases[fragment] { return "~\(id)" }
                    let id = phrases.count + 1
                    phrases[fragment] = id
                    return "~\(id)=\(fragment)"
                }
                line = "\(screen.stamp) \(name) " + parts.joined(separator: " · ")
            } else {
                line = row.text
            }
            guard result.utf8.count + 1 + line.utf8.count <= budget else { break }
            result += "\n" + line
            index += 1
        }
        text = result
        end = index
    }
}
