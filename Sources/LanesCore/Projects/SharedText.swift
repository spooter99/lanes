import Foundation

/// Text the person edits in Lanes while a project's agents can write the same file: instructions, notes.
/// Nobody's words are lost: changes in different places are joined, and when both changed the same
/// lines, the person's stay in the file and the other version is kept beside it.
public enum SharedText {
    public enum Saved: Equatable, Sendable {
        /// The file has exactly what was written.
        case written
        /// The file had changed meanwhile, and now has both changes.
        case joined(String)
        /// Both changed the same lines. The file has the person's words, and `other` is where the rest is.
        case both(other: URL)
    }

    public static func read(_ file: URL) -> String { (try? String(contentsOf: file, encoding: .utf8)) ?? "" }

    /// - Parameters:
    ///   - base: what the file said when the person began to change it.
    ///   - keep: the folder where a version that can't be joined is kept.
    public static func save(_ mine: String, over base: String, to file: URL, keep: URL, now: Date = Date()) throws -> Saved {
        let there = FileManager.default.fileExists(atPath: file.path) ? read(file) : base
        guard there != base, there != mine else {
            if there != mine || !FileManager.default.fileExists(atPath: file.path) { try write(mine, to: file) }
            return .written
        }
        if let both = join(base: base, mine: mine, theirs: there) {
            try write(both, to: file)
            return both == mine ? .written : .joined(both)
        }
        try AppPaths.ensurePrivateDirectory(keep)
        let stamp = ISO8601DateFormatter().string(from: now).replacingOccurrences(of: ":", with: ".")
        let other = keep.appendingPathComponent("\(file.deletingPathExtension().lastPathComponent), the other version \(stamp).md")
        try write(there, to: other)
        try write(mine, to: file)
        return .both(other: other)
    }

    private static func write(_ text: String, to file: URL) throws {
        try AppPaths.ensurePrivateDirectory(file.deletingLastPathComponent())
        try PrivateFile.write(Data(text.utf8), to: file)
    }

    // MARK: Joining

    /// Lines taken out of the text both began with, and what stands there now.
    private struct Hunk: Equatable { var range: Range<Int>, lines: [Substring] }

    /// Both changes in one text; nil when they changed the same lines in different ways.
    public static func join(base: String, mine: String, theirs: String) -> String? {
        let old = lines(base), a = hunks(old, lines(mine)), b = hunks(old, lines(theirs))
        var all: [Hunk] = [], i = 0, j = 0
        while i < a.count || j < b.count {
            guard i < a.count else { all.append(b[j]); j += 1; continue }
            guard j < b.count else { all.append(a[i]); i += 1; continue }
            let x = a[i], y = b[j]
            if x == y { all.append(x); i += 1; j += 1; continue }
            // Both added at the same place: theirs came first.
            if x.range.isEmpty, y.range.isEmpty, x.range == y.range {
                all.append(Hunk(range: x.range, lines: y.lines + x.lines))
                i += 1; j += 1
                continue
            }
            guard x.range.upperBound <= y.range.lowerBound || y.range.upperBound <= x.range.lowerBound else { return nil }
            // Something added right before a line the other changed comes before it.
            let mineFirst = x.range.lowerBound == y.range.lowerBound ? x.range.isEmpty : x.range.lowerBound < y.range.lowerBound
            if mineFirst { all.append(x); i += 1 } else { all.append(y); j += 1 }
        }
        var out: [Substring] = [], at = 0
        for hunk in all {
            guard hunk.range.lowerBound >= at else { return nil }
            out += old[at..<hunk.range.lowerBound] + hunk.lines
            at = hunk.range.upperBound
        }
        out += old[at...]
        return out.joined(separator: "\n")
    }

    private static func lines(_ text: String) -> [Substring] { text.isEmpty ? [] : text.split(separator: "\n", omittingEmptySubsequences: false) }

    private static func hunks(_ old: [Substring], _ new: [Substring]) -> [Hunk] {
        var removed = Set<Int>(), added = Set<Int>()
        for change in new.difference(from: old) {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): added.insert(offset)
            }
        }
        var out: [Hunk] = [], o = 0, n = 0
        while o < old.count || n < new.count {
            guard removed.contains(o) || added.contains(n) else { o += 1; n += 1; continue }
            let start = o
            var lines: [Substring] = []
            while removed.contains(o) || added.contains(n) {
                if removed.contains(o) { o += 1 } else { lines.append(new[n]); n += 1 }
            }
            out.append(Hunk(range: start..<o, lines: lines))
        }
        return out
    }
}
