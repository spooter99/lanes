import Foundation

/// An agent's own copy of a project: a git worktree on a new branch, in the place where Claude Code puts its
/// own (`.claude/worktrees/<name>`, branch `worktree-<name>`). Several agents can then do one task at once,
/// out of each other's way and out of the person's.
///
/// Everything here may take a while and runs off the main thread. What goes wrong is a `Problem`, in plain words.
public struct ProjectCopy: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let name: String
    /// The top of the copy, and in it the folder that was asked for: where the agent works.
    public let root: String
    public let folder: String
    /// The top of the project it was made from, where its result goes.
    public let project: String
    public let branch: String
    /// The commit it began from.
    public let start: String
    public let made: Date
    /// What the person may want to know about it.
    public var notes: [Note]
    /// What Lanes made its first commit of. nil: it began from one of the project's own.
    public var madeOf: Beginning?

    public enum Beginning: Codable, Equatable, Sendable {
        /// The project as it was, with changes that weren't committed.
        case changes
        /// Another copy, by name, with everything that was in it.
        case copy(String)
    }

    public enum Note: Codable, Equatable, Sendable {
        /// This many files they've changed and not committed: a copy begins from a commit.
        case uncommitted(Int)
        /// Folders that are projects of their own (submodules). They're empty in the copy.
        case submodules([String])
        /// It was to begin from the main branch online, and began from what's checked out here.
        case fromHere
        /// It begins from the main branch as it was when this Mac last heard of it.
        case notFetched
        /// Files that go through a filter of the project's own ("git-crypt"). The copy has them as git keeps them.
        case unfiltered([String])
        /// Files `.worktreeinclude` names that didn't come along, and new ones that are too large to.
        case missing([String])
        /// Changes of theirs that Lanes doesn't put in a commit (`Snapshot.apart`).
        case apart([String])

        public var words: String {
            switch self {
            case .uncommitted(1): "One file you've changed and not committed isn't in the copy as you have it."
            case .uncommitted(let n): "\(n) files you've changed and not committed aren't in the copy as you have them."
            case .submodules(let paths): "\(ProjectCopy.list(paths)) \(paths.count == 1 ? "is a project of its own (a submodule) and is" : "are projects of their own (submodules) and are") empty in the copy."
            case .fromHere: "The project's main branch isn't known online, so the copy begins from what's checked out here."
            case .notFetched: "The project's main branch couldn't be updated just now, so the copy begins from the last one this Mac knows."
            case .unfiltered(let names): "Files that go through \(ProjectCopy.list(names)) are in the copy as git keeps them."
            case .missing(let paths): "\(ProjectCopy.list(paths)) couldn't be brought along."
            case .apart(let paths): "\(ProjectCopy.list(paths)) \(paths.count == 1 ? "isn't in the copy as you have it" : "aren't in the copy as you have them"): new files that may hold keys, and changes that go through a filter of the project's own, aren't put in a commit."
            }
        }
    }

    public enum Problem: Error, Equatable, LocalizedError, Sendable {
        case cannot(String)
        /// Keeping (or undoing) would write over something, so nothing was changed.
        case inTheWay([Blocked])
        /// Removing would lose this, so nothing was removed.
        case wouldLose([Loss])
        /// Programs that still work in the copy, by name.
        case inUse([String])

        public var errorDescription: String? {
            switch self {
            case .cannot(let words): words
            case .inTheWay(let files): (files.count == 1 ? "A file is" : "\(files.count) files are") + " in the way, so nothing was changed. " + files.prefix(3).map(\.words).joined(separator: " ") + (files.count > 3 ? " And \(files.count - 3) more." : "")
            case .wouldLose(let losses): "Nothing was removed, because this would be lost: " + losses.map(\.words).joined(separator: "; ") + "."
            case .inUse(let names): "\(ProjectCopy.list(names)) still \(names.count == 1 ? "works" : "work") in this copy. Close it first."
            }
        }
    }

    public struct Blocked: Equatable, Sendable {
        public enum Why: Equatable, Sendable {
            /// The person changed the same lines, or it can't be joined (a picture).
            case changedToo
            /// The agent made it, and there's another one there.
            case exists
            /// The agent changed it, and it's gone from the project.
            case missing
            /// A folder where the file goes, or a file or link where its folder goes.
            case place
            /// Undo: it was changed after it was brought in.
            case changedSince
        }
        public let path: String
        public let why: Why

        public var words: String {
            switch why {
            case .changedToo: "“\(path)” was changed in your project too."
            case .exists: "Your project already has another “\(path)”."
            case .missing: "“\(path)” isn't in your project any more."
            case .place: "Something else is where “\(path)” goes."
            case .changedSince: "“\(path)” was changed since."
            }
        }
    }

    public enum Loss: Equatable, Sendable {
        /// Files with work that isn't committed, or was only made ready to commit.
        case files([String])
        /// Commits that are on no branch.
        case commits(Int)
        /// "A rebase" that isn't finished.
        case underWay(String)
        /// Work in projects inside the copy, that git here knows nothing about.
        case projects([String])
        /// Files that came along because git ignores them, and were changed in the copy.
        case ignored([String])
        /// Files that were made in the copy and that git ignores, like a report in a folder for output. Not what tools make again by themselves.
        case made([String])

        public var words: String {
            switch self {
            case .files(let paths): paths.count == 1 ? "the changes in \(ProjectCopy.list(paths))" : "the changes in \(paths.count) files (\(ProjectCopy.list(paths)))"
            case .commits(let n): n == 1 ? "a commit that's on no branch" : "\(n) commits that are on no branch"
            case .underWay(let what): "\(what.prefix(1).lowercased() + what.dropFirst()) that isn't finished"
            case .projects(let paths): "the work in \(ProjectCopy.list(paths)), \(paths.count == 1 ? "a project" : "projects") inside the copy"
            case .ignored(let paths): "the changes in \(ProjectCopy.list(paths)), which git ignores"
            case .made(let paths): "\(ProjectCopy.list(paths)), which git ignores and only this copy has"
            }
        }

        /// It's in the commit that's left when a copy is removed.
        var isSaved: Bool { switch self { case .files, .commits, .underWay: true; case .projects, .ignored, .made: false } }
    }

    /// What's still left of this once the copy is gone.
    public static func after(_ losses: [Loss]) -> String {
        let saved = losses.filter(\.isSaved)
        if saved.count == losses.count { return "Git keeps it for about two weeks." }
        return saved.isEmpty ? "Nothing brings that back." : "Git keeps the changes in files for about two weeks. Nothing brings back the rest."
    }

    /// "“a”, “b” and 3 more".
    static func list(_ names: [String]) -> String {
        let shown = names.prefix(names.count == 4 ? 4 : 3).map { "“\($0)”" }
        if names.count > shown.count { return shown.joined(separator: ", ") + " and \(names.count - shown.count) more" }
        return shown.count < 2 ? shown.first ?? "" : shown.dropLast().joined(separator: ", ") + " and " + shown.last!
    }
}

