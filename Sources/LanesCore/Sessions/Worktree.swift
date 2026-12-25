import Foundation

/// A session's own copy of a project: a git worktree, which Claude Code makes itself (`--worktree`).
public enum Worktree {
    /// What the copy starts from (`worktree.baseRef`, documented).
    public enum Base: String, Sendable {
        /// The project's main branch, as it is online.
        case fresh
        /// What's checked out here now, with commits that aren't pushed yet.
        case head
    }

    /// A short name for the copy and its branch, from what the session is for.
    public static func name(for purpose: String, id: UUID) -> String {
        let words = Account.folderSlug(for: purpose).split(separator: "-").prefix(4).joined(separator: "-")
        let base = words.isEmpty || words == "account" ? "session" : String(words.prefix(32))
        return base + "-" + id.uuidString.lowercased().prefix(4)
    }

    /// Whether a folder is in a git project, so a copy can be made. Looks for `.git`; never runs git.
    public static func isPossible(in folder: URL) -> Bool {
        FileManager.default.fileExists(atPath: ProjectKey.memoryRoot(for: folder).appendingPathComponent(".git").path)
    }

    /// The branch checked out in a folder, or the start of the commit when it isn't on a branch.
    /// Reads git's own small files; never runs git.
    public static func branch(in folder: URL) -> String? {
        var path = ProjectKey.realPath(folder).path
        while true {
            let git = (path as NSString).appendingPathComponent(".git")
            if FileManager.default.fileExists(atPath: git) { return branch(gitPath: git, in: path) }
            let parent = (path as NSString).deletingLastPathComponent
            if parent == path || parent.isEmpty { return nil }
            path = parent
        }
    }

    private static func branch(gitPath git: String, in folder: String) -> String? {
        var directory = git
        // A worktree or a submodule: `.git` is a file that says where the real one is.
        if let pointer = try? String(contentsOfFile: git, encoding: .utf8) {
            guard let line = pointer.split(whereSeparator: \.isNewline).first(where: { $0.hasPrefix("gitdir:") }) else { return nil }
            let place = line.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces)
            directory = place.hasPrefix("/") ? place : (folder as NSString).appendingPathComponent(place)
        }
        guard let head = (try? String(contentsOfFile: (directory as NSString).appendingPathComponent("HEAD"), encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines), !head.isEmpty else { return nil }
        if head.hasPrefix("ref: refs/heads/") { return String(head.dropFirst("ref: refs/heads/".count)) }
        return head.hasPrefix("ref:") ? nil : String(head.prefix(7))
    }
}
