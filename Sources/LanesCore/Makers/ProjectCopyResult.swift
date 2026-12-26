import Foundation

extension ProjectCopy {
    /// What an agent made of its copy, compared with where it started: committed or not, new files too.
    public struct Outcome: Equatable, Sendable {
        public struct File: Equatable, Identifiable, Sendable {
            public enum What: Equatable, Sendable { case made, changed, deleted, renamed(from: String) }
            /// Under the top of the project.
            public let path: String
            public let what: What
            public let added: Int, removed: Int
            /// Not text: there are no lines to show.
            public let isBinary: Bool
            /// The lines, with the file's whole path in the copy. None for a file that isn't text, and for one so long that only its counts are here.
            public let change: FileChange
            public var id: String { path }
        }
        public let files: [File]
        /// Commits made in the copy.
        public let commits: Int
        /// There are changes that aren't in a commit.
        public let hasUncommitted: Bool
        /// "A rebase" the agent hasn't finished.
        public let underWay: String?
        /// What was changed and can't be brought over.
        public let leftOut: [Loss]
        /// All of it is what was last brought into the project.
        public var isKept = false
        /// The project has these files as they are here, however they got there: with a pull request, or by hand.
        public var isThere = false
        /// Files and folders ("node_modules/") that git ignores and that didn't come along when the copy was made. Build
        /// output, mostly, but a report the agent was asked for can be among them: they aren't brought over, and go with the copy.
        public var ignored: [String] = []

        /// Of those, what isn't just made again by a tool.
        public var made: [String] { ignored.filter { !ToolOutput.isIn($0) } }

        public var isEmpty: Bool { files.isEmpty }
        /// All of the work is in commits.
        public var isCommitted: Bool { commits > 0 && !hasUncommitted }
        public var changes: [FileChange] { files.map(\.change) }
        public var added: Int { files.reduce(0) { $0 + $1.added } }
        public var removed: Int { files.reduce(0) { $0 + $1.removed } }
    }

    /// What changed in the copy since it began. It can be asked while the agent works.
    public static func result(of copy: ProjectCopy, environment: [String: String] = ProcessInfo.processInfo.environment) async throws -> Outcome {
        let place = try await copy.place(environment), shot: Snapshot
        // A file that goes while git reads it stops git. The agent is at work: once more, then.
        do { shot = try await Snapshot(of: place) } catch {
            try await Task.sleep(nanoseconds: 300_000_000)
            shot = try await Snapshot(of: place)
        }
        let list = ["diff-tree", "-r", "-M", "-z", "--no-ext-diff", "--no-textconv"]
        // More than this is nobody's to read. git still counts the lines.
        let most = 48 << 20
        async let counted = shot.git.tell(list + ["--raw", "--numstat", copy.start, shot.tree])
        async let written = shot.git.tell(list + ["-p", copy.start, shot.tree], max: most)
        async let commits = shot.git.line(["rev-list", "--count", copy.start + "..HEAD"])
        async let passedOver = shot.passedOver()
        async let isThere = copy.isThere(shot)
        let patch = try await written
        let files = try TreeDiff.files(try await counted, patch: patch, isCut: patch.count >= most, in: place.top)
        return Outcome(files: files, commits: Int(try await commits) ?? 0, hasUncommitted: try await shot.git.line(["rev-parse", "HEAD^{tree}"]) != shot.tree,
                       underWay: place.underWay, leftOut: try await shot.leftOut(), isKept: CopyRecord.load(place.own)?.kept == shot.tree, isThere: try await isThere, ignored: try await passedOver)
    }

    /// Whether the project has everything that was changed in the copy, just as it is here.
    func isThere(_ shot: Snapshot) async throws -> Bool {
        let entries = TreeDiff.entries(try ProjectGit.names(try await shot.git.tell(["diff-tree", "-r", "-z", "--raw", "--no-renames", start, shot.tree]))[...]).entries
        guard !entries.isEmpty, entries.count < 2_000 else { return false }
        return entries.allSatisfy { entry in
            let here = shot.place.top + "/" + entry.path, there = project + "/" + entry.path
            switch (Disk.look(here), Disk.look(there)) {
            case (.nothing, .nothing): return true
            case (.file(let mine), .file(let theirs)): return mine.size == theirs.size && mine.isExecutable == theirs.isExecutable && FileManager.default.contentsEqual(atPath: here, andPath: there)
            case (.link, .link): return (try? FileManager.default.destinationOfSymbolicLink(atPath: here)) == (try? FileManager.default.destinationOfSymbolicLink(atPath: there))
            default: return false
            }
        }
    }

