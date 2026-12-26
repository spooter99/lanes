import Darwin
import Foundation

extension ProjectCopy {
    /// What was brought into the project, and what `undo` needs to take it out again. Save it with the conversation.
    public struct Kept: Codable, Equatable, Identifiable, Sendable {
        public let id: UUID
        public let copy: ProjectCopy
        /// The top of the project the files are in now.
        public let project: String
        /// The files that were changed there.
        public let files: [String]
        /// Of those, the ones the person had changed as well: both changes are in them.
        public let joined: [String]
        /// What the agent changed and couldn't be brought over. Also files that were brought before and that the
        /// person changed since, when the agent did nothing new in them: those stay as the person has them.
        public let leftOut: [String]
        let store: String

        /// Whether `undo` still has what it needs. It's thrown away after thirty days.
        public var canUndo: Bool { Disk.look(store + "/record.json") != .nothing }

        /// Beside what `undo` needs, so it's found again when Lanes ended before anyone wrote down what `keep` had done.
        private static func note(_ store: String) -> String { store + "/kept.json" }
        func leaveNote() { if let data = try? JSONEncoder().encode(self) { try? PrivateFile.write(data, to: URL(fileURLWithPath: Self.note(store))) } }
        static func byNote(_ store: String) -> Kept? {
            guard let done = FileExchange.load(store)?.record, done.phase == .done, let data = FileManager.default.contents(atPath: note(store)), let kept = try? JSONDecoder().decode(Kept.self, from: data) else { return nil }
            // It's a file in the project's git folder: what it says about another place doesn't count.
            return kept.store == store && kept.project == done.root ? kept : nil
        }
    }

    /// Everything Lanes brought into a project that can still be taken out, the latest first.
    public static func brought(into project: URL, environment: [String: String] = ProcessInfo.processInfo.environment) async throws -> [Kept] {
        let here = try await GitPlace.at(project.path, environment), stores = ExchangeLock.stores(in: here)
        return Disk.contents(stores).compactMap { Kept.byNote(stores + "/" + $0) }.sorted { FileExchange.load($0.store)?.record.date ?? .distantPast > FileExchange.load($1.store)?.record.date ?? .distantPast }
    }

    /// Brings the copy's result into a project as changes that aren't committed. All of it, or nothing: when
    /// something is in the way, nothing is changed and `Problem.inTheWay` names it. The index, the branch and
    /// stashes aren't touched, and what was there can be put back with `undo`. When the agent goes on, it can be
    /// kept again: then what's new since is brought, and what the person did with the rest in the meantime stays.
    /// - Parameter project: where to; the project the copy was made from when it's nil.
    /// - Parameter seen: files that were in the way before, and that the agent has put together with its own since.
    /// - Parameter start: an earlier commit to bring in everything since, for a copy that began from another one whose work isn't in the project either.
    public static func keep(_ copy: ProjectCopy, in project: URL? = nil, since start: String? = nil, knowing seen: Seen? = nil, environment: [String: String] = ProcessInfo.processInfo.environment) async throws -> Kept {
        try await keep(copy, in: project, since: start, knowing: seen, environment: environment) {}
    }

