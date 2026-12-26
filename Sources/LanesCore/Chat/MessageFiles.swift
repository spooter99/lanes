import Foundation

/// A message as it can be typed into Claude Code's prompt.
public enum PromptText {
    /// Without the control characters that would act in a terminal, and without the invisible ones
    /// (text direction marks, zero-width spaces) that Claude Code takes out itself: it can then hold the
    /// message back to be looked at. The joiners that Persian, Hindi and emoji are written with stay.
    public static func typed(_ text: String) -> String {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        return String(String.UnicodeScalarView(lines.unicodeScalars.filter { scalar in
            switch scalar {
            case "\n", "\t", "\u{200C}", "\u{200D}": true
            default: !CharacterSet.controlCharacters.contains(scalar)
            }
        }))
    }

    /// Words that aren't the person's, to go inside a message. For each “@name” in what it's sent, Claude Code brings
    /// in that file without asking anyone: with a backslash before it, it stays a word. `unquoted` takes them out again.
    public static func quoted(_ text: String) -> String {
        typed(text).replacingOccurrences(of: #"[\x{2028}\x{2029}]"#, with: "\n", options: .regularExpression).replacingOccurrences(of: #"(^|\s)(\\*@)"#, with: "$1\\\\$2", options: .regularExpression)
    }

    public static func unquoted(_ text: String) -> String {
        text.replacingOccurrences(of: #"(^|\s)\\(\\*@)"#, with: "$1$2", options: .regularExpression)
    }
}

/// Files that go with a message. Claude Code takes them by name: `@path`, in quotes when the path
/// has a space. They sit on a line of their own above the words, so they can be told apart again.
public enum MessageFiles {
    /// Without quotes, Claude Code reads a name up to its last plain letter or digit, so one that
    /// ends in an Arabic word or a bracket is quoted too.
    public static func mention(_ path: String) -> String {
        let end = path.last { $0 != "/" }
        let plain = !path.contains(where: \.isWhitespace) && end.map { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") } != false
        return plain ? "@" + path : "@\"\(path)\""
    }

    /// A path that can be written in a message. A name with a quote mark, a line break or an invisible
    /// character (WhatsApp's files have them) can't be: a link to the file in `links`, with a plain name, stands in for it.
    public static func writable(_ path: String, links: URL) -> String {
        let plain = PromptText.typed(path).filter { $0 != "\"" && !$0.isNewline }
        guard plain != path else { return path }
        let folder = links.appendingPathComponent(String(UUID().uuidString.prefix(8)), isDirectory: true)
        let name = (plain as NSString).lastPathComponent
        let link = folder.appendingPathComponent(name.isEmpty ? "file" : name)
        do {
            try AppPaths.ensurePrivateDirectory(folder)
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: URL(fileURLWithPath: path))
            return link.path
        } catch { return path }
    }

    /// The message as Claude Code gets it.
    public static func join(_ text: String, files: [String]) -> String {
        guard !files.isEmpty else { return text }
        let names = files.map(mention).joined(separator: " ")
        return text.isEmpty ? names : names + "\n" + text
    }

    /// The files on a message's first line, and the words under it. Only a first line made of
    /// nothing but whole paths counts, so an "@name" in the text stays in the text.
    public static func split(_ message: String) -> (files: [String], text: String) {
        let end = message.firstIndex(of: "\n") ?? message.endIndex
        var files: [String] = []
        var rest = message[..<end]
        while !rest.isEmpty {
            guard rest.hasPrefix("@") else { return ([], message) }
            rest.removeFirst()
            let path: Substring
            if rest.hasPrefix("\"") {
                rest.removeFirst()
                guard let close = rest.firstIndex(of: "\"") else { return ([], message) }
                path = rest[..<close]
                rest = rest[rest.index(after: close)...]
            } else {
                path = rest.prefix { $0 != " " }
                rest = rest.dropFirst(path.count)
            }
            guard path.hasPrefix("/"), rest.isEmpty || rest.hasPrefix(" ") else { return ([], message) }
            files.append(String(path))
            rest = rest.drop { $0 == " " }
        }
        guard !files.isEmpty else { return ([], message) }
        return (files, end == message.endIndex ? "" : String(message[message.index(after: end)...]))
    }
}