    /// Where the copy is, when it's still one, and whole.
    func place(_ environment: [String: String]) async throws -> GitPlace {
        guard case .folder = Disk.look(root) else { throw Problem.cannot("The copy “\(name)” isn't there any more.") }
        let git = try await ProjectGit.find(environment, in: root)
        var found = try? await GitPlace.at(root, git: git)
        // A Mac that's very busy can fail to start git: that's no reason to give a copy up.
        if found == nil { try await Task.sleep(nanoseconds: 300_000_000); found = try? await GitPlace.at(root, git: git) }
        guard let place = found, place.isLinked, place.top == GitPlace.real(root) else { throw Problem.cannot("Git doesn't know the copy “\(name)” any more. Its files are in \(root).") }
        if CopyRecord.load(place.own)?.going != nil { throw Problem.cannot("The copy “\(name)” was being removed, and that stopped halfway. Remove it again.") }
        return try await place.quiet(filters: false)
    }
}

/// All of a checkout's files as they are now, as one git tree: also what isn't committed and what git doesn't know
/// yet, without what it ignores. The checkout, its index and the project's own objects aren't touched.
struct Snapshot: Sendable {
    let place: GitPlace
    /// git's name for all of the files together. The same files give the same name.
    let tree: String
    /// git, with the objects of this snapshot.
    let git: ProjectGit
    /// Folders in it that are git projects of their own, which git here doesn't look into.
    let projects: [String]
    /// Files `.worktreeinclude` brought along that were changed since.
    let ignored: [String]
    /// What was left out because a branch begins with this.
    private(set) var apart: [String] = []
    /// Files git doesn't know that were too large to take in.
    let large: [String]
    /// - Parameter keeping: writes what it finds among the project's own objects, so it can be found again.
    /// - Parameter beginning: a branch begins with it, and may be pushed one day. New files that may hold keys stay out, and so
    ///   do changes in files that go through a filter of the project's own: that doesn't run here, and can be what keeps them secret.
    /// - Parameter most: files git doesn't know that are larger are left out, and so are the largest when all of them come to more than four times that.
    init(of place: GitPlace, keeping: Bool = false, beginning: Bool = false, most: Int64 = .max) async throws {
        self.place = place
        let scratch = try Scratch(), index = scratch.path + "/index"
        var git = place.git.at(place.top)
        git.environment["GIT_INDEX_FILE"] = index
        git.settings += [("core.splitIndex", "false"), ("add.ignoreErrors", "false")]
        git.scratch = scratch
        if !keeping { git.separate(place.objects, in: scratch.path) }
        // A copy of the index knows which files are unchanged, by their dates, so only the others are read.
        if Disk.look(place.index) == .nothing { try await git.tell(["read-tree", "HEAD"]) } else { try Disk.copy(place.index, to: index) }
        // Files marked "leave this one alone" would be passed over, and their changes not seen: "h" and "s" for one
        // mark, "S" and "s" for the other. That one is also on files a partial checkout leaves out: those aren't there.
        let known = try ProjectGit.names(try await git.tell(["ls-files", "-v", "-z"])).map { (mark: $0.utf8.first ?? 0, path: $0.without(first: 2)) }
        let marked = known.filter { (97...122).contains($0.mark) }.map(\.path), skipped = known.filter { $0.mark | 32 == 115 && Disk.look(place.top + "/" + $0.path) != .nothing }.map(\.path)
        if !marked.isEmpty { try await git.tell(["update-index", "--no-assume-unchanged", "-z", "--stdin"], input: ProjectGit.list(marked)) }
        if !skipped.isEmpty { try await git.tell(["update-index", "--no-skip-worktree", "-z", "--stdin"], input: ProjectGit.list(skipped)) }
        try await git.tell(["add", "--update", "--sparse"], timeout: 600)
        let unknown = try ProjectGit.names(try await git.tell(["ls-files", "-z", "--others", "--exclude-standard"]))
        var new = unknown.filter { !$0.hasSuffix("/") }
        if beginning {
            apart = new.filter(ProjectCopy.mayHoldKeys)
            if !place.unfiltered.isEmpty {
                let changed = try ProjectGit.names(try await git.tell(["diff-index", "--cached", "-z", "--name-only", "--no-renames", "HEAD"])), asked = changed + new
                let said = asked.isEmpty ? [] : try ProjectGit.names(try await git.tell(["check-attr", "-z", "--stdin", "filter"], input: ProjectGit.list(asked)))
                let through = Set(stride(from: 0, to: said.count - 2, by: 3).filter { place.unfiltered.contains(said[$0 + 2]) }.map { said[$0].bytes })
                let back = changed.filter { through.contains($0.bytes) }
                if !back.isEmpty {
                    // As the last commit has them, or not at all.
                    var last: [Data: String] = [:]
                    for line in try ProjectGit.names(try await git.tell(["ls-tree", "-r", "-z", "HEAD"])) {
                        if let tab = line.utf8.firstIndex(of: 9) { last[Data(line.utf8[line.utf8.index(after: tab)...])] = line }
                    }
                    try await git.tell(["update-index", "-z", "--index-info"], input: ProjectGit.list(back.map { last[$0.bytes] ?? "0 \(String(repeating: "0", count: 40))\t\($0)" }))
                }
                apart += back + new.filter { through.contains($0.bytes) }
            }
            let out = Set(apart.map(\.bytes))
            new.removeAll { out.contains($0.bytes) }
            apart = Set(apart).sorted()
        }
        large = most < .max ? Self.large(new, in: place.top, most) : []
        if !large.isEmpty { let large = Set(large); new.removeAll(where: large.contains) }
        // Git on a Mac reads a name with its marks joined to their letters. When the project has it with the marks
        // apart, as other computers may write it, it takes the very same file for a new one.
        if new.contains(where: { !$0.utf8.allSatisfy { $0 < 128 } }) {
            let names = Set(known.map(\.path))
            new.removeAll { !$0.utf8.allSatisfy { $0 < 128 } && names.contains($0) }
        }
        if !new.isEmpty { try await git.tell(["update-index", "--add", "--remove", "--replace", "-z", "--stdin"], input: ProjectGit.list(new), timeout: 600) }
        tree = try await git.line(["write-tree"])
        projects = unknown.filter { $0.hasSuffix("/") }.map { String($0.dropLast()) }
        ignored = CopyRecord.load(place.own)?.brought.filter { was in
            switch Disk.look(place.top + "/" + was.path) {
            case .file(let now), .link(let now): now.size != was.size || now.changed != was.changed
            // Gone from the copy: the project's own is still there.
            default: false
            }
        }.map(\.path) ?? []
        self.git = git
    }

