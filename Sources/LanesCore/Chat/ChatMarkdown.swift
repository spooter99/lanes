import Foundation

/// Splits Markdown into the blocks the chat and the reading view draw. The words inside a block
/// (bold, links, code) are left to Foundation's own Markdown.
public enum ChatMarkdown {
    public indirect enum Block: Equatable, Sendable {
        case heading(Int, String)
        case paragraph(String)
        case code(language: String, String)
        case list([ListItem])
        case quote([Block])
        case table(header: [String], rows: [[String]], alignments: [Alignment])
        case rule
    }
    public enum Alignment: Equatable, Sendable { case leading, center, trailing }

    public struct ListItem: Equatable, Sendable {
        public var depth: Int
        /// "1.", "2."… or nil for a bullet.
        public var number: String?
        /// A task's box: ticked or not; nil when it isn't a task.
        public var done: Bool?
        public var text: String

        public init(depth: Int, number: String? = nil, done: Bool? = nil, text: String) {
            self.depth = depth
            self.number = number
            self.done = done
            self.text = text
        }
    }

    public static func blocks(_ markdown: String) -> [Block] { blocks(markdown, depth: 0) }

    /// `depth`: how many quotations it's inside. A row of ">" isn't a hundred of them: past a few, it's only text.
    private static func blocks(_ markdown: String, depth: Int) -> [Block] {
        var out: [Block] = []
        var lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false).map(String.init)[...]
        var paragraph: [String] = []
        func close() {
            let text = paragraph.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { out.append(.paragraph(text)) }
            paragraph = []
        }
        while let line = lines.first {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let fence = fence(trimmed) {
                close()
                lines.removeFirst()
                // A block inside a list item is indented with it: the code itself isn't.
                let indent = line.prefix { $0 == " " }.count
                var body: [String] = []
                while let next = lines.first {
                    lines.removeFirst()
                    let t = next.trimmingCharacters(in: .whitespaces)
                    if t.hasPrefix(fence.mark), t.allSatisfy({ $0 == fence.mark.first }) { break }
                    body.append(String(next.dropFirst(min(indent, next.prefix { $0 == " " }.count))))
                }
                out.append(.code(language: fence.language, body.joined(separator: "\n")))
                continue
            }
            if trimmed.isEmpty { close(); lines.removeFirst(); continue }
            if let (level, text) = heading(trimmed) { close(); out.append(.heading(level, text)); lines.removeFirst(); continue }
            if trimmed.count >= 3, ["-", "*", "_"].contains(where: { c in trimmed.replacingOccurrences(of: " ", with: "").allSatisfy { String($0) == c } }) {
                close(); out.append(.rule); lines.removeFirst(); continue
            }
            if trimmed.hasPrefix(">"), depth < 6 {
                close()
                var body: [String] = []
                while let next = lines.first?.trimmingCharacters(in: .whitespaces), next.hasPrefix(">") {
                    body.append(String(next.dropFirst(next.hasPrefix("> ") ? 2 : 1)))
                    lines.removeFirst()
                }
                out.append(.quote(blocks(body.joined(separator: "\n"), depth: depth + 1)))
                continue
            }
            if trimmed.contains("|"), let second = lines.dropFirst().first, let alignments = separator(second) {
                let header = cells(trimmed)
                if header.count == alignments.count {
                    close()
                    lines.removeFirst(2)
                    var rows: [[String]] = []
                    while let next = lines.first?.trimmingCharacters(in: .whitespaces), next.contains("|") {
                        let row = cells(next)
                        rows.append((0..<header.count).map { $0 < row.count ? row[$0] : "" })
                        lines.removeFirst()
                    }
                    out.append(.table(header: header, rows: rows, alignments: alignments))
                    continue
                }
            }
            if listItem(line) != nil {
                close()
                var items: [ListItem] = []
                var indents: [Int] = []
                while let next = lines.first {
                    if let (indent, item) = listItem(next) {
                        while let last = indents.last, indent < last { indents.removeLast() }
                        if indents.isEmpty || indent > indents.last! + 1 { indents.append(indent) }
                        var item = item
                        item.depth = indents.count - 1
                        items.append(item)
                        lines.removeFirst()
                    } else if !next.trimmingCharacters(in: .whitespaces).isEmpty, next.hasPrefix(" "), fence(next.trimmingCharacters(in: .whitespaces)) == nil {
                        // The item's text goes on.
                        items[items.count - 1].text += "\n" + next.trimmingCharacters(in: .whitespaces)
                        lines.removeFirst()
                    } else if next.trimmingCharacters(in: .whitespaces).isEmpty, let after = lines.dropFirst().first, listItem(after) != nil {
                        lines.removeFirst()
                    } else if next.trimmingCharacters(in: .whitespaces).isEmpty, let after = lines.dropFirst().first, after.hasPrefix("  "),
                              case let words = after.trimmingCharacters(in: .whitespaces), !words.isEmpty, fence(words) == nil {
                        // A second paragraph of the same item.
                        items[items.count - 1].text += "\n\n" + words
                        lines.removeFirst(2)
                    } else { break }
                }
                out.append(.list(items))
                continue
            }
            paragraph.append(line)
            lines.removeFirst()
        }
        close()
        return out
    }

    private static func fence(_ line: String) -> (mark: String, language: String)? {
        for c in ["`", "~"] where line.hasPrefix(String(repeating: c, count: 3)) {
            let mark = String(line.prefix { String($0) == c })
            let rest = line.dropFirst(mark.count)
            guard !rest.contains("`") else { return nil }
            return (mark, rest.trimmingCharacters(in: .whitespaces).split(separator: " ").first.map(String.init) ?? "")
        }
        return nil
    }

    private static func heading(_ line: String) -> (Int, String)? {
        let level = line.prefix { $0 == "#" }.count
        guard (1...6).contains(level), line.dropFirst(level).first == " " else { return nil }
        return (level, line.dropFirst(level).trimmingCharacters(in: CharacterSet(charactersIn: " #")))
    }

    private static func listItem(_ line: String) -> (Int, ListItem)? {
        let indent = line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
        let rest = line.drop { $0 == " " || $0 == "\t" }
        var number: String?
        var body: Substring
        if let c = rest.first, "-*+•".contains(c), rest.dropFirst().first == " " {
            body = rest.dropFirst(2)
        } else {
            let digits = rest.prefix { $0.isNumber }
            let after = rest.dropFirst(digits.count)
            guard (1...4).contains(digits.count), let mark = after.first, ".)".contains(mark), after.dropFirst().first == " " else { return nil }
            number = digits + "."
            body = after.dropFirst(2)
        }
        var done: Bool?
        for (mark, value) in [("[ ] ", false), ("[x] ", true), ("[X] ", true)] where body.hasPrefix(mark) {
            done = value
            body = body.dropFirst(4)
        }
        return (indent, ListItem(depth: 0, number: number, done: done, text: String(body).trimmingCharacters(in: .whitespaces)))
    }

    private static func cells(_ line: String) -> [String] {
        var text = line.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("|") { text.removeFirst() }
        if text.hasSuffix("|"), !text.hasSuffix("\\|") { text.removeLast() }
        var out = [""]
        var inCode = false
        var previous: Character = " "
        for c in text {
            if c == "`" { inCode.toggle() }
            if c == "|", !inCode, previous != "\\" { out.append("") } else {
                if c == "|", previous == "\\" { out[out.count - 1].removeLast() }
                out[out.count - 1].append(c)
            }
            previous = c
        }
        return out.map { $0.replacingOccurrences(of: #"<br ?/?>"#, with: "\n", options: .regularExpression).trimmingCharacters(in: .whitespaces) }
    }

    private static func separator(_ line: String) -> [Alignment]? {
        guard line.contains("-") else { return nil }
        var out: [Alignment] = []
        for cell in cells(line) {
            guard cell.range(of: #"^:?-+:?$"#, options: .regularExpression) != nil else { return nil }
            out.append(cell.hasPrefix(":") && cell.hasSuffix(":") ? .center : cell.hasSuffix(":") ? .trailing : .leading)
        }
        return out
    }
}

/// Which way a piece of text reads.
public enum TextDirection {
    /// True for Arabic, Hebrew and the like: the first letter decides, as in a browser's `dir="auto"`.
    public static func isRightToLeft(_ text: String) -> Bool { reads(text) ?? false }

    /// The same for several pieces that sit together, such as a list's items or a table's cells: most of them decide.
    public static func isRightToLeft(_ pieces: [String]) -> Bool {
        let ways = pieces.compactMap(reads)
        return ways.lazy.filter { $0 }.count * 2 > ways.count
    }

    /// True for right to left, false for left to right, nil when there's no letter to tell by (a price, a date).
    public static func reads(_ text: String) -> Bool? {
        var inCode = false
        for scalar in text.unicodeScalars.prefix(400) {
            if scalar == "`" { inCode.toggle(); continue }
            guard !inCode else { continue }
            switch scalar.value {
            case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF, 0x10800...0x10FFF, 0x1E800...0x1EFFF:
                // Letters, not Arabic digits or marks.
                if scalar.properties.isAlphabetic { return true }
            default:
                if scalar.properties.isAlphabetic { return false }
            }
        }
        return nil
    }
}

/// Markdown that's still being written. What can't change any more is read once, so a long reply
/// costs no more to show than a short one.
public struct GrowingMarkdown {
    private var done = ""
    private var doneBlocks: [ChatMarkdown.Block] = []

    public init() {}

    /// The same blocks as `ChatMarkdown.blocks`.
    public mutating func blocks(_ text: String) -> [ChatMarkdown.Block] {
        if !text.utf8.starts(with: done.utf8) { self = GrowingMarkdown() }
        var rest = text[text.utf8.index(text.startIndex, offsetBy: done.utf8.count)...]
        if let end = ChatMarkdown.settled(rest) {
            doneBlocks += ChatMarkdown.blocks(String(rest[..<end]))
            done += rest[..<end]
            rest = rest[end...]
        }
        return doneBlocks + ChatMarkdown.blocks(String(rest))
    }
}

extension ChatMarkdown {
    /// Where the last block that stands on its own begins: after an empty line, outside code, and not
    /// something that could still belong to a list above.
    static func settled(_ text: Substring) -> String.Index? {
        var found: String.Index?, mark: String?, wasEmpty = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            // The last line isn't over: "1" can still become "1. First".
            if line.endIndex == text.endIndex { break }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let open = mark {
                if trimmed.hasPrefix(open), trimmed.allSatisfy({ $0 == open.first }) { mark = nil }
                wasEmpty = false
                continue
            }
            if wasEmpty, let first = line.first, !first.isWhitespace, listItem(String(line)) == nil { found = line.startIndex }
            mark = fence(trimmed)?.mark
            wasEmpty = trimmed.isEmpty
        }
        return found
    }
}
