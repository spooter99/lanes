import Foundation

/// What Lanes writes for an agent about the others' work. It goes in the writing box, where the person
/// can change it: nothing is sent by itself.
public enum TogetherWords {
    /// How another agent did the task, for the message and for the file that goes with it.
    public struct Other: Sendable {
        public var name: String
        public var answer: TogetherAnswer
        /// By their place in the project.
        public var changes: [(path: String, added: Int, removed: Int, change: FileChange?)]

        public init(name: String, answer: TogetherAnswer, changes: [(path: String, added: Int, removed: Int, change: FileChange?)]) { (self.name, self.answer, self.changes) = (name, answer, changes) }
    }

    /// "Here is how the others did it. Take the best of each."
    public static func mix(_ others: [Other], changesFiles: Bool) -> String {
        var out = others.count == 1 ? "\(others[0].name) did the same task. Here is how it went about it." : "The others did the same task. Here is how each went about it."
        for other in others {
            out += "\n\n\(other.name)" + (facts(other).nonEmpty.map { " (\($0))" } ?? "") + ":\n" + quoted(TogetherAnswer.firstLines(other.answer.words, most: 600).nonEmpty ?? "It gave no answer.")
        }
        let whole = others.count == 1 ? "Its whole answer and its changes are in the attached file." : "Their whole answers and changes are in the attached files."
        out += "\n\n" + (changesFiles ? "\(whole) Compare \(others.count == 1 ? "it" : "them") with yours, take the best of each, and put it into your copy. Then say what you took from whom."
                                      : "\(others.count == 1 ? "Its whole answer is in the attached file." : "Their whole answers are in the attached files.") Compare \(others.count == 1 ? "it" : "them") with yours, and give one answer with the best of each. Say what you took from whom.")
        return out
    }

    /// Everything another agent said and changed, as a document.
    public static func report(_ other: Other, task: String) -> String {
        var out = "# \(other.name)\n\nThe task:\n\n\(quoted(task))\n\n## Its answer\n\n\(other.answer.words.nonEmpty ?? "It gave no answer.")\n"
        if let tests = other.answer.tests { out += "\n\(tests.words).\n" }
        guard !other.changes.isEmpty else { return out }
        out += "\n## Its changes\n"
        var room = 400_000
        for file in other.changes {
            out += "\n### \(file.path) (+\(file.added) −\(file.removed)\(file.change?.isNew == true ? ", new" : ""))\n"
            guard let lines = file.change?.lines, !lines.isEmpty else { continue }
            let text = lines.map { line in
                switch line.kind {
                case .added: "+" + line.text
                case .removed: "-" + line.text
                case .same: " " + line.text
                case .gap: "@@"
                }
            }.joined(separator: "\n")
            guard text.count < room else { out += "\n(Too long to put here.)\n"; continue }
            room -= text.count
            let fence = String(repeating: "`", count: max(3, longestFence(text) + 1))
            out += "\n\(fence)diff\n\(text)\n\(fence)\n"
        }
        return out
    }

    private static let unfit = "Your changes don't fit into the project as it is now"

    /// Whether the agent was really asked to sort that out: the words for it wait in the box until the person sends them.
    public static func isAsked(toSortOut seen: ProjectCopy.Seen, _ items: [ChatItem]) -> Bool {
        items.contains { item in
            guard case .user(let text, _) = item.body, (item.date ?? .distantPast) > (seen.at ?? .distantPast) else { return false }
            return text.contains(unfit) || MessageFiles.split(text).files.contains { file in seen.paths.contains { file.hasSuffix("/" + $0) } }
        }
    }

    /// When a result doesn't fit into the project: its agent is asked to put both together, in its own copy.
    public static func sortOut(_ blocked: [ProjectCopy.Blocked]) -> String {
        let there = blocked.filter { $0.why != .missing && $0.why != .place }, gone = blocked.filter { $0.why == .missing }, taken = blocked.filter { $0.why == .place }
        var out = unfit + ", because it was changed there too since you began."
        if !there.isEmpty {
            out += "\n\nAttached \(there.count == 1 ? "is the file" : "are the files") as the project has \(there.count == 1 ? "it" : "them") now:\n" + there.map { "- \($0.path)" }.joined(separator: "\n")
            out += "\n\nPut the two together: change \(there.count == 1 ? "that file" : "those files") in your copy so that \(there.count == 1 ? "it has" : "they have") everything that's in the project's version, and your change as well."
        }
        if !gone.isEmpty { out += "\n\nGone from the project now: " + gone.map(\.path).joined(separator: ", ") + ". Put your change where it belongs now, or make the file again in your copy if it's still needed." }
        if !taken.isEmpty { out += "\n\nSomething else is now where \(taken.count == 1 ? "this goes" : "these go") in the project: " + taken.map(\.path).joined(separator: ", ") + ". Put your change where there's room for it, in your copy." }
        return out + " Only change files in your copy, not in the project itself."
    }

    private static func facts(_ other: Other) -> String {
        let added = other.changes.reduce(0) { $0 + $1.added }, removed = other.changes.reduce(0) { $0 + $1.removed }
        return [other.changes.isEmpty ? nil : (other.changes.count == 1 ? "1 file" : "\(other.changes.count) files") + ", +\(added) −\(removed)", other.answer.tests?.words.lowercased()].compactMap { $0 }.joined(separator: ", ")
    }

    private static func quoted(_ text: String) -> String { text.split(separator: "\n", omittingEmptySubsequences: false).map { $0.isEmpty ? ">" : "> " + $0 }.joined(separator: "\n") }

    private static func longestFence(_ text: String) -> Int {
        var longest = 0, now = 0
        for character in text { now = character == "`" ? now + 1 : 0; longest = max(longest, now) }
        return longest
    }
}
