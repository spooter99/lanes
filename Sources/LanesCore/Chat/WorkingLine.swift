import Foundation

/// The line Claude Code keeps over its prompt while it works, read off its screen: the word it has for
/// it, how much it has written, and what it's waiting for.
///
///     ✽ Herding… (8s · ↓ 512 tokens · thought for 1s)
///     ✻ Waiting for 2 background agents to finish
public struct WorkingLine: Equatable, Sendable {
    /// "Herding", or "Waiting for 2 agents".
    public var words: String
    /// "512", "1.2k".
    public var tokens: String?
    /// "thinking", "thought for 1s".
    public var note: String?
    /// Claude is done for now, and goes on once these are.
    public var isWaiting = false
    /// How much the command under way has printed.
    public var lines: Int?

    public static func read(screen rows: [String]) -> WorkingLine? {
        let rows = rows.map { $0.replacingOccurrences(of: "\0", with: " ").replacingOccurrences(of: "\u{A0}", with: " ") }
        // Nearest the prompt first. What's said before it is written further in, so only this starts at the edge.
        guard let at = rows.lastIndex(where: { $0.first.map(marks.contains) == true && ($0.contains("…") || $0.contains("Waiting for ")) }) else { return nil }
        let row = rows[at].dropFirst().trimmingCharacters(in: .whitespaces)
        if row.hasPrefix("Waiting for ") {
            // "Waiting for 1 dynamic workflow to finish" says what it is; how it runs is no news.
            var words = row.replacingOccurrences(of: " to finish", with: "")
            for word in ["background ", "dynamic "] { words = words.replacingOccurrences(of: word, with: "") }
            return WorkingLine(words: words, isWaiting: true)
        }
        guard let end = row.firstIndex(of: "…"), row.distance(from: row.startIndex, to: end) < 60 else { return nil }
        var line = WorkingLine(words: String(row[..<end]))
        let rest = row[row.index(after: end)...].trimmingCharacters(in: .whitespaces)
        if rest.hasPrefix("(") {
            for part in rest.trimmingCharacters(in: CharacterSet(charactersIn: "()")).components(separatedBy: " · ") {
                if part.hasSuffix(" tokens") { line.tokens = part.dropLast(7).trimmingCharacters(in: CharacterSet(charactersIn: "↓↑ ")) }
                else if part.hasPrefix("th") { line.note = part }
            }
        }
        for above in rows[max(0, at - 8)..<at].reversed() {
            if let found = above.firstMatch(of: #/\((?:\d+[hms] ?)+ · (\d+) lines?\)/#) { line.lines = Int(found.1); break }
        }
        return line
    }

    private static let marks: Set<Character> = ["·", "✢", "✳", "✶", "✻", "✽", "✺", "*", "∗"]
}