// MARK: - Making one

extension ProjectCopy {
    /// Why no copy can be made of a folder, however often it's tried.
    public enum WhyNot: String, Codable, Equatable, Sendable {
        case notGit, noCommits, noGit, home

        /// After the folder's name, or its agent's, and a colon.
        public var words: String {
            switch self {
            case .notGit: "it doesn't use git"
            case .noCommits: "it has no commits yet, and a copy begins from one"
            case .noGit: "git isn't installed on this Mac"
            case .home: "it's your whole home folder, and Lanes doesn't make copies of that"
            }
        }
    }

    /// nil when a copy can be made, as far as anyone can tell before trying.
    public static func whyNot(_ folder: URL, environment: [String: String] = ProcessInfo.processInfo.environment) async -> WhyNot? {
        guard Worktree.isPossible(in: folder) else { return .notGit }
        guard let git = try? await ProjectGit.find(environment, in: folder.path) else { return .noGit }
        // Anything else git has to say, it says when the copy is made.
        guard let place = try? await GitPlace.at(folder.path, git: git), let answer = try? await place.git.ask(["rev-parse", "--verify", "--quiet", "HEAD^{commit}"]) else { return nil }
        if answer.code != 0 { return .noCommits }
        return (try? await place.main().top) == GitPlace.real(environment["HOME"] ?? NSHomeDirectory()) ? .home : nil
    }

