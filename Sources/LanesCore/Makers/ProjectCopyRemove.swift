import Darwin
import Foundation

extension ProjectCopy {
    /// What may be lost when a copy is removed. Nothing, unless the person has said so.
    public struct Losing: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        /// Work in its files that's in no commit and wasn't kept, and programs still at work there.
        public static let work = Losing(rawValue: 1)
        /// The branch, with commits that are on no other.
        public static let commits = Losing(rawValue: 2)
    }

    public struct Removed: Equatable, Sendable {
        /// Its branch, when it's still there because it has commits no other branch has.
        public let branchLeft: String?
        /// A commit with everything that wasn't in one, and with the branch's when that went too. It's on no branch:
        /// `git branch <name> <commit>` brings it back, for about two weeks, until git cleans up.
        public let saved: String?
    }

    /// Removes a copy Lanes made, and its branch when nothing on it would be lost. Never the project itself, and
    /// never a copy with work in it: that's `Problem.wouldLose`, unless the work was kept or `losing` says so.
    @discardableResult
    public static func remove(_ copy: ProjectCopy, losing: Losing = [], environment: [String: String] = ProcessInfo.processInfo.environment) async throws -> Removed {
        let project = try await home(of: copy, environment)
        let name = remembered(copy, in: project)
        var record = name.flatMap { CopyRecord.load(project.shared + "/worktrees/" + $0) }
        // It was looked at and saved before, and removing it stopped halfway: the rest of its files go now. Unless someone went on in it.
        let main = try await project.main()
        if let name, let going = record?.going, record?.copy.root == copy.root, Disk.look(copy.root) == .folder, isInPlace(copy.root, main) {
            let busy = losing.contains(.work) ? [] : programs(in: copy.root)
            guard busy.isEmpty else { throw Problem.inUse(busy) }
            if try await hasNew(copy.root, since: going.isEmpty ? "HEAD" : going, project.git) {
                CopyRecord.change(project.shared + "/worktrees/" + name) { $0.going = nil }
                record?.going = nil
            } else { try clear(copy.root) }
        }
        guard case .folder = Disk.look(copy.root) else {
            // Its folder is gone already. What git still remembers of it goes, when that's this copy.
            var saved = record?.going.flatMap { $0.isEmpty ? nil : $0 }
            if let name {
                // The commits are still here, and only git's memory of the copy leads to those on no branch.
                let head = "worktrees/\(name)/HEAD", loose = record?.going == nil ? try await loose(head, project.git) : 0
                guard loose == 0 || losing.contains(.work) else { throw Problem.wouldLose([.commits(loose)]) }
                if loose > 0 { saved = await save(head + "^{tree}", of: copy, over: [head], in: project) }
                _ = try await project.git.ask(["worktree", "unlock", copy.root])
                try await project.git.tell(["worktree", "remove", copy.root])
            }
            return try await dropBranch(of: copy, in: project, losing: losing, saved: saved, isKept: false)
        }
        let place = try await copy.place(environment)
        try check(copy, at: place, in: project, main)
        let nested = try await project.checkouts().map(\.path).filter { $0.isInside(place.top) }
        guard nested.isEmpty else { throw Problem.wouldLose([.projects(nested.map { $0.without(first: place.top.utf8.count + 1) })]) }

        let shot: Snapshot?
        do { shot = try await Snapshot(of: place) } catch {
            // What's in it can't be told, so it may be anything.
            guard losing.contains(.work) else { throw error }
            shot = nil
        }
        var isKept = shot != nil && CopyRecord.load(place.own)?.kept == shot?.tree
        if !isKept, let shot { isKept = (try? await copy.isThere(shot)) == true }
        if !losing.contains(.work) {
            let losses = try await losses(at: place, shot, isKept: isKept)
            guard losses.isEmpty else { throw Problem.wouldLose(losses) }
            let busy = programs(in: place.top)
            guard busy.isEmpty else { throw Problem.inUse(busy) }
        }

        let head = try await place.git.maybe(["rev-parse", "HEAD^{tree}"])
        let isClean = shot != nil && head == shot?.tree
        // Even what's kept, or given up, can be found again for a while. A full disk is no reason to stop: that's often why it goes.
        let last = isClean ? nil : try? await Snapshot(of: place, keeping: true)
        if let last, last.tree != shot?.tree, !losing.contains(.work) { throw Problem.cannot("Files in the copy “\(copy.name)” are still changing. Wait until the agent is done.") }
        var saved: String?
        if let last { saved = await save(last.tree, of: copy, over: ["HEAD", "refs/heads/" + copy.branch], in: place) }
        else if isClean, try await loose("HEAD", place.git) > 0 { saved = await save("HEAD^{tree}", of: copy, over: ["HEAD", "refs/heads/" + copy.branch], in: place) }
        let submodules = (try? await place.submodules()) ?? []
        // Clean, git makes sure of that once more itself.
        let mustForce = !isClean || losing.contains(.work) || submodules.contains { !Disk.contents(place.top + "/" + $0).isEmpty }
        CopyRecord.change(place.own) { $0.going = saved ?? "" }
        _ = try await project.git.ask(["worktree", "unlock", place.top])
        let answer = try await project.git.ask(["worktree", "remove"] + (mustForce ? ["--force"] : []) + [place.top], timeout: 900)
        if answer.code != 0, Disk.look(place.own) != .nothing {
            // It refused, before it touched anything.
            CopyRecord.change(place.own) { $0.going = nil }
            _ = try? await project.git.ask(["worktree", "lock", "--reason", lockReason, place.top])
            throw project.git.problem(answer.said)
        }
        // Folders that can only be read (some tools' downloads) stop git halfway.
        if Disk.look(place.top) != .nothing { try clear(place.top) }
        return try await dropBranch(of: copy, in: project, losing: losing, saved: saved, isKept: isKept)
    }

    /// Lanes, or the Mac, stopped while a copy was being made: what's there of it goes, with its branch. Nobody was ever told
    /// of it, and it isn't in any list. One that's younger can be another Lanes' that's making it now.
    public static func clearUnfinished(in project: URL, olderThan age: TimeInterval = 3_600, environment: [String: String] = ProcessInfo.processInfo.environment) async {
        guard let place = try? await GitPlace.at(project.path, environment).quiet(filters: false), let main = try? await place.main() else { return }
        for name in Disk.contents(place.shared + "/worktrees") {
            let own = place.shared + "/worktrees/" + name
            func text(_ file: String) -> String {
                guard case .file = Disk.look(own + "/" + file) else { return "" }
                return FileManager.default.contents(atPath: own + "/" + file).map { String(decoding: $0, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
            }
            guard Disk.look(own + "/lanes-copy.json") == .nothing, text("locked") == lockReason, case .file(let lock) = Disk.look(own + "/locked"), Date().timeIntervalSince1970 - Double(lock.changed) / 1e9 > age else { continue }
            let root = (text("gitdir") as NSString).deletingLastPathComponent, branch = text("HEAD").replacingOccurrences(of: "ref: refs/heads/", with: "")
            guard isInPlace(root, main), branch.hasPrefix("worktree-"), programs(in: root).isEmpty, let tip = try? await place.git.commit("refs/heads/" + branch) else { continue }
            // Where it began is where it still is, and there's nothing in it but that.
            guard text("logs/HEAD").split(separator: "\n").allSatisfy({ $0.split(separator: " ").dropFirst().first.map(String.init) == tip }) else { continue }
            // What says so is a file in the project's git folder: only a folder that git itself knows as this one goes.
            if Disk.look(root) == .folder, !Disk.contents(root).isEmpty {
                guard let there = try? await GitPlace.at(root, git: place.git), there.top == root, there.own == GitPlace.real(own), (try? await hasNew(root, since: tip, place.git)) == false else { continue }
            }
            await takeBack(root, branch, tip, place)
        }
    }

    static let lockReason = "Lanes made this copy for an agent"

    /// The project the copy belongs to: from the folder it was made from, or the copy itself when that's gone.
    private static func home(of copy: ProjectCopy, _ environment: [String: String]) async throws -> GitPlace {
        guard case .folder = Disk.look(copy.project) else { return try await copy.place(environment).main().quiet(filters: false) }
        return try await GitPlace.at(copy.project, environment).quiet(filters: false)
    }

    /// What git calls the copy, when it still knows it.
    private static func remembered(_ copy: ProjectCopy, in project: GitPlace) -> String? {
        let all = project.shared + "/worktrees"
        return Disk.contents(all).first { CopyRecord.load(all + "/" + $0)?.copy.id == copy.id }
    }

    /// Whether there's anything in a checkout that a commit doesn't have. What's missing doesn't count.
    private static func hasNew(_ root: String, since commit: String, _ git: ProjectGit) async throws -> Bool {
        guard let place = try? await GitPlace.at(root, git: git), place.top == root else { return false }
        let shot = try await Snapshot(of: place)
        return TreeDiff.entries(try ProjectGit.names(try await shot.git.tell(["diff-tree", "-r", "-z", "--raw", "--no-renames", commit, shot.tree]))[...]).entries.contains { $0.newMode != "000000" }
    }

    /// How many commits a checkout is on that no branch, tag or remote has. On a branch, commits stay with it.
    private static func loose(_ head: String, _ git: ProjectGit) async throws -> Int {
        guard try await git.commit(head) != nil else { return 0 }
        return Int(try await git.line(["rev-list", "--count", head, "--not", "--branches", "--remotes", "--tags"])) ?? 1
    }

    /// Only a folder Lanes made, in the place it makes them, that git knows as a worktree of this project.
    private static func check(_ copy: ProjectCopy, at place: GitPlace, in project: GitPlace, _ main: GitPlace) throws {
        guard let record = CopyRecord.load(place.own), record.copy.id == copy.id, record.copy.root == copy.root else {
            throw Problem.cannot("Lanes didn't make the copy “\(copy.name)”, so it leaves it alone.")
        }
        guard place.shared == project.shared, isInPlace(place.top, main) else { throw Problem.cannot("“\(copy.name)” isn't where Lanes puts copies, so it leaves it alone.") }
    }

    /// The record of a copy is a file in the project's git folder, which a project can come with: it's no reason to clear another place.
    private static func isInPlace(_ root: String, _ main: GitPlace) -> Bool {
        GitPlace.real(root) == root && (root as NSString).deletingLastPathComponent == main.top + "/.claude/worktrees"
    }

    /// What would be gone with the folder.
    static func losses(at place: GitPlace, _ shot: Snapshot?, isKept: Bool) async throws -> [Loss] {
        guard let shot else { return [] }
        var losses: [Loss] = [], inside: [String] = []
        if let what = place.underWay { losses.append(.underWay(what)) }
        let raw = try await shot.git.tell(["diff-tree", "-r", "-z", "--raw", "--no-renames", "HEAD", shot.tree])
        let entries = TreeDiff.entries(try ProjectGit.names(raw)[...]).entries, changed = entries.map(\.path)
        if isKept {
            // Another version of a project inside this one isn't brought over by `keep`.
            inside = entries.filter { $0.oldMode == "160000" || $0.newMode == "160000" }.map(\.path)
        } else {
            // Made ready to commit, and then changed back in the file: only the index has it.
            let staged = try ProjectGit.names(try await place.git.at(place.top).tell(["diff-index", "--cached", "-z", "--name-only", "--no-renames", "HEAD"]))
            let files = changed + staged.filter { !changed.contains($0) }
            if !files.isEmpty { losses.append(.files(files)) }
            let loose = try await loose("HEAD", place.git)
            if loose > 0 { losses.append(.commits(loose)) }
        }
        let made = try await shot.passedOver().filter { !ToolOutput.isIn($0) }
        return losses + (try await shot.leftOut(also: inside)) + (made.isEmpty ? [] : [.made(made)])
    }

    /// The commit that has everything a snapshot saw of a checkout: its own last one, or a new one that no branch has.
    static func commit(_ shot: Snapshot, and branch: String? = nil, saying message: String) async throws -> String {
        let place = shot.place
        if let head = try await place.git.commit("HEAD"), try await place.git.maybe(["rev-parse", "HEAD^{tree}"]) == shot.tree { return head }
        return try await commit(shot.tree, over: ["HEAD"] + (branch.map { ["refs/heads/" + $0] } ?? []), saying: message, in: place)
    }

    /// A new file that people don't mean to share, by its name: `.env`, a private key, a tool's sign-in.
    static func mayHoldKeys(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent.lowercased(), kind = (name as NSString).pathExtension
        if name.hasPrefix(".env") { return !["example", "sample", "template", "dist", "defaults"].contains(kind) }
        return ["pem", "key", "p8", "p12", "pfx", "jks", "keystore", "kdbx", "ppk"].contains(kind) || [".netrc", ".npmrc", ".pypirc", ".pgpass", ".htpasswd", ".git-credentials"].contains(name)
            || name.range(of: #"^(id_(rsa|dsa|ecdsa|ed25519)|(client[-_])?secrets?(\.[a-z]+)?|credentials?(\.(json|ya?ml|csv|ini|txt))?|service[-_]?account.*\.json)$"#, options: .regularExpression) != nil
    }

    /// What goes with a copy, in a commit that no branch has. It's new, and git keeps what a new one leads to when it cleans up.
    private static func save(_ tree: String, of copy: ProjectCopy, over names: [String], in place: GitPlace) async -> String? {
        try? await commit(tree, over: names, saying: "What was in the copy “\(copy.name)” when it was removed", in: place)
    }

    private static func commit(_ tree: String, over names: [String], saying message: String, in place: GitPlace) async throws -> String {
        var git = place.git.at(place.top)
        for who in ["AUTHOR", "COMMITTER"] { git.environment.merge(["GIT_\(who)_NAME": "Lanes", "GIT_\(who)_EMAIL": "lanes@localhost"]) { $1 } }
        var parents: [String] = []
        for name in names { if let commit = try? await git.commit(name), !parents.contains(commit) { parents.append(commit) } }
        return try await git.line(["commit-tree", "--no-gpg-sign", tree, "-m", message] + parents.flatMap { ["-p", $0] })
    }

    /// The branch goes when every commit on it is somewhere else too. Only after the copy did: its own HEAD would count as somewhere else.
    private static func dropBranch(of copy: ProjectCopy, in project: GitPlace, losing: Losing, saved: String?, isKept: Bool) async throws -> Removed {
        let name = "refs/heads/" + copy.branch
        guard copy.branch.hasPrefix("worktree-"), let tip = try await project.git.commit(name) else { return Removed(branchLeft: nil, saved: saved) }
        let own = try await project.git.ask(["rev-list", "--max-count=1", tip, "--not", "--exclude=" + name, "--all"])
        let isMerged = own.code == 0 && own.out.isEmpty
        // Only the commit it began with: that has the project as it was, or another copy's work, which is in the project once this one's is.
        let isDone = tip == copy.start && (copy.madeOf == .changes || copy.madeOf != nil && isKept)
        guard isMerged || isDone || losing.contains(.commits) else { return Removed(branchLeft: copy.branch, saved: saved) }
        var saved = saved
        if !isMerged, !isDone, saved == nil { saved = await save(tip + "^{tree}", of: copy, over: [tip], in: project) ?? tip }
        // git refuses when someone has the branch checked out elsewhere: then it's theirs now.
        guard try await project.git.ask(["branch", "-D", "--quiet", "--", copy.branch]).code == 0 else { return Removed(branchLeft: copy.branch, saved: saved) }
        return Removed(branchLeft: nil, saved: saved)
    }

    /// Deletes what's left of a copy that was just removed. Links in it are deleted, not followed.
    private static func clear(_ folder: String) throws {
        func open(_ folder: String) {
            chmod(folder, 0o700)
            for name in Disk.contents(folder) where Disk.look(folder + "/" + name) == .folder { open(folder + "/" + name) }
        }
        open(folder)
        do { try FileManager.default.removeItem(atPath: folder) } catch {
            throw Problem.cannot("The copy is removed from git, but some of its files couldn't be deleted. They're in \(folder).")
        }
    }

    /// The names of programs that were started in a folder, or went there.
    static func programs(in folder: String) -> [String] {
        var ids = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 64)
        let count = Int(proc_listallpids(&ids, Int32(ids.count * MemoryLayout<pid_t>.size)))
        var names: [String] = []
        for id in ids.prefix(max(0, count)) where id != getpid() {
            var info = proc_vnodepathinfo()
            let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
            guard proc_pidinfo(id, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { continue }
            let place = withUnsafePointer(to: &info.pvi_cdir.vip_path) { $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) } }
            if place == folder || place.isInside(folder), let name = ForegroundProgram.name(id), !names.contains(name) { names.append(name) }
        }
        return names
    }
}
