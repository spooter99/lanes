import Foundation

/// Which rows of Claude Code's screen hold what it's asking.
public enum QuestionRows {
    /// From the line it draws over the question, or the screen's first words, to its last words.
    public static func find(in screen: [String]) -> ClosedRange<Int>? {
        let filled = screen.indices.filter { screen[$0].contains { !$0.isWhitespace && $0 != "\0" } }
        guard let first = filled.first, let last = filled.last else { return nil }
        func isRule(_ row: Int) -> Bool { !screen[row].isEmpty && screen[row].allSatisfy { $0 == "─" || $0 == "▔" || $0 == " " } }
        // A long one, or right across a narrow pane: a short line in what was said before isn't it,
        // and the empty cells after it don't make it longer.
        let long = min(31, max(8, (screen.map(\.count).max() ?? 0) - 2))
        func isLong(_ row: Int) -> Bool { screen[row].lazy.filter { $0 != " " }.count >= long }
        guard let rule = screen.indices.first(where: { $0 < last - 1 && isRule($0) && isLong($0) }) else { return first...last }
        var top = rule + 1
        // A blank row or two under the line is only space.
        while top < last, isRule(top) || !filled.contains(top) { top += 1 }
        return top...last
    }
}
