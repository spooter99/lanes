import Foundation

/// Where one of a project's chats works, and what became of what it changed there.
public enum ChatWork: Equatable, Sendable {
    /// Its copy as it's told to others: where it is, and its branch.
    public struct Copy: Equatable, Sendable {
        public var root: String, branch: String
        public init(root: String, branch: String) { (self.root, self.branch) = (root, branch) }
    }

    /// In the project's folder itself: no copy can be made of it.
    case folder(ProjectCopy.WhyNot)
    /// It gets its copy when it begins, which may be now.
    case toCopy
    /// Its copy has nothing for the project (yet).
    case copy(Copy)
    /// Its copy has changes that aren't in the project. `isMore`: what it changed before those is.
    case waits(Copy, TogetherRun.Seat.Sum, isMore: Bool)
    /// What it changed is in the project. The copy is still there, or was removed since.
    case isIn(Copy?)
    /// The copy was removed, and what was in it, if anything, isn't in the project.
    case removed(hadWork: Bool)

    /// Changes that wait for the person to bring them in.
    public var isWaiting: Bool { if case .waits = self { true } else { false } }

    /// For the project's agent, which can't bring anything in itself.
    public var forAgent: String {
        func place(_ copy: Copy) -> String { copy.root + (copy.branch.isEmpty ? "" : " (branch \(copy.branch); what isn't committed is only in that folder)") }
        switch self {
        case .folder(let why): return "Works in the project's folder itself, not in a copy: \(why.words)."
        case .toCopy: return "Gets its own copy of the project when it begins."
        case .copy(let copy): return "Works in its own copy of the project: \(place(copy))."
        case .waits(let copy, let sum, let isMore):
            return (isMore ? "Part of its work is in the project. What it did since isn't" : "Its work isn't in the project yet") + ": \(sum.words) in its own copy, \(place(copy)). "
                + "Bringing it in is the person's to do, with “Bring it into the project” in Lanes. A chat that needs it before that starts from it: start_chat with from_chat."
        case .isIn(let copy): return "Its work is in the project." + (copy == nil ? " Its copy was removed, so this chat can only be read now." : "")
        case .removed(let hadWork): return "Its copy was removed, so this chat can only be read now." + (hadWork ? " What was in the copy isn't in the project." : "")
        }
    }
}

/// What the person hears before a copy goes, or stays behind.
public enum CopyWords {
    public struct Answer: Equatable, Sendable {
        public var words: String
        /// Something in it isn't in the project: keeping the copy is what's offered first.
        public var hasWork: Bool
    }

    /// "“a”, “b” and 3 more".
    public static func list(_ names: [String]) -> String { ProjectCopy.list(names) }

    /// Before a conversation is taken off the list. `losses` nil: Lanes couldn't look into the copy.
    /// - Parameter work: files it changed that aren't in the project, committed or not.
    public static func removing(from project: String, place: String, branch: String, work: Int, losses: [ProjectCopy.Loss]?) -> Answer {
        let stays = "If the copy stays, it's in \(place), and in Settings > Conversations."
        guard let losses else { return Answer(words: "It worked in its own copy of \(project). Lanes can't tell what's in that now. \(stays)", hasWork: true) }
        if losses.isEmpty, work == 0 { return Answer(words: "Its own copy of \(project) has nothing in it that would be lost.", hasWork: false) }
        var words = "Its own copy of \(project) has work that isn't in the project"
        if losses.isEmpty { words += ", in \(work == 1 ? "one file" : "\(work) files"). It's committed, so it stays on the branch \(branch) even without the copy." } else { words += ". This would be lost: \(losses.map(\.words).joined(separator: "; ")). \(ProjectCopy.after(losses))" }
        return Answer(words: "\(words) \(stays)", hasWork: true)
    }

    /// "What removing it would lose", for a list of copies.
    /// - Parameter work: files that were changed there and aren't in the project; nil when that's not known.
    public static func losing(_ losses: [ProjectCopy.Loss]?, work: Int? = nil, branch: String = "") -> String {
        guard let losses else { return "Lanes can't tell what's in it" }
        guard losses.isEmpty else { return "Not in the project: " + losses.map(\.words).joined(separator: "; ") }
        guard let work, work > 0 else { return "Nothing would be lost" }
        return "\(work == 1 ? "1 changed file isn't" : "\(work) changed files aren't") in the project. \(work == 1 ? "It's" : "They're") committed, and \(work == 1 ? "stays" : "stay") on the branch \(branch)"
    }
}

extension ProjectCopy {
    /// The room a copy takes on the disk. It can be less: files it shares with the project count in full here.
    public static func size(at root: String) async -> Int64 {
        let files = FileManager.default.enumerator(at: URL(fileURLWithPath: root, isDirectory: true), includingPropertiesForKeys: [.totalFileAllocatedSizeKey])
        var size: Int64 = 0
        while let file = files?.nextObject() as? URL, !Task.isCancelled { size += Int64((try? file.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0) }
        return size
    }
}