    /// Makes a copy of the project `folder` is in. The name gets a number when it's taken.
    /// - Parameter asItIs: with what's changed there and not committed yet. Files git doesn't know that are very large stay behind.
    /// - Parameter other: another copy to begin from, with everything that's in it now, committed or not. That one stays as it is.
    /// - Parameter environment: the person's shell environment: git may need programs of theirs.
    public static func make(of folder: URL, name: String, base: Worktree.Base = .head, asItIs: Bool = false, from other: ProjectCopy? = nil, environment: [String: String] = ProcessInfo.processInfo.environment) async throws -> ProjectCopy {
        let asked = try await GitPlace.at(folder.path, environment)
        let here = try await asked.quiet(filters: false)
        guard let head = try await here.git.commit("HEAD") else {
            throw Problem.cannot("This project has no commits yet, and a copy begins from one. Commit something first, then try again.")
        }
        var notes: [Note] = [], start = head, madeOf: Beginning?
        if let other {
            let there = try await other.place(environment)
            guard there.shared == here.shared else { throw Problem.cannot("“\(other.name)” isn't a copy of this project.") }
            if let what = there.underWay { throw Problem.cannot("\(what) isn't finished in “\(other.name)”, so its work isn't whole yet.") }
            let shot = try await Snapshot(of: there, keeping: true, beginning: true)
            start = try await commit(shot, and: other.branch, saying: "The work in “\(other.name)” so far")
            madeOf = .copy(other.name)
            if !shot.apart.isEmpty { notes.append(.apart(shot.apart)) }
        } else if asItIs, here.underWay == nil {
            let shot = try await Snapshot(of: here, keeping: true, beginning: true, most: 50 << 20)
            start = try await commit(shot, saying: "The project as it was, with changes that weren't committed")
            if !shot.apart.isEmpty { notes.append(.apart(shot.apart)) }
            if start != head { madeOf = .changes }
            if !shot.large.isEmpty { notes.append(.missing(shot.large)) }
        } else if base == .fresh {
            let (commit, note) = try await onlineStart(of: here)
            start = commit ?? head
            if let note { notes.append(note) }
        }
        let main = try await here.main()
        // A home folder kept in git: its `.claude` is the person's own Claude folder, where Lanes never writes.
        guard main.top != GitPlace.real(environment["HOME"] ?? NSHomeDirectory()) else { throw Problem.cannot("This project is your whole home folder, so Lanes doesn't make copies of it. Choose a folder in it that's a project of its own.") }
        let place = try home(in: main.top)
        try await hide(in: main)
        let (root, branch) = try await add(slug(name), at: start, in: place, from: here)
        do {
            let copy = try await GitPlace.at(root, git: here.git)
            var made = ProjectCopy(id: UUID(), name: (root as NSString).lastPathComponent, root: root, folder: here.prefix.isEmpty ? root : root + "/" + here.prefix,
                                   project: here.top, branch: branch, start: start, made: Date(), notes: [])
            // Its record first: from here on, Lanes knows this copy as its own.
            try CopyRecord(copy: made).save(in: copy.own)
            let changed = try await here.git.tell(["status", "--porcelain", "-z", "--no-renames", "--untracked-files=normal", "--ignore-submodules=dirty"])
            if !changed.isEmpty, madeOf != .changes, !notes.contains(where: { if case .apart = $0 { true } else { false } }) { notes.append(.uncommitted(changed.split(separator: 0).count)) }
            let inside = try await copy.submodules()
            if !inside.isEmpty { notes.append(.submodules(inside)) }
            var plain: [String] = []
            for name in here.unfiltered where !(try await copy.git.tell(["ls-files", "-z", "--", ":(attr:filter=\(name))"], max: 4096)).isEmpty { plain.append(name) }
            if !plain.isEmpty { notes.append(.unfiltered(plain)) }
            let (brought, missing) = try await WorktreeInclude.bring(from: here, to: root)
            if !missing.isEmpty { notes.append(.missing(missing.sorted())) }
            // A folder git doesn't know (it's new, or only on another branch) isn't in the copy, and the agent works in it.
            try FileManager.default.createDirectory(atPath: made.folder, withIntermediateDirectories: true)
            (made.notes, made.madeOf) = (notes, madeOf)
            try CopyRecord(copy: made, brought: brought).save(in: copy.own)
            return made
        } catch {
            await takeBack(root, branch, start, here)
            throw error is Problem ? error : Problem.cannot(words(for: error))
        }
    }

