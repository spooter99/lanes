import Foundation

/// Shares the main folder's CLAUDE.md with an account by adding one documented
/// `@` import line to the account's own CLAUDE.md (code.claude.com/docs/en/memory).
/// The two marker lines are HTML comments, which Claude Code strips before
/// the text reaches Claude.
public enum ClaudeMdImport {
    static let beginMarker = "<!-- Lanes: shared instructions from your main Claude folder. Turn this off in Lanes, or delete these three lines. -->"
    static let endMarker = "<!-- /Lanes -->"

    /// The import line for the main folder's CLAUDE.md: `@~/…` inside the home folder,
    /// otherwise the absolute path. Spaces are escaped with backslashes, as the docs ask.
    public static func importLine(for sourceFile: URL, home: URL) -> String {
        let path = sourceFile.standardizedFileURL.path
        let homePath = home.standardizedFileURL.path
        var shown = path.hasPrefix(homePath + "/") ? "~" + path.dropFirst(homePath.count) : path
        shown = shown.replacingOccurrences(of: " ", with: "\\ ")
        return "@" + shown
    }

    public static func contains(_ content: String) -> Bool {
        content.contains(beginMarker)
    }

    /// The content with Lanes' block added (or refreshed), at the top.
    public static func adding(importLine: String, to content: String) -> String {
        let without = removing(from: content)
        let block = beginMarker + "\n" + importLine + "\n" + endMarker + "\n"
        if without.isEmpty { return block }
        return block + "\n" + without
    }

    /// The content with Lanes' block taken out; everything else untouched.
    public static func removing(from content: String) -> String {
        guard let begin = content.range(of: beginMarker),
              let end = content.range(of: endMarker, range: begin.upperBound..<content.endIndex) else { return content }
        var after = end.upperBound
        // Drop the newline after the block, and one blank line Lanes added.
        if after < content.endIndex, content[after] == "\n" { after = content.index(after: after) }
        if after < content.endIndex, content[after] == "\n" { after = content.index(after: after) }
        return String(content[..<begin.lowerBound]) + String(content[after...])
    }
}