    static func keep(_ copy: ProjectCopy, in project: URL?, since start: String? = nil, knowing seen: Seen? = nil, environment: [String: String], before: @escaping () throws -> Void) async throws -> Kept {
        let there = try await copy.place(environment)
        let here = try await GitPlace.at(project?.path ?? copy.project, environment).quiet(filters: true)
        guard here.shared == there.shared else { throw Problem.cannot("“\((here.top as NSString).lastPathComponent)” isn't the project this copy was made from.") }
        guard here.top != there.top else { throw Problem.cannot("This is the copy itself.") }
        if let what = there.underWay { throw Problem.cannot("\(what) isn't finished in the copy, so its work isn't whole yet.") }
        let lock = try ExchangeLock(here)
        defer { lock.release() }
        try here.checkQuiet()

        let shot = try await Snapshot(of: there)
        let raw = try await shot.git.tell(["diff-tree", "-r", "-z", "--raw", "--no-renames", "--no-abbrev", start ?? copy.start, shot.tree])
        let all = try TreeDiff.entries(ProjectGit.names(raw)[...]).entries
        let list = LastKept.list(there, in: here)
        var last = LastKept.load(list) ?? LastKept()
        let changes = last.adding(to: all.filter { $0.oldMode != "160000" && $0.newMode != "160000" })
        guard !all.isEmpty || !changes.isEmpty else { throw Problem.cannot("Nothing was changed in this copy.") }

        let inside = all.filter { $0.oldMode == "160000" || $0.newMode == "160000" }.map(\.path)
        let plan = try await KeepPlan(changes, since: last, from: shot, into: here, knowing: seen)
        // It owns the files it joined, until they're laid out.
        defer { withExtendedLifetime(plan) {} }
        guard plan.blocked.isEmpty else { throw Problem.inTheWay(plan.blocked) }
        let kept = Kept(id: UUID(), copy: copy, project: here.top, files: plan.moves.map(\.path), joined: plan.moves.filter(\.isJoined).map(\.path),
                        leftOut: inside + shot.projects.filter { !inside.contains($0) } + shot.ignored + plan.left, store: lock.stores + "/" + UUID().uuidString)
        try await exchange(plan.moves, in: here.top, store: kept.store, before: before) {
            // Laid out from the copy's own files. If the agent wrote in them meanwhile, they may not belong together.
            guard try await Snapshot(of: there).tree == shot.tree else { throw Problem.cannot("The agent is still changing files in this copy. Wait until it's done.") }
            try here.checkQuiet()
            kept.leaveNote()
        }
        // Without these, the next time is as the first: then what's here already can be in the way.
        shot.shelve(changes)
        try? last.take(changes, paths: kept.files, list: list).save(in: kept.store)
        try? last.save(list)
        CopyRecord.change(there.own) { $0.kept = shot.tree }
        return kept
    }

    /// Takes out what `keep` brought in, and puts back what was there, all of it or nothing: when one of the
    /// files was changed since, nothing is changed and `Problem.inTheWay` names it.
    /// - Returns: what undoes this again. The agent's files aren't lost, even when its copy is gone.
    @discardableResult
    public static func undo(_ kept: Kept, environment: [String: String] = ProcessInfo.processInfo.environment) async throws -> Kept {
        try await undo(kept, environment: environment) {}
    }

    static func undo(_ kept: Kept, environment: [String: String], before: @escaping () throws -> Void) async throws -> Kept {
        let here = try await GitPlace.at(kept.project, environment)
        let lock = try ExchangeLock(here)
        defer { lock.release() }
        try here.checkQuiet()
        guard let done = FileExchange.load(kept.store), done.record.phase == .done, done.record.root == here.top, done.isInside else {
            throw Problem.cannot("What was there before isn't kept any more, so this can't be undone.")
        }
        var blocked: [Blocked] = [], moves: [KeepPlan.Move] = []
        let brought = Set(done.record.steps.filter { $0.after != nil }.map(\.path))
        for (n, step) in done.record.steps.enumerated() {
            let path = here.top + "/" + step.path, now = try FileExchange.Sight.of(path), isAsLeft: Bool
            if let after = step.after {
                isAsLeft = now.map(after.isAlike) ?? false
            } else {
                // Where only the capitals of a name changed, the old name still finds the file, under its new one.
                isAsLeft = [.nothing, .folder].contains(Disk.look(path)) || brought.contains { KeepPlan.isSame($0, step.path, in: here.top) }
            }
            guard isAsLeft else {
                // Put back already, with git or by hand.
                let isBack = step.before.map { was in now.map(was.isAlike) ?? false } ?? (Disk.look(path) == .nothing)
                if !isBack { blocked.append(Blocked(path: step.path, why: .changedSince)) }
                continue
            }
            moves.append(.init(path: step.path, before: step.after == nil ? nil : now, source: step.before == nil ? nil : done.old(n), mode: step.before?.print.mode))
        }
        // A folder that has something new in it, where a file was.
        let going = Set(moves.filter { $0.source == nil }.map(\.path))
        for move in moves where move.source != nil && !KeepPlan.isFree(move.path, in: here.top, without: going) { blocked.append(Blocked(path: move.path, why: .place)) }
        guard blocked.isEmpty else { throw Problem.inTheWay(blocked) }
        // From here on the copy may be the only place with the agent's work again.
        let own = here.shared + "/worktrees", records = Disk.contents(own).map { own + "/" + $0 }.filter { CopyRecord.load($0)?.copy.id == kept.copy.id }
        let marks = records.map { ($0, CopyRecord.load($0)?.kept) }
        records.forEach { CopyRecord.change($0) { $0.kept = nil } }
        let turn = LastKept.Turn.load(kept.store)
        if let turn { LastKept.goBack(turn) }
        let undone = Kept(id: UUID(), copy: kept.copy, project: here.top, files: moves.map(\.path), joined: [], leftOut: [], store: lock.stores + "/" + UUID().uuidString)
        do { try await exchange(moves, in: here.top, store: undone.store, permissions: done.record.emptied, leaving: done.record.empty, before: before) {} } catch {
            for (record, mark) in marks { CopyRecord.change(record) { $0.kept = mark } }
            if let turn { LastKept.goBack(turn.reversed(for: turn.paths)) }
            throw error
        }
        try? turn?.reversed(for: undone.files).save(in: undone.store)
        try? FileManager.default.removeItem(atPath: kept.store)
        return undone
    }