    private static func large(_ names: [String], in top: String, _ most: Int64) -> [String] {
        let sizes = names.compactMap { name -> (name: String, size: Int64)? in if case .file(let print) = Disk.look(top + "/" + name) { (name, print.size) } else { nil } }.sorted { $0.size > $1.size }
        var whole = sizes.reduce(0) { $0 + $1.size }
        return sizes.prefix { one in
            guard one.size > most || whole > most * 4 else { return false }
            whole -= one.size
            return true
        }.map(\.name).sorted()
    }

    /// Files and folders ("node_modules/") that git ignores, but for those that came along when the copy was made.
    func passedOver() async throws -> [String] {
        let brought = CopyRecord.load(place.own)?.brought.map(\.path) ?? []
        return try ProjectGit.names(try await git.tell(["ls-files", "-z", "--others", "--ignored", "--exclude-standard", "--directory", "--no-empty-directory"]))
            .filter { name in !brought.contains { $0 == name || $0.utf8.starts(with: name.utf8) } }
    }

    /// Changes no commit and no snapshot has.
    func leftOut(also known: [String] = []) async throws -> [ProjectCopy.Loss] {
        var inside = known + projects.filter { !known.contains($0) }
        for path in try await place.submodules() where !Disk.contents(place.top + "/" + path).isEmpty && !inside.contains(path) {
            if try await hasWork(inside: path) { inside.append(path) }
        }
        return (inside.isEmpty ? [] : [.projects(inside)]) + (ignored.isEmpty ? [] : [.ignored(ignored)])
    }

    /// Whether a submodule that was filled in the copy has anything its own remote doesn't.
    private func hasWork(inside path: String) async throws -> Bool {
        guard let sub = try? await GitPlace.at(place.top + "/" + path, git: place.git).quiet(filters: false), sub.top == GitPlace.real(place.top + "/" + path) else { return true }
        guard let status = try? await sub.git.ask(["status", "--porcelain", "-z", "--ignore-submodules=none"]), status.code == 0, status.out.isEmpty, sub.underWay == nil,
              let own = try? await sub.git.ask(["rev-list", "--max-count=1", "HEAD", "--branches", "--not", "--remotes", "--tags"]), own.code == 0 else { return true }
        return !own.out.isEmpty
    }
}

extension ProjectGit {
    /// New objects go to a folder of their own, and the project's are only read.
    mutating func separate(_ objects: String, in folder: String) {
        try? FileManager.default.createDirectory(atPath: folder + "/objects", withIntermediateDirectories: true)
        environment["GIT_OBJECT_DIRECTORY"] = folder + "/objects"
        alsoRead(objects)
        settings += [("core.looseCompression", "0"), ("core.fsync", "none")]
    }

