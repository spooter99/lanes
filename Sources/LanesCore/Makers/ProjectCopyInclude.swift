import Foundation

/// `.worktreeinclude`: files git ignores that a copy needs all the same (`.env`), in the way Claude Code
/// documents it (code.claude.com/docs/en/worktrees#copy-gitignored-files-into-worktrees). It's written like a
/// `.gitignore`, and only files that match it and are ignored come along.
enum WorktreeInclude {
    static let name = ".worktreeinclude"

    static func bring(from project: GitPlace, to root: String) async throws -> (brought: [CopyRecord.Brought], missing: [String]) {
        let list = project.top + "/" + name
        guard case .file = Disk.look(list), let text = try? String(contentsOfFile: list, encoding: .utf8) else { return ([], []) }
        let patterns = text.split(whereSeparator: \.isNewline).map(String.init).filter { !$0.hasPrefix("#") && !$0.hasPrefix("!") && !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard !patterns.isEmpty else { return ([], []) }
        let git = project.git.at(project.top)
        // Folders that are ignored as a whole come as one name, so nobody walks through node_modules for nothing.
        let ignored = try ProjectGit.names(try await git.tell(["ls-files", "-z", "--others", "--ignored", "--exclude-standard", "--directory"]))
        let matcher = try await Matcher(list, git)
        var files = ignored.filter { !$0.hasSuffix("/") }
        let folders = ignored.filter { $0.hasSuffix("/") }.map { String($0.dropLast()) }
        let whole = try await matcher.matching(folders.map { $0 + "/lanes" })
        for folder in folders where whole.contains(folder + "/lanes") || patterns.contains(where: { reaches($0, into: folder) }) { walk(folder, in: project.top, into: &files) }

        var brought: [CopyRecord.Brought] = [], missing: [String] = []
        let wanted = try await matcher.matching(files).sorted(), isLink = { (file: String) in if case .link = Disk.look(project.top + "/" + file) { true } else { false } }
        // Links last: what they lead to may come along too.
        for file in wanted.filter({ !isLink($0) }) + wanted.filter(isLink) {
            let target = root + "/" + file
            // What the copy has of its own stays.
            guard Disk.look(target) == .nothing, Disk.obstacle(to: file, in: root) == nil else { continue }
            do {
                try Disk.makeWay(to: target)
                try Disk.copy(project.top + "/" + file, to: target)
                if isLink(file) { try settle(target, as: project.top + "/" + file, in: root) }
                if case .file(let print) = Disk.look(target) { brought.append(.init(path: file, size: print.size, changed: print.changed)) }
                if case .link(let print) = Disk.look(target) { brought.append(.init(path: file, size: print.size, changed: print.changed)) }
            } catch { missing.append(file) }
        }
        return (brought, missing)
    }

    /// A link that leads out of the copy: through one to a file the agent would write in the person's own, so the copy
    /// gets a file with the same in it. One that leads nowhere from there wasn't brought along.
    private static func settle(_ link: String, as original: String, in root: String) throws {
        let leadsTo = GitPlace.real(original)
        guard leadsTo != original, !GitPlace.real(link).isInside(root) || GitPlace.real(link) == link else { return }
        if case .file = Disk.look(leadsTo) {
            try Disk.check(unlink(link))
            try Disk.copy(leadsTo, to: link)
        } else if access(link, F_OK) != 0 {
            unlink(link)
            throw Disk.error(ENOENT)
        }
    }

    /// Whether a pattern names something inside a folder that is ignored as a whole. As in Claude Code, `**/x/…`
    /// gets into one only when `x` is on the way to it, and a plain name never does.
    static func reaches(_ pattern: String, into folder: String) -> Bool {
        let folder = folder.pathParts
        var parts = pattern.trimmingCharacters(in: .whitespaces).split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        if parts.first == "" { parts.removeFirst() } else if parts.count < 2 || (parts.count == 2 && parts[1].isEmpty) { return false }
        if parts.first == "**" { return parts.count > 2 && folder.contains(parts[1]) }
        for (part, name) in zip(parts, folder) {
            if part == "**" { return true }
            if fnmatch(part, name, FNM_PERIOD) != 0 { return false }
        }
        return parts.count > folder.count
    }

    /// The files in a folder, without the copies of the project and without other checkouts: two folders can't be one worktree.
    private static func walk(_ folder: String, in top: String, into files: inout [String]) {
        if folder == ".claude/worktrees" { return }
        if case .file = Disk.look(top + "/" + folder + "/.git") { return }
        for name in Disk.contents(top + "/" + folder) {
            let path = folder + "/" + name
            switch Disk.look(top + "/" + path) {
            case .folder: walk(path, in: top, into: &files)
            case .file, .link: files.append(path)
            default: continue
            }
        }
    }

    /// git's own reading of a list of patterns, in an empty project whose only list it is.
    private struct Matcher {
        let git: ProjectGit

        init(_ list: String, _ git: ProjectGit) async throws {
            let scratch = try Scratch()
            var own = git.at(scratch.path)
            own.scratch = scratch
            own.settings.append(("core.excludesFile", list))
            try await own.tell(["init", "--quiet", "--template="])
            self.git = own
        }

        func matching(_ paths: [String]) async throws -> Set<String> {
            guard !paths.isEmpty else { return [] }
            let answer = try await git.ask(["check-ignore", "-z", "--stdin", "--no-index"], input: ProjectGit.list(paths))
            guard answer.code < 2 else { throw ProjectCopy.Problem.cannot(ProjectGit.words(answer.said)) }
            return Set(try ProjectGit.names(answer.out))
        }
    }
}