    /// A file of the project as this copy has it; the file itself when it isn't in there.
    public func own(_ file: String) -> String {
        let path = ProjectKey.realPath(URL(fileURLWithPath: file)).path
        guard path.hasPrefix(project + "/"), !path.hasPrefix(root + "/") else { return file }
        let there = root + path.dropFirst(project.count)
        return FileManager.default.fileExists(atPath: there) ? there : file
    }

    /// Whether something in a project isn't committed: a copy that begins from a commit doesn't have it.
    public static func hasChanges(_ folder: URL, environment: [String: String] = ProcessInfo.processInfo.environment) async -> Bool {
        guard let place = try? await GitPlace.at(folder.path, environment).quiet(filters: false), let answer = try? await place.git.ask(["status", "--porcelain", "-z", "--no-renames"]), answer.code == 0 else { return false }
        // Other copies show there too, where nobody told git to leave them out.
        return answer.out.split(separator: 0).contains { !$0.starts(with: Data("?? .claude/worktrees/".utf8)) }
    }

    /// The copies Lanes made of a project, oldest first, also those whose folder is gone.
    public static func all(of folder: URL, environment: [String: String] = ProcessInfo.processInfo.environment) async throws -> [ProjectCopy] {
        let place = try await GitPlace.at(folder.path, environment), records = place.shared + "/worktrees"
        return ((try? FileManager.default.contentsOfDirectory(atPath: records)) ?? []).compactMap { CopyRecord.load(records + "/" + $0)?.copy }.sorted { $0.made < $1.made }
    }

    /// A worktree Lanes didn't make (Claude Code's own), so its result can be looked at and kept like the others'.
    /// `remove` leaves it alone.
    public static func existing(at folder: URL, project: URL, environment: [String: String] = ProcessInfo.processInfo.environment) async throws -> ProjectCopy {
        let place = try await GitPlace.at(folder.path, environment)
        guard place.isLinked else { throw Problem.cannot("“\((folder.path as NSString).lastPathComponent)” is the project itself, not a copy of it.") }
        if let mine = CopyRecord.load(place.own)?.copy { return mine }
        // Where its HEAD's own history begins is where the copy did.
        let log = try await place.git.maybe(["log", "--walk-reflogs", "--format=%H", "HEAD"])
        guard let first = log?.split(separator: "\n").last, var start = try await place.git.commit(String(first)) else { throw Problem.cannot("Lanes can't tell where this copy began.") }
        let home = try await GitPlace.at(project.path, git: place.git)
        // git forgets the oldest of it after three months. Then it's where the copy and the project parted.
        if let file = FileManager.default.contents(atPath: place.own + "/logs/HEAD"), !file.starts(with: Data(repeating: 48, count: 40)),
           let head = try await home.git.commit("HEAD"), let parted = try await place.git.maybe(["merge-base", "HEAD", head]) { start = parted }
        let attributes = try? FileManager.default.attributesOfItem(atPath: place.top)
        return ProjectCopy(id: UUID(), name: (place.top as NSString).lastPathComponent, root: place.top, folder: place.prefix.isEmpty ? place.top : place.top + "/" + place.prefix,
                           project: home.top, branch: try await place.git.maybe(["symbolic-ref", "--quiet", "--short", "HEAD"]) ?? "",
                           start: start, made: attributes?[.creationDate] as? Date ?? Date(), notes: [])
    }

    static func words(for error: Error) -> String {
        let code = (error as NSError).domain == NSPOSIXErrorDomain ? Int32((error as NSError).code) : ((error as NSError).userInfo[NSUnderlyingErrorKey] as? NSError).map { Int32($0.code) }
        switch code {
        case ENOSPC, EDQUOT: return ProjectGit.full
        case EACCES, EPERM: return "Lanes isn't allowed to write there."
        case EROFS: return "This disk can only be read."
        case ENOTSUP: return "The project is on a disk whose format doesn't let Lanes change files safely."
        case EXDEV: return "The project's files and its git folder are on different disks, so Lanes can't change them safely."
        default: return error.localizedDescription
        }
    }

