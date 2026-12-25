import Foundation

/// Something the person said about one line of what Claude changed. Comments collect, and go to
/// Claude together as one message.
public struct LineComment: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var path: String
    /// Its place among the file's changed lines when it was written: only a hint, since Claude may change the file again.
    public var index: Int
    public var number: Int?
    /// The line was taken out, so its number is from before the change.
    public var removed: Bool
    /// What the line said.
    public var line: String
    public var words: String

    public init(on change: FileChange, at index: Int, words: String) {
        let line = change.lines[index]
        path = change.path
        self.index = index
        number = line.number
        removed = line.kind == .removed
        self.line = line.text
        self.words = words
    }

    /// Where the line is now; nil once the change no longer has it.
    public func place(in change: FileChange) -> Int? {
        func isIt(_ line: FileChange.Line) -> Bool { line.kind != .gap && line.text == self.line && line.number == number && (line.kind == .removed) == removed }
        if change.lines.indices.contains(index), isIt(change.lines[index]) { return index }
        return change.lines.lastIndex(where: isIt)
    }

    /// The message with all of them, in the files' order: where each is, what the line says, and the comment.
    public static func message(_ comments: [LineComment], in folder: String?) -> String {
        guard comments.count != 1 else { return "A comment on " + comments[0].text(in: folder) }
        let numbered = ordered(comments).enumerated().map { index, comment in
            let mark = "\(index + 1). ", margin = String(repeating: " ", count: mark.count)
            return mark + comment.text(in: folder).replacingOccurrences(of: "\n", with: "\n" + margin)
        }
        return "\(comments.count) comments on the changes:\n\n" + numbered.joined(separator: "\n\n")
    }

    /// Whether a message is, or ends with, comments written out by `message`.
    public static func isMessage(_ text: String) -> Bool {
        text.range(of: #"(?m)^(\d+ comments on the changes:$|A comment on \S.*:$)"#, options: .regularExpression) != nil
    }

    /// File by file, in the order they were first commented on, and down each file.
    static func ordered(_ comments: [LineComment]) -> [LineComment] {
        var files: [String] = []
        for comment in comments where !files.contains(comment.path) { files.append(comment.path) }
        return files.flatMap { file in comments.filter { $0.path == file }.sorted { $0.index < $1.index } }
    }

    private static let longest = 300

    private func text(in folder: String?) -> String {
        var place = path
        if let folder = folder.map({ $0.hasSuffix("/") ? $0 : $0 + "/" }), path.hasPrefix(folder) { place = String(path.dropFirst(folder.count)) }
        if let number { place += removed ? ", line \(number) before the change (removed)" : ", line \(number)" }
        let said = line.trimmingCharacters(in: .whitespaces)
        let quote = said.isEmpty ? [] : ["> " + (said.count > Self.longest ? said.prefix(Self.longest) + "…" : said)]
        return ([place + ":"] + quote + [words.trimmingCharacters(in: .whitespacesAndNewlines)]).joined(separator: "\n")
    }
}
