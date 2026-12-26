import Foundation

/// What Claude Code's screen asks, read from its rows, so Lanes can show it with buttons of its own.
/// Claude Code still asks and is still answered there: Lanes presses the key a person would. Anything
/// that doesn't read exactly as expected is nil, and Lanes shows the terminal itself instead.
public struct ScreenQuestion: Equatable, Sendable {
    public struct Option: Equatable, Sendable {
        /// The key that picks it, or ticks it. A plain list (trusting a folder) has none.
        public var number: Int?
        public var label: String
        public var detail: String?
        /// For questions with several answers.
        public var isTicked: Bool?
    }

    /// One of several questions asked together: "Fruit ✔".
    public struct Tab: Equatable, Sendable {
        public var name: String
        public var isAnswered: Bool
    }

    public var tabs: [Tab] = []
    /// What it's about, before the question: "Bash command", "Create made.txt and list the directory".
    public var heading: [String] = []
    /// The command, the change or the page it asks about, as Claude Code draws it.
    public var code: [String] = []
    /// What was answered so far, before sending several: "Fruit: Pear".
    public var question = ""
    public var options: [Option] = []
    /// The option Claude Code's own cursor is on.
    public var selected: Int?
    /// After the options, for several answers: "Next" or "Submit"; and whether the cursor is on it.
    public var goOn: String?
    public var isOnGoOn = false
    /// The cursor is where an answer is typed.
    public var isTyping = false

    /// The same question, wherever its cursor is and whatever is ticked: safe to answer.
    public func isSame(as other: ScreenQuestion) -> Bool {
        question == other.question && heading == other.heading && code == other.code && tabs.map(\.name) == other.tabs.map(\.name)
            && options.map(\.number) == other.options.map(\.number)
            && zip(options, other.options).allSatisfy { $0.label == $1.label || $0.label.isEmpty || $1.label.isEmpty || isTyping || other.isTyping }
    }

    private static let pointer = "❯"