    /// Puts a project right after Lanes, or the Mac, stopped in the middle of `keep` or `undo`. Quick when there's
    /// nothing to do: call it when Lanes starts, for the projects that have copies. `keep` and `undo` do it first themselves.
    public static func mend(_ project: URL, environment: [String: String] = ProcessInfo.processInfo.environment) async throws {
        let here = try await GitPlace.at(project.path, environment)
        guard Disk.look(ExchangeLock.stores(in: here)) != .nothing else { return }
        // Taking the lock does it.
        try ExchangeLock(here).release()
    }

    /// Lays out the new versions in the store, then lets them change places with the project's.
    private static func exchange(_ moves: [KeepPlan.Move], in root: String, store: String, permissions: [String: UInt16] = [:], leaving: [String] = [], before: @escaping () throws -> Void, whenReady: () async throws -> Void) async throws {
        var exchange: FileExchange?
        do {
            try FileManager.default.createDirectory(atPath: store, withIntermediateDirectories: true)
            var steps: [FileExchange.Step] = []
            for (n, move) in moves.enumerated() {
                try before()
                var after: FileExchange.Sight?
                if let source = move.source {
                    let new = "\(store)/new-\(n)"
                    try Disk.copy(source, to: new)
                    // Dated now: a build tool goes by the date to see what's new.
                    try Disk.freshen(new, mode: move.mode)
                    after = try FileExchange.Sight.of(new)
                }
                steps.append(.init(path: move.path, before: move.before, after: after))
            }
            try await whenReady()
            exchange = FileExchange(store: store, root: root, steps: steps, permissions: permissions, leaving: leaving)
            exchange?.before = before
            try exchange?.run()
        } catch let error as FileExchange.Unplugged {
            throw error
        } catch {
            // Not when there are files in it that couldn't be put back. That may not be written down: on a full disk it can't be.
            if exchange?.record.phase != .stuck { try? FileManager.default.removeItem(atPath: store) }
            switch error {
            case let changed as FileExchange.Changed: throw Problem.cannot("“\(changed.path)” was changed at the same moment, so everything was left as it was. Try again.")
            case is Problem: throw error
            default: throw Problem.cannot(words(for: error) + " Nothing was changed.")
            }
        }
    }
}

/// One `keep` or `undo` at a time in a project, also between two copies of Lanes. The Mac lets go of it when Lanes stops.
final class ExchangeLock {
    let stores: String
    private let file: Int32

    static func stores(in place: GitPlace) -> String { place.own + "/lanes/kept" }