    /// Letters, digits, dots, dashes and underscores: what Claude Code takes for the name of a copy.
    static func slug(_ name: String) -> String {
        var out = ""
        for c in name.unicodeScalars {
            let fits = c.isASCII && (c.properties.isAlphabetic || (48...57).contains(c.value) || c == "." || c == "_")
            if c == ".", out.hasSuffix(".") { continue }
            if fits { out.unicodeScalars.append(c) } else if !out.isEmpty, !out.hasSuffix("-") { out += "-" }
        }
        let ends = CharacterSet(charactersIn: "-._")
        out = String(out.trimmingCharacters(in: ends).prefix(56)).trimmingCharacters(in: ends)
        while out.lowercased().hasSuffix(".lock") { out = String(out.dropLast(5)) }
        return out.isEmpty ? "copy" : out
    }

    /// `.claude/worktrees` in the project's main folder. Through a link it could be anywhere, so Lanes refuses one, as Claude Code does.
    private static func home(in top: String) throws -> String {
        var path = top
        for part in [".claude", "worktrees"] {
            path += "/" + part
            switch Disk.look(path) {
            case .nothing:
                guard mkdir(path, 0o755) == 0 || errno == EEXIST else { throw Problem.cannot(words(for: Disk.error())) }
            case .folder: continue
            default: throw Problem.cannot("“\(path.dropFirst(top.count + 1))” in this project is a link or a file, so a copy can't be put there.")
            }
        }
        return path
    }

    /// Keeps the copies out of the person's `git status` through the project's private list of ignored files,
    /// which is never committed. Nothing is written when they're ignored already.
    private static func hide(in main: GitPlace) async throws {
        guard try await main.git.ask(["check-ignore", "-q", "--no-index", ".claude/worktrees/lanes/"]).code == 1 else { return }
        let file = main.shared + "/info/exclude", line = "/.claude/worktrees/"
        try? FileManager.default.createDirectory(atPath: main.shared + "/info", withIntermediateDirectories: true)
        let before = (try? String(contentsOfFile: file, encoding: .utf8)) ?? ""
        guard !before.split(whereSeparator: \.isNewline).contains(Substring(line)) else { return }
        // A link leads to a file kept somewhere else, perhaps in another project: it's left alone.
        let handle = open(file, O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW | O_CLOEXEC, 0o644)
        guard handle >= 0 else { return }
        defer { close(handle) }
        let text = (before.isEmpty || before.hasSuffix("\n") ? "" : "\n") + line + "\n"
        _ = text.withCString { write(handle, $0, strlen($0)) }
    }

    /// A folder and a branch that nobody has yet, and the project's files in it.
    private static func add(_ name: String, at start: String, in home: String, from here: GitPlace) async throws -> (root: String, branch: String) {
        let taken = Set(try await here.checkouts().map(\.path))
        // Without regard to capitals: on most Macs' disks two branches that differ only in those are one file, and
        // the new one would stand in front of the other's commits.
        let branches = Set(String(decoding: try await here.git.tell(["for-each-ref", "--format=%(refname:lstrip=2)", "refs/heads/"]), as: UTF8.self).split(separator: "\n").compactMap { $0.split(separator: "/").first?.lowercased() })
        for n in 1...200 {
            let name = n == 1 ? name : "\(name)-\(n)", root = home + "/" + name, branch = "worktree-" + name
            guard !branches.contains(branch.lowercased()), !taken.contains(root) else { continue }
            // Making the folder settles who has the name when two copies are made at once.
            guard mkdir(root, 0o755) == 0 else {
                if errno == EEXIST { continue }
                throw Problem.cannot(words(for: Disk.error()))
            }
            // The lock keeps Claude Code's clean-up of old worktrees, and git's own, away from it.
            var answer: ProjectGit.Answer
            do {
                repeat {
                    answer = try await here.git.at(here.top).ask(["worktree", "add", "--quiet", "--no-track", "--lock", "--reason", lockReason, "-b", branch, root, start], timeout: 900)
                    // Several made at once: what this one began is taken back, and it begins again.
                    if ProjectGit.isTooEarly(answer) { await takeBack(root, branch, start, here) }
                } while ProjectGit.isTooEarly(answer) && mkdir(root, 0o755) == 0
            } catch { await takeBack(root, branch, start, here); throw error }
            if answer.code == 0 { return (root, branch) }
            // The branch can be someone else's, made this very moment.
            let isTheirs = answer.said.contains("already exists")
            await takeBack(root, isTheirs ? nil : branch, start, here)
            if isTheirs { continue }
            throw here.git.problem(answer.said)
        }
        throw Problem.cannot("There are too many copies called “\(name)” already.")
    }