    public static func read(_ screen: [String]) -> ScreenQuestion? {
        guard let asked = QuestionRows.find(in: screen) else { return nil }
        let width = screen.map(\.count).max() ?? 0
        let rows = screen[asked].map { row -> String in
            var row = row.replacingOccurrences(of: "\0", with: " ").replacingOccurrences(of: "\u{A0}", with: " ")
            while row.last == " " { row.removeLast() }
            return row
        }
        guard let found = numbered(rows, width: width) ?? plain(rows) else { return nil }
        var result = ScreenQuestion()
        result.options = found.options
        result.selected = found.selected

        // After the options: "Next" or "Submit", then what the keys do. Without those it isn't all drawn yet.
        var rest = rows[found.end...].drop { $0.isEmpty }.map { $0 }
        if found.end < rows.count, let word = goOnWord(rows[found.end]) {
            result.goOn = word
            result.isOnGoOn = rows[found.end].contains(pointer)
            rest.removeFirst()
        }
        let hints = rest.joined(separator: " ").lowercased()
        guard hints.contains("esc to"), rest.filter({ !$0.isEmpty }).count <= 3 else { return nil }
        // An answer that couldn't be read with the others: its own screen shows them all, a card would leave it out.
        guard !rest.contains(where: { $0.contains(#/^\s*(❯\s*)?\d{1,2}\. \S/#) }) else { return nil }
        result.isTyping = hints.contains("enter to submit") && result.selected != nil
        if result.isOnGoOn { result.selected = nil }

        read(above: Array(rows[top(above: found.start, in: rows, width: width)..<found.start]), into: &result)
        return result.question.isEmpty && result.heading.isEmpty ? nil : result
    }

    private struct Found { var options: [Option]; var selected: Int?; var start: Int; var end: Int }

    /// "❯ 1. Yes", "  2. [✔] Salt", with what continues each on the rows under it.
    private static func numbered(_ rows: [String], width: Int) -> Found? {
        func parts(_ row: String) -> (number: Int, label: String, column: Int, pointed: Bool, ticked: Bool?)? {
            guard let m = row.wholeMatch(of: #/(\s*)(❯\s*)?(\d{1,2})\. (\[(.)\] ?)?(.*)/#), let number = Int(m.3) else { return nil }
            return (number, String(m.6), row.count - m.6.count, m.2 != nil, m.5.map { $0 != " " })
        }
        // From the end: what's asked about may hold a numbered list of its own.
        guard let start = rows.indices.last(where: { parts(rows[$0])?.number == 1 }) else { return nil }
        var found = Found(options: [], start: start, end: start)
        var column = 0
        var row = start
        while row < rows.count {
            if let option = parts(rows[row]) {
                guard option.number == found.options.count + 1 else { return nil }
                column = option.column
                if option.pointed { found.selected = found.options.count }
                let words = option.label.components(separatedBy: " · ")
                found.options.append(Option(number: option.number, label: words[0], detail: words.count > 1 ? words.dropFirst().joined(separator: " · ") : nil, isTicked: option.ticked))
            } else {
                let words = rows[row].trimmingCharacters(in: .whitespaces)
                let indent = rows[row].prefix { $0 == " " }.count
                guard !words.isEmpty, indent >= column, goOnWord(rows[row]) == nil, var last = found.options.last else { break }
                // A label goes on under itself only when its next word had no room left on its row.
                let next = words.prefix { $0 != " " }.count
                let wrapped = rows[row - 1].count + 1 + next > width - 4
                if last.detail != nil { last.detail! += " " + words } else if wrapped { last.label += " " + words } else { last.detail = words }
                found.options[found.options.count - 1] = last
            }
            row += 1
        }
        found.end = row
        // A key that does the same is no part of the answer.
        for i in found.options.indices { found.options[i].label = found.options[i].label.replacing(#/ \((shift\+tab|esc)\)$/#, with: "") }
        return found.options.count > 1 ? found : nil
    }

    /// A list without numbers, as when it asks to trust a folder: "❯ No, exit" and the rows beside it.
    private static func plain(_ rows: [String]) -> Found? {
        guard let on = rows.lastIndex(where: { $0.contains(pointer) }), let mark = rows[on].firstIndex(of: "❯") else { return nil }
        let column = rows[on].distance(from: rows[on].startIndex, to: mark) + 2
        func isOption(_ row: Int) -> Bool {
            rows.indices.contains(row) && (row == on || (rows[row].count > column && rows[row].prefix(column).allSatisfy { $0 == " " } && rows[row].dropFirst(column).first != " "))
        }
        var start = on, end = on + 1
        while isOption(start - 1) { start -= 1 }
        while isOption(end) { end += 1 }
        guard end - start > 1, end < rows.count, rows[end].isEmpty, rows[end...].contains(where: { $0.lowercased().contains("enter to confirm") }) else { return nil }
        return Found(options: rows[start..<end].map { Option(number: nil, label: String($0.dropFirst(column))) }, selected: on - start, start: start, end: end)
    }

    private static func goOnWord(_ row: String) -> String? {
        let word = row.replacingOccurrences(of: pointer, with: "").trimmingCharacters(in: .whitespaces)
        return word == "Next" || word == "Submit" ? word : nil
    }

    private static func isDashes(_ row: String) -> Bool { row.count > 8 && row.allSatisfy { "╌┄┈ ".contains($0) } }

    /// The question starts under the nearest line drawn right across: what's over that is older.
    private static func top(above options: Int, in rows: [String], width: Int) -> Int {
        let long = min(31, max(8, width - 2))
        // Lines of its own inside the command or the change it's about are part of that.
        let below = rows[..<options].lastIndex(where: isDashes) ?? options
        let words = rows[..<below].lastIndex { !isDashes($0) } ?? 0
        let above = rows[..<words].lastIndex(where: isDashes) ?? below
        return rows[..<options].indices.last { row in
            !(above < row && row < below) && rows[row].allSatisfy { "─▔ ".contains($0) } && rows[row].lazy.filter { $0 != " " }.count >= long
        }.map { $0 + 1 } ?? 0
    }

    /// What it's about, what's between the dashed lines, and the question: the last words before the options.
    private static func read(above rows: [String], into result: inout ScreenQuestion) {
        var rows = rows
        let dashes = rows.indices.filter { isDashes(rows[$0]) }
        if let first = dashes.first, let last = dashes.last, last > first {
            let code = rows[(first + 1)..<last].filter { !isDashes($0) }
            let indent = code.filter { !$0.isEmpty }.map { $0.prefix { $0 == " " }.count }.min() ?? 0
            result.code = code.map { String($0.dropFirst(indent)) }
            rows = Array(rows[..<first]) + [""] + Array(rows[(last + 1)...])
        }
        // Words in a narrow pane are drawn with a bar beside them.
        let words = rows.map { $0.drop { " │┃▏▎|".contains($0) }.trimmingCharacters(in: .whitespaces) }
        var groups = words.split(separator: "").map { Array($0) }
        if let first = groups.first?.first, first.hasPrefix("Ask ") {
            let names = first.dropFirst(4).components(separatedBy: "  ").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " ·")) }.filter { !$0.isEmpty }
            // Asked together, they're beside each other, with sending them last.
            if names.count > 1 { result.tabs = names.map { Tab(name: $0.replacingOccurrences(of: " ✔", with: ""), isAnswered: $0.hasSuffix("✔")) } }
            groups[0].removeFirst()
            if groups[0].isEmpty { groups.removeFirst() }
        }
        guard let last = groups.popLast() else { return }
        // Answers so far keep a line each; a question's own lines run on.
        let answers = last.count > 1 && last.allSatisfy { $0.contains(#/^[^:]+:  +\S/#) }
        result.question = answers ? last.map { $0.replacing(#/: {2,}/#, with: ": ") }.joined(separator: "\n") : last.joined(separator: " ")
        // What's at the right edge of a heading is about keys ("ctrl+x r to report…").
        result.heading = groups.flatMap { $0 }.map { $0.components(separatedBy: "   ")[0] }
    }
}