    /// Takes the lock, and puts right what a stop halfway left.
    init(_ place: GitPlace) throws {
        stores = Self.stores(in: place)
        // A link there could lead to a folder of the person's, and this clears up in it.
        for folder in [(stores as NSString).deletingLastPathComponent, stores] {
            guard [.nothing, .folder].contains(Disk.look(folder)) else { throw ProjectCopy.Problem.cannot("“\((folder as NSString).lastPathComponent)” in this project's git folder is a link or a file, so Lanes leaves the project alone.") }
        }
        do { try FileManager.default.createDirectory(atPath: stores, withIntermediateDirectories: true) } catch { throw ProjectCopy.Problem.cannot(ProjectCopy.words(for: error)) }
        file = open(place.own + "/lanes/lock", O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard file >= 0, flock(file, LOCK_EX | LOCK_NB) == 0 else {
            if file >= 0 { close(file) }
            throw ProjectCopy.Problem.cannot("Another result is being brought into this project right now. Try again in a moment.")
        }
        do {
            try FileExchange.mend(stores, in: place.top)
        } catch { close(file); throw error }
        // Undoing is for the days after.
        for name in Disk.contents(stores) {
            guard let record = FileExchange.load(stores + "/" + name)?.record, record.phase == .done, record.date.timeIntervalSinceNow < -30 * 86_400 else { continue }
            try? FileManager.default.removeItem(atPath: stores + "/" + name)
        }
    }

    /// Let go of by name: a program that's just being started can have the file for a moment longer.
    func release() {
        flock(file, LOCK_UN)
        close(file)
    }
}

extension CopyRecord {
    static func change(_ own: String, _ body: (inout CopyRecord) -> Void) {
        guard var record = load(own) else { return }
        body(&record)
        try? record.save(in: own)
    }
}

extension GitPlace {
    /// Nothing is brought into a project git is in the middle of something in: stopping a rebase or a merge
    /// puts files back to the last commit, and would take the new changes with it.
    func checkQuiet() throws {
        if let what = underWay { throw ProjectCopy.Problem.cannot("\(what) is under way in your project. Finish it or stop it, then try again.") }
        if Disk.look(index + ".lock") != .nothing { throw ProjectCopy.Problem.cannot("Git is busy in your project. Try again in a moment.") }
    }
}

extension Disk {
    /// The first thing on the way to a path that isn't a folder, or the path itself when a folder is there.
    static func obstacle(to path: String, in root: String) -> String? {
        let parts = path.pathParts
        for end in parts.indices {
            let part = parts[...end].joined(separator: "/")
            switch look(root + "/" + part) {
            case .nothing: return nil
            case .folder: if end == parts.count - 1 { return part }
            default: return end == parts.count - 1 ? nil : part
            }
        }
        return nil
    }

    static func freshen(_ path: String, mode: UInt16?) throws {
        if case .link = look(path) { try check(lutimes(path, nil)); return }
        if let mode { try check(chmod(path, mode_t(mode))) }
        try check(utimes(path, nil))
        let file = open(path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW)
        guard file >= 0 else { throw error() }
        fsync(file)
        close(file)
    }
}

/// What bringing a set of changes into a project comes to, worked out without changing anything.
struct KeepPlan {
    struct Move {
        var path: String
        var before: FileExchange.Sight?
        /// The file to put there. nil: the one there goes.
        var source: String?
        var mode: UInt16?
        var isJoined = false
    }

    private(set) var moves: [Move] = []
    private(set) var blocked: [ProjectCopy.Blocked] = []
    /// Brought before, changed by the person since, and nothing new from the agent: they stay as they are.
    private(set) var left: [String] = []
    /// Files joined from two are here until they're laid out.
    private let scratch: Scratch

    /// What a file is to git: its kind, and its content's name.
    private struct Content: Equatable { var isLink: Bool, name: String }

    /// Both the agent and the person changed it.
    private struct Both { var change: TreeDiff.Entry, sight: FileExchange.Sight, last: LastKept.File?, mode: UInt16, isDone: Bool }

