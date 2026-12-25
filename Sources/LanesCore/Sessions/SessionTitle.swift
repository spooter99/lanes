import Foundation

/// Claude Code names each conversation from what it's about, and shows that name as the
/// terminal's title, after a status glyph ("✳ Fix the login bug", or a spinner frame while
/// it works). Turning `CLAUDE_CODE_DISABLE_TERMINAL_TITLE` on stops it.
public enum SessionTitle {
    /// The conversation's name in a terminal title, or nil when the title says nothing about
    /// the conversation (empty, or just "Claude Code").
    public static func fromTerminalTitle(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // Drop the status glyph or spinner frame in front.
        guard let first = trimmed.firstIndex(where: { $0.isLetter || $0.isNumber }) else { return nil }
        let text = trimmed[first...].trimmingCharacters(in: .whitespaces)
        let lower = text.lowercased()
        guard !text.isEmpty, lower != "claude code", lower != "claude" else { return nil }
        return String(text.prefix(120))
    }

    /// What a branch of a conversation is called: "Fix the login bug (branch)", then "(branch 2)".
    public static func branch(of title: String, taken: Set<String>) -> String {
        let plain = title.replacingOccurrences(of: #" \(branch( \d+)?\)$"#, with: "", options: .regularExpression).prefix(60).trimmingCharacters(in: .whitespaces)
        var name = "\(plain) (branch)", number = 2
        while taken.contains(name) { name = "\(plain) (branch \(number))"; number += 1 }
        return name
    }
}