    /// Finds objects in this folder too.
    mutating func alsoRead(_ objects: String) {
        environment["GIT_ALTERNATE_OBJECT_DIRECTORIES"] = "\"" + objects.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}

extension GitPlace {
    /// The folders that are projects of their own (submodules).
    func submodules() async throws -> [String] {
        let staged = try await git.at(top).tell(["ls-files", "--stage", "-z"]), mark = Data("160000 ".utf8)
        return try staged.split(separator: 0).filter { $0.starts(with: mark) }.flatMap { try ProjectGit.names($0[(($0.firstIndex(of: 9) ?? $0.startIndex) + 1)...]) }
    }
}

/// Reading what `git diff-tree` says.
enum TreeDiff {
    struct Entry: Equatable {
        var path: String, from: String?, status: Character
        /// "100644", "100755", "120000" for a link, "160000" for a submodule, "000000" when it isn't there.
        var oldMode: String, newMode: String, old: String, new: String
    }

    /// `--raw -z`, and where it ends.
    static func entries(_ fields: ArraySlice<String>) -> (entries: [Entry], rest: ArraySlice<String>) {
        var found: [Entry] = [], rest = fields
        while let head = rest.first, head.hasPrefix(":") {
            let parts = head.dropFirst().split(separator: " ").map(String.init)
            guard parts.count == 5, let status = parts[4].first else { break }
            let isMoved = status == "R" || status == "C"
            guard rest.count > (isMoved ? 2 : 1) else { break }
            let first = rest[rest.startIndex + 1]
            found.append(Entry(path: isMoved ? rest[rest.startIndex + 2] : first, from: isMoved ? first : nil, status: status, oldMode: parts[0], newMode: parts[1], old: parts[2], new: parts[3]))
            rest = rest.dropFirst(isMoved ? 3 : 2)
        }
        return (found, rest)
    }

    /// `--raw --numstat -z`, with the lines of `-p`: its parts come in the same order.
    static func files(_ data: Data, patch: Data, isCut: Bool, in top: String) throws -> [ProjectCopy.Outcome.File] {
        // Renames leave an empty name in the counts, so empty ones have to stay.
        let fields = try data.split(separator: 0, omittingEmptySubsequences: false).map { try ProjectGit.names(Data($0)).first ?? "" }
        var (entries, counts) = entries(fields[...])
        var parts = sections(patch)[...]
        if isCut { parts = parts.dropLast() }
        return entries.map { entry in
            var numbers = counts.popFirst()?.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false).map(String.init) ?? []
            if entry.from != nil { counts = counts.dropFirst(2) }
            if numbers.count < 2 { numbers = ["0", "0"] }
            var lines: [FileChange.Line] = []
            if let part = parts.popFirst() {
                lines = self.lines(part)
                // A file that became a link, or the other way round, comes as two: one gone, one made.
                if entry.status == "T", let second = parts.popFirst() { lines += self.lines(second) }
            }
            let what: ProjectCopy.Outcome.File.What = entry.from.map { .renamed(from: $0) } ?? (entry.status == "A" ? .made : entry.status == "D" ? .deleted : .changed)
            return .init(path: entry.path, what: what, added: Int(numbers[0]) ?? 0, removed: Int(numbers[1]) ?? 0, isBinary: numbers[0] == "-",
                         change: FileChange(path: top + "/" + entry.path, isNew: entry.status == "A", lines: lines))
        }
    }

    /// The patch, file by file. A line of a file never begins with "diff": there's a sign before it.
    private static func sections(_ patch: Data) -> [Data] {
        let mark = Data("diff --git ".utf8)
        var starts: [Data.Index] = patch.starts(with: mark) ? [patch.startIndex] : [], from = patch.startIndex
        let inside = Data("\n".utf8) + mark
        while let found = patch.range(of: inside, in: from..<patch.endIndex) {
            starts.append(found.lowerBound + 1)
            from = found.lowerBound + 1
        }
        return starts.enumerated().map { patch[$1..<($0 + 1 < starts.count ? starts[$0 + 1] : patch.endIndex)] }
    }

    private static func lines(_ part: Data) -> [FileChange.Line] {
        var lines: [FileChange.Line] = [], old = 0, new = 0, isInside = false
        for line in part.split(separator: 10, omittingEmptySubsequences: false) {
            if line.starts(with: [0x40, 0x40, 0x20]) {
                // "@@ -12,3 +14,5 @@"
                let places = String(decoding: line, as: UTF8.self).split(separator: " ").dropFirst().prefix(2).map { abs(Int($0.split(separator: ",")[0]) ?? 1) }
                guard places.count == 2 else { continue }
                if isInside { lines.append(.init(.gap, "")) }
                (old, new, isInside) = (places[0], places[1], true)
                continue
            }
            guard isInside, let sign = line.first else { continue }
            // One line can be a whole program made small: enough to see what it is.
            let text = String(decoding: line.dropFirst().prefix(4_000), as: UTF8.self)
            switch sign {
            case 0x2B: lines.append(.init(.added, text, new)); new += 1
            case 0x2D: lines.append(.init(.removed, text, old)); old += 1
            case 0x20: lines.append(.init(.same, text, new)); old += 1; new += 1
            default: continue
            }
        }
        return lines
    }
}