    init(_ changes: [TreeDiff.Entry], since last: LastKept, from shot: Snapshot, into project: GitPlace, knowing seen: ProjectCopy.Seen? = nil) async throws {
        scratch = try Scratch()
        let copy = shot.place
        for change in changes where !Disk.isInside(change.path) {
            throw ProjectCopy.Problem.cannot("“\(change.path)” isn't a place Lanes writes in.")
        }
        let going = changes.filter { $0.newMode == "000000" }, goingPaths = Set(going.map(\.path)), changed = changes.filter { $0.oldMode != "000000" }
        let lasts = Dictionary(last.files.map { ($0.path.bytes, $0) }) { $1 }

        // What's there now, before git reads it: a later change is then noticed.
        var here: [Data: FileExchange.Sight] = [:]
        var open: [TreeDiff.Entry] = []
        for change in changes {
            let path = project.top + "/" + change.path
            if Disk.obstacle(to: change.path, in: project.top) != nil {
                // It's gone already, or comes back where it was taken away the last time.
                if change.newMode == "000000" { continue }
                let isNew = change.oldMode == "000000" || lasts[change.path.bytes]?.mode == "000000"
                if isNew, Self.isFree(change.path, in: project.top, without: goingPaths) { open.append(change) } else { blocked.append(.init(path: change.path, why: .place)) }
                continue
            }
            if case .other = Disk.look(path) { blocked.append(.init(path: change.path, why: .place)); continue }
            if let sight = try FileExchange.Sight.of(path) {
                let isNew = change.oldMode == "000000"
                // Another way to write the name of a file that's changed the same way.
                if isNew, changed.contains(where: { $0.new == change.new && $0.newMode == change.newMode && Self.isSame($0.path, change.path, in: project.top) }) { continue }
                // Only the capitals of its name change: on this disk the old name is the same file.
                let isItself = isNew && going.contains { Self.isSame($0.path, change.path, in: project.top) }
                if !isItself { here[change.path.bytes] = sight }
            }
            open.append(change)
        }
        let now = try await Self.contents(open.map(\.path).filter { here[$0.bytes] != nil }.sorted(), of: changes, in: project, scratch: scratch.path)

        var toJoin: [Both] = []
        for change in open {
            let old = Self.content(change.oldMode, change.old), new = Self.content(change.newMode, change.new), last = lasts[change.path.bytes]
            // It was in the way before, and the agent has put the person's version and its own together since.
            if let seen, seen.isJoined(change.path, project: here[change.path.bytes], copy: copy.top) {
                let mine = here[change.path.bytes]
                if new != nil || mine != nil { moves.append(Move(path: change.path, before: mine, source: new == nil ? nil : copy.top + "/" + change.path, isJoined: new != nil && mine != nil)) }
                continue
            }
            // As it was brought the last time, or else as it was in the beginning; and whether the agent did nothing since.
            let then = last.map { Self.content($0.mode, $0.name) } ?? old, isDone = last != nil && then == new
            guard let sight = here[change.path.bytes] else {
                if new == nil { continue }
                // Gone with the other changes when they were taken out by hand, or never brought: here it comes. One that
                // was in the project from the beginning is the person's to delete.
                if old == nil || then == nil { moves.append(Move(path: change.path, before: nil, source: copy.top + "/" + change.path)) }
                else if isDone { left.append(change.path) } else { blocked.append(.init(path: change.path, why: .missing)) }
                continue
            }
            guard let current = now[change.path.bytes] else { throw ProjectCopy.Problem.cannot("“\(change.path)” was changed at the same moment. Try again.") }
            guard let new else {
                if current == old || current == then { moves.append(Move(path: change.path, before: sight, source: nil)) }
                else if isDone { left.append(change.path) } else { blocked.append(.init(path: change.path, why: .changedToo)) }
                continue
            }
            // Whether it can be run is its own small thing: the agent's word when it changed it, the person's otherwise.
            let isRun = change.newMode == "100755", isRunNew = isRun != (change.oldMode == "100755") || last.map { isRun != ($0.mode == "100755") } ?? false
            var mode = sight.print.mode
            if !sight.isLink, !new.isLink, isRunNew { mode = isRun ? mode | ((mode & 0o444) >> 2) : mode & ~0o111 }
            if current == new || (old == new && last == nil && !sight.isLink) {
                if mode != sight.print.mode { moves.append(Move(path: change.path, before: sight, source: project.top + "/" + change.path, mode: mode)) }
            } else if current == old || current == then {
                moves.append(Move(path: change.path, before: sight, source: copy.top + "/" + change.path, mode: new.isLink || sight.isLink ? nil : mode))
            } else if then == nil {
                blocked.append(.init(path: change.path, why: .exists))
            } else if !new.isLink, !current.isLink, then?.isLink == false {
                toJoin.append(Both(change: change, sight: sight, last: last, mode: mode, isDone: isDone))
            } else if isDone {
                left.append(change.path)
            } else {
                blocked.append(.init(path: change.path, why: .changedToo))
            }
        }
        if !toJoin.isEmpty { try await join(toJoin, from: copy, into: project) }
        if !copy.unfiltered.isEmpty { try await filter(changes, of: shot) }
        moves.sort { $0.path < $1.path }
        blocked.sort { $0.path < $1.path }
        left.sort()
    }

