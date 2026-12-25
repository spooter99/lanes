import Foundation

/// What Lanes reads off Claude Code's own screen, as Claude Code 2.1.358 draws it. When it can't
/// tell, the person sees the screen itself.
public struct ScreenRow: Equatable, Sendable {
    public var text: String
    /// Everything after the row's first character is faint: an example, not something typed.
    public var isFaint: Bool

    public init(_ text: String, isFaint: Bool = false) {
        self.text = text
        self.isFaint = isFaint
    }
}

/// Claude Code's prompt: "❯" between two lines, then what's typed in it.
public enum PromptLine {
    /// What's typed there now: "" for an empty one (its faint example doesn't count), nil when
    /// something else is on the screen.
    public static func typed(in rows: [ScreenRow]) -> String? {
        guard let start = rows.lastIndex(where: { isPrompt($0.text) }), start > 0, isRule(rows[start - 1].text) else { return nil }
        guard let end = rows[(start + 1)...].firstIndex(where: { isRule($0.text) }) else { return nil }
        guard !rows[start].isFaint else { return "" }
        let first = rows[start].text.drop { $0 == "❯" || $0.isWhitespace }
        // What it says there while messages wait to be read.
        if first.hasPrefix("Press up to edit queued") { return "" }
        return ([String(first)] + rows[(start + 1)..<end].map(\.text)).map { $0.trimmingCharacters(in: .whitespaces) }
            .joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A hard space follows it: messages said before have an ordinary one, and so do menus.
    private static func isPrompt(_ row: String) -> Bool { row.hasPrefix("❯\u{A0}") || row == "❯" }

    static func isRule(_ row: String) -> Bool {
        let row = row.trimmingCharacters(in: .whitespaces)
        return row.count >= 8 && row.allSatisfy { $0 == "─" }
    }
}

/// The answer to a question on the side (`/btw`), which Claude Code shows over its prompt: a line of
/// "▔", the question, the answer under it, and "c to copy · f to fork · esc to close".
public enum SideAnswer: Equatable, Sendable {
    /// The question is up; its answer isn't all there.
    case waiting
    case answer(String)
    /// More than fits on the screen: it's read there.
    case scrolls

    /// nil when no question on the side is up, or it's another one.
    public static func read(_ rows: [String], question: String) -> SideAnswer? {
        guard let top = rows.lastIndex(where: isEdge) else { return nil }
        let wanted = key("/btw" + question)
        // Earlier ones can be listed above it.
        guard let asked = rows.indices.last(where: { $0 > top && rows[$0].trimmingCharacters(in: .whitespaces).hasPrefix("/btw") }) else { return nil }
        var said = key(rows[asked]), last = asked
        while said.count < wanted.count, last + 1 < rows.count, !key(rows[last + 1]).isEmpty { last += 1; said += key(rows[last]) }
        guard said == wanted || said.hasSuffix("…") && wanted.hasPrefix(said.dropLast()) else { return nil }
        guard let foot = rows.indices.last(where: { $0 > last && rows[$0].contains("esc to close") }), rows[foot].contains("c to copy") else { return .waiting }
        if rows[foot].contains("scroll") || rows[foot].contains("↑") { return .scrolls }
        let lines = rows[(last + 1)..<foot].map { $0.hasPrefix("    ") ? String($0.dropFirst(4)) : $0.trimmingCharacters(in: .whitespaces) }
        let text = unwrapped(lines, columns: rows[top].count)
        return text.isEmpty ? .waiting : .answer(text)
    }

    /// Whether any question on the side is up, so Escape closes it and nothing else.
    public static func isOpen(_ rows: [String]) -> Bool {
        guard let top = rows.lastIndex(where: isEdge) else { return false }
        let under = rows[(top + 1)...].map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return under.contains { $0.hasPrefix("/btw") } && under.suffix(3).contains { $0.contains("esc to close") }
    }

    private static func isEdge(_ row: String) -> Bool {
        let row = row.trimmingCharacters(in: .whitespaces)
        return row.count >= 8 && row.allSatisfy { $0 == "▔" }
    }

    private static func key(_ text: String) -> String { text.filter { !$0.isWhitespace } }

    /// The terminal breaks long lines to fit: a line goes on from the one before it when its first
    /// word wouldn't have fitted there. Lines well short of the edge (code, a list) stay as they are.
    static func unwrapped(_ lines: [String], columns: Int) -> String {
        let width = max(lines.map(\.count).max() ?? 0, columns - 10)
        var out: [String] = [], before = ""
        for line in lines.map({ $0.replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression) }) {
            let word = line.drop { $0 == " " }.prefix { $0 != " " }
            let startsItem = line.range(of: #"^\s*([-*•◦]|\d+[.)])\s"#, options: .regularExpression) != nil
            if !before.isEmpty, !word.isEmpty, !startsItem, before.count + 1 + word.count > width {
                out[out.count - 1] += " " + line.trimmingCharacters(in: .whitespaces)
            } else {
                out.append(line)
            }
            before = line
        }
        return out.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
