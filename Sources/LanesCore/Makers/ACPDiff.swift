import Foundation

/// The lines an edit touched, from the text before and after it: the changed ones, a few around them,
/// and a gap where some are left out.
enum ACPDiff {
    /// Where a piece of a file sits in it, when the agent sent a piece and not the whole.
    struct Place: Equatable {
        var old = 1, new = 1
        /// The lines before and after it, and what else is on its own first and last line.
        var before = "", after = "", prefix = "", suffix = ""
    }

    private static let around = 3, most = 2_000
    /// More work than this isn't worth a finer answer: the piece shows as taken out and put in.
    private static let hardest = 4_000_000

    static func change(path: String, old: String?, new: String, place: Place? = nil, numbered: Bool = true) -> FileChange {
        let isNew = (old ?? "").isEmpty && (place == nil || place == Place(old: place!.old, new: place!.new))
        let place = place ?? Place()
        let above = lines(place.before), below = lines(place.after)
        let gone = isNew ? [] : lines(place.prefix + (old ?? "") + place.suffix), come = lines(place.prefix + new + place.suffix)
        let middle = compare(gone, come, old: place.old, new: place.new)
        var all = above.suffix(around).enumerated().map { index, text in FileChange.Line(.same, text, place.new - min(around, above.count) + index) }
        all += middle
        all += below.prefix(around).enumerated().map { index, text in FileChange.Line(.same, text, place.new + come.count + index) }
        var shown = Array(folded(all).prefix(most))
        if !numbered { for index in shown.indices { shown[index].number = nil } }
        return FileChange(path: path, isNew: isNew, lines: shown)
    }

    /// A last line's own line break doesn't make another line.
    static func lines(_ text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        var all = text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if all.last == "" { all.removeLast() }
        return all
    }

    /// Every line of both, in order, each with its number.
    private static func compare(_ a: [String], _ b: [String], old: Int, new: Int) -> [FileChange.Line] {
        var start = 0
        while start < a.count, start < b.count, a[start] == b[start] { start += 1 }
        var end = 0
        while end < a.count - start, end < b.count - start, a[a.count - 1 - end] == b[b.count - 1 - end] { end += 1 }
        let gone = Array(a[start..<(a.count - end)]), come = Array(b[start..<(b.count - end)])
        var out = (0..<start).map { FileChange.Line(.same, b[$0], new + $0) }
        var removed = Set(gone.indices), inserted = Set(come.indices)
        if !gone.isEmpty, !come.isEmpty, gone.count * come.count <= hardest {
            removed = []
            inserted = []
            for change in come.difference(from: gone) {
                switch change {
                case .remove(let offset, _, _): removed.insert(offset)
                case .insert(let offset, _, _): inserted.insert(offset)
                }
            }
        }
        var i = 0, j = 0
        while i < gone.count || j < come.count {
            if i < gone.count, removed.contains(i) { out.append(.init(.removed, gone[i], old + start + i)); i += 1; continue }
            if j < come.count, inserted.contains(j) { out.append(.init(.added, come[j], new + start + j)); j += 1; continue }
            guard j < come.count else { break }
            out.append(.init(.same, come[j], new + start + j))
            i += 1
            j += 1
        }
        out += (0..<end).map { FileChange.Line(.same, b[b.count - end + $0], new + b.count - end + $0) }
        return out
    }

    /// Only the lines near a change.
    private static func folded(_ all: [FileChange.Line]) -> [FileChange.Line] {
        var near = [Bool](repeating: false, count: all.count)
        for (index, line) in all.enumerated() where line.kind != .same {
            for other in max(0, index - around)...min(all.count - 1, index + around) { near[other] = true }
        }
        var out: [FileChange.Line] = []
        for (index, line) in all.enumerated() {
            if near[index] { out.append(line) } else if index > 0, near[index - 1], near[index...].contains(true) { out.append(.init(.gap, "")) }
        }
        return out
    }
}