    private static func content(_ mode: String, _ name: String) -> Content? { mode == "000000" ? nil : Content(isLink: mode == "120000", name: name) }

    /// Two names of one file, which differ only in capitals or in how a letter and its mark are written, as they can on most Macs' disks.
    static func isSame(_ a: String, _ b: String, in root: String) -> Bool {
        var x = stat(), y = stat()
        return a.bytes != b.bytes && a.compare(b, options: .caseInsensitive) == .orderedSame && lstat(root + "/" + a, &x) == 0 && lstat(root + "/" + b, &y) == 0 && x.st_ino == y.st_ino && x.st_dev == y.st_dev
    }

    /// Whether a file has a place once others are gone: a file that became a folder, or a folder that became a file.
    static func isFree(_ path: String, in root: String, without going: Set<String>) -> Bool {
        guard let part = Disk.obstacle(to: path, in: root) else { return true }
        return part == path ? files(in: root + "/" + path, path).allSatisfy(going.contains) : going.contains(part)
    }

    /// Everything in a folder that isn't a folder itself, and folders that are empty.
    private static func files(in folder: String, _ name: String) -> [String] {
        let names = Disk.contents(folder)
        return names.isEmpty ? [name] : names.flatMap { Disk.look(folder + "/" + $0) == .folder ? files(in: folder + "/" + $0, name + "/" + $0) : [name + "/" + $0] }
    }

    /// What git calls the content of the project's files as they are on the disk, through the project's own
    /// filters and line ends. An index of its own is used, never the person's.
    private static func contents(_ paths: [String], of changes: [TreeDiff.Entry], in project: GitPlace, scratch: String) async throws -> [Data: Content] {
        guard !paths.isEmpty else { return [:] }
        var git = project.git.at(project.top)
        git.environment["GIT_INDEX_FILE"] = scratch + "/index"
        git.settings.append(("core.splitIndex", "false"))
        git.separate(project.objects, in: scratch)
        let wanted = Set(paths.map(\.bytes))
        // The version it began from first: git goes by it for line ends.
        let old = changes.filter { $0.oldMode != "000000" && wanted.contains($0.path.bytes) }.map { "\($0.oldMode) \($0.old)\t\($0.path)" }
        if !old.isEmpty { try await git.tell(["update-index", "-z", "--index-info"], input: ProjectGit.list(old)) }
        try await git.tell(["update-index", "--add", "--remove", "--replace", "-z", "--stdin"], input: ProjectGit.list(paths), timeout: 600)
        var found: [Data: Content] = [:]
        for line in try ProjectGit.names(try await git.tell(["ls-files", "--stage", "-z"])) {
            let parts = line.split(separator: "\t", maxSplits: 1), about = parts[0].split(separator: " ")
            if parts.count == 2, about.count == 3 { found[String(parts[1]).bytes] = Content(isLink: about[0] == "120000", name: String(about[1])) }
        }
        return found
    }

    /// Both changed it: the two are joined as git joins branches, when they're text and in different places of it.
    private mutating func join(_ files: [Both], from copy: GitPlace, into project: GitPlace) async throws {
        let git = project.git.at(project.top)
        // How the person wants files joined, or not, and files that aren't on the disk as git has them.
        let said = try ProjectGit.names(try await git.tell(["check-attr", "-z", "--stdin", "merge", "filter"], input: ProjectGit.list(files.map(\.change.path))))
        var special = Set<Data>()
        for n in stride(from: 0, to: said.count - 2, by: 3) where !(["unspecified", "set"] + (said[n + 1] == "merge" ? ["text", "union"] : ["unset"])).contains(said[n + 2]) { special.insert(said[n].bytes) }
        // The versions they began from, written the way the project's files are: the copy's beginning, and what was brought last.
        let plain = files.filter { !special.contains($0.change.path.bytes) }
        let starts = try await lay(plain.filter { $0.change.oldMode.hasPrefix("100") }.map { ($0.change.oldMode, $0.change.old, $0.change.path) }, "start", git)
        var both = git
        both.alsoRead(LastKept.objects(copy))
        let lasts = try await lay(plain.compactMap { file in file.last.map { ($0.mode, $0.name, $0.path) } }, "last", both)

        for file in files {
            let path = file.change.path, mine = project.top + "/" + path, theirs = copy.top + "/" + path
            let start = starts[path.bytes], last = lasts[path.bytes]
            let result = special.contains(path.bytes) || (file.last != nil && last == nil) ? nil : try await merged(mine, start: start, last: last, theirs, isDone: file.isDone, git)
            if let result {
                let isNews = try Disk.digest(result, isLink: false) != file.sight.digest
                if isNews || file.mode != file.sight.print.mode { moves.append(Move(path: path, before: file.sight, source: result, mode: file.mode, isJoined: isNews)) }
            } else if file.isDone {
                left.append(path)
            } else {
                blocked.append(.init(path: path, why: .changedToo))
            }
        }
    }