    /// Undoes a copy that wasn't finished. Nobody has worked in it.
    static func takeBack(_ root: String, _ branch: String?, _ start: String, _ here: GitPlace) async {
        _ = try? await here.git.ask(["worktree", "remove", "--force", "--force", root], timeout: 600)
        try? FileManager.default.removeItem(atPath: root)
        // On a full disk, the room its files took comes free after a moment, and git needs some to delete a branch.
        for wait in [0, 200, 500, 1_000] as [UInt64] {
            try? await Task.sleep(nanoseconds: wait * 1_000_000)
            guard let branch, let tip = try? await here.git.commit("refs/heads/" + branch), tip == start else { return }
            _ = try? await here.git.ask(["branch", "-D", "--quiet", branch])
        }
    }

    /// The default branch on the remote. It's fetched first when that hasn't happened in a day, for five seconds
    /// at most, as Claude Code does.
    private static func onlineStart(of here: GitPlace) async throws -> (String?, Note?) {
        guard try await here.git.maybe(["config", "--get", "remote.origin.url"]) != nil else { return (nil, .fromHere) }
        var git = here.git, note: Note?
        let ssh: String
        if let theirs = git.environment["GIT_SSH_COMMAND"] { ssh = theirs } else { ssh = try await git.maybe(["config", "--get", "core.sshCommand"]) ?? "ssh" }
        git.environment["GIT_SSH_COMMAND"] = ssh + " -o BatchMode=yes"
        let head = "refs/remotes/origin/HEAD"
        var branch = try await git.maybe(["symbolic-ref", "--quiet", head])
        let isKnown = branch != nil
        if !isKnown, !git.staysHere, let answer = try? await git.ask(["ls-remote", "--symref", "origin", "HEAD"], timeout: 5), answer.code == 0,
           let line = String(decoding: answer.out, as: UTF8.self).split(separator: "\n").first(where: { $0.hasPrefix("ref: refs/heads/") }) {
            branch = "refs/remotes/origin/" + line.dropFirst(16).prefix { $0 != "\t" }
        }
        guard let branch, branch.hasPrefix("refs/remotes/origin/") else { return (nil, .fromHere) }
        let heard = [here.own, here.shared].compactMap { (try? FileManager.default.attributesOfItem(atPath: $0 + "/FETCH_HEAD"))?[.modificationDate] as? Date }.max()
        if heard.map({ $0.timeIntervalSinceNow < -86_400 }) ?? true {
            let name = branch.dropFirst("refs/remotes/origin/".count)
            let answer = git.staysHere ? nil : try? await git.ask(["fetch", "--quiet", "--no-tags", "--no-recurse-submodules", "origin", "+refs/heads/\(name):\(branch)"], timeout: 5)
            if answer?.code != 0 { note = .notFetched }
        }
        // Remembered, so the remote isn't asked for every copy.
        if !isKnown, try await git.commit(branch) != nil { _ = try await git.ask(["symbolic-ref", head, branch]) }
        guard let commit = try await git.commit(branch) else { return (nil, .fromHere) }
        return (commit, note)
    }
}

/// What Lanes knows about a copy it made, kept in the copy's own part of the project's git folder: it goes
/// when the copy does, and says that Lanes made it.
struct CopyRecord: Codable {
    var copy: ProjectCopy
    /// Files that came along through `.worktreeinclude`, as they were.
    var brought: [Brought] = []
    /// What the copy held (git's name for all of its files together) when it was brought into the project.
    var kept: String?
    /// It's being removed: all that could be lost was looked at, and this commit has it (empty: there was nothing).
    /// If the Mac stopped in the middle, half of its files are gone, which isn't the agent's work.
    var going: String?

    struct Brought: Codable, Equatable { var path: String, size: Int64, changed: Int64 }

    private static let name = "/lanes-copy.json"

    static func load(_ own: String) -> CopyRecord? {
        FileManager.default.contents(atPath: own + name).flatMap { try? JSONDecoder().decode(CopyRecord.self, from: $0) }
    }

    func save(in own: String) throws { try PrivateFile.write(JSONEncoder().encode(self), to: URL(fileURLWithPath: own + Self.name)) }
}
