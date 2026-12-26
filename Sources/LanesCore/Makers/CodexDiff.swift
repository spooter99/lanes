import Foundation

/// The lines one of Codex's file changes touches. A changed file comes as the hunks of a unified diff;
/// a new or a deleted one as its whole text.
enum CodexDiff {
    enum Kind: Equatable { case add, delete, update }
    private static let most = 2_000

    static func change(path: String, kind: Kind, diff: String) -> FileChange {
        let lines = text(diff)
        let read: [FileChange.Line]
        if kind != .update, !(lines.first?.hasPrefix("@@ -") ?? false), !(lines.first?.hasPrefix("--- ") ?? false) {
            let whole = lines.last == "" ? lines.dropLast() : lines[...]
            read = whole.prefix(most).enumerated().map { .init(kind == .add ? .added : .removed, $1, $0 + 1) }
        } else {
            read = hunks(lines)
        }
        return FileChange(path: path, isNew: kind == .add, lines: read)
    }

    private static func hunks(_ lines: [String]) -> [FileChange.Line] {
        var out: [FileChange.Line] = []
        // How much of the hunk is still to come: what follows it ("Moved to: …") isn't part of the file.
        var old = 0, new = 0, oldLeft = 0, newLeft = 0
        for line in lines where out.count < most {
            if oldLeft <= 0, newLeft <= 0 {
                guard line.hasPrefix("@@"), let head = head(line) else { continue }
                (old, oldLeft, new, newLeft) = head
                if !out.isEmpty { out.append(.init(.gap, "")) }
                continue
            }
            let rest = String(line.dropFirst())
            switch line.first {
            case "+": out.append(.init(.added, rest, new)); new += 1; newLeft -= 1
            case "-": out.append(.init(.removed, rest, old)); old += 1; oldLeft -= 1
            case "\\": continue
            default: out.append(.init(.same, rest, new)); old += 1; new += 1; oldLeft -= 1; newLeft -= 1
            }
        }
        return out
    }

    /// "@@ -3,3 +3,4 @@"; a length that's left out is 1.
    private static func head(_ line: String) -> (Int, Int, Int, Int)? {
        guard let match = line.firstMatch(of: #/^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@/#), let old = Int(match.1), let new = Int(match.3) else { return nil }
        return (old, match.2.flatMap { Int($0) } ?? 1, new, match.4.flatMap { Int($0) } ?? 1)
    }

    /// By bytes: Swift takes a Windows line end for one character, which isn't a new line.
    private static func text(_ diff: String) -> [String] {
        diff.utf8.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false).map { line in
            String(decoding: line.last == UInt8(ascii: "\r") ? line.dropLast() : line, as: UTF8.self)
        }
    }
}