    /// The person's file with the agent's changes in it. nil when they're in the same lines, or it isn't text.
    private func merged(_ mine: String, start: String?, last: String?, _ theirs: String, isDone: Bool, _ git: ProjectGit) async throws -> String? {
        func merge(_ base: String, _ theirs: String, _ options: [String] = []) async throws -> String? {
            let out = scratch.path + "/joined-" + UUID().uuidString
            try Disk.copy(mine, to: out)
            chmod(out, 0o600)
            return try await git.ask(["merge-file", "--quiet"] + options + [out, base, theirs]).code == 0 ? out : nil
        }
        if let last {
            // Everything that was brought is still there, but for lines the person has written over since: they went on
            // from it. If not, it's another branch or was taken out, and the copy's beginning is what the two share.
            var isOnward = start == nil
            if let start, let whole = try await merge(start, last, ["--ours"]) { isOnward = try Disk.digest(whole, isLink: false) == Disk.digest(mine, isLink: false) }
            if isOnward, !isDone { return try await merge(last, theirs) }
        }
        guard let start else { return nil }
        return try await merge(start, theirs)
    }

    /// Writes versions git has into a folder, as they'd be in the project, and says where. Those it doesn't have any more are left out.
    private func lay(_ versions: [(mode: String, name: String, path: String)], _ folder: String, _ git: ProjectGit) async throws -> [Data: String] {
        guard !versions.isEmpty else { return [:] }
        var git = git
        git.environment["GIT_INDEX_FILE"] = scratch.path + "/" + folder + "-index"
        git.settings.append(("core.splitIndex", "false"))
        let known = String(decoding: try await git.tell(["cat-file", "--batch-check=%(objecttype)"], input: Data(versions.map { $0.name + "\n" }.joined().utf8)), as: UTF8.self).split(separator: "\n")
        let there = zip(versions, known).filter { $1 == "blob" }.map(\.0)
        try await git.tell(["update-index", "-z", "--index-info"], input: ProjectGit.list(there.map { "\($0.mode) \($0.name)\t\($0.path)" }))
        let root = scratch.path + "/" + folder + "/"
        try await git.tell(["checkout-index", "-z", "--stdin", "--prefix=" + root], input: ProjectGit.list(there.map(\.path)), timeout: 600)
        return Dictionary(there.map { ($0.path.bytes, root + $0.path) }) { $1 }
    }

    /// Files that go through a filter of the project's own are in the copy as git keeps them, so they go through it on their way.
    private mutating func filter(_ changes: [TreeDiff.Entry], of shot: Snapshot) async throws {
        let brought = Set(moves.filter { $0.source?.isInside(shot.place.top) ?? false }.map(\.path.bytes)), files = changes.filter { $0.newMode.hasPrefix("100") && brought.contains($0.path.bytes) }
        guard !files.isEmpty else { return }
        let said = try ProjectGit.names(try await shot.git.tell(["check-attr", "-z", "--stdin", "filter"], input: ProjectGit.list(files.map(\.path))))
        let through = Set(stride(from: 0, to: said.count - 2, by: 3).filter { shot.place.unfiltered.contains(said[$0 + 2]) }.map { said[$0].bytes })
        var git = shot.git
        git.settings.removeAll { $0.0.hasPrefix("filter.") }
        let laid = try await lay(files.filter { through.contains($0.path.bytes) }.map { ($0.newMode, $0.new, $0.path) }, "filtered", git)
        for n in moves.indices { if let source = laid[moves[n].path.bytes] { moves[n].source = source } }
    }
}
