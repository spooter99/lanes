import Foundation

/// Who takes a task, and how it's set. What isn't said is as that agent starts by itself.
public struct AgentPick: Codable, Hashable, Sendable {
    public var maker: Maker
    /// For Claude: whose. The others have one sign-in each.
    public var account: UUID?
    public var model: String?
    public var effort: String?
    /// The program's own word for how freely it acts; for Claude, the one `--permission-mode` takes.
    public var mode: String?

    public init(maker: Maker = .claude, account: UUID? = nil, model: String? = nil, effort: String? = nil, mode: String? = nil) {
        (self.maker, self.account, self.model, self.effort, self.mode) = (maker, account, model, effort, mode)
    }

    /// The same, as Claude Code's flags have it.
    public var claude: StartChoices {
        StartChoices(model: model.flatMap(StartChoices.Model.init), effort: effort.flatMap(StartChoices.Effort.init), mode: mode.flatMap(PermissionMode.from(flag:)))
    }

    /// The same agent with the same model, however it's set otherwise.
    public func isSame(as other: AgentPick) -> Bool { maker == other.maker && model == other.model }
}

/// One task that several agents were given at the same moment: who has it, how far each is, and which
/// result the person kept. Their conversations share its id (`SessionRecord.together`).
public struct TogetherRun: Codable, Equatable, Identifiable, Sendable {
    public enum Place: String, Codable, Sendable {
        /// Each in its own copy of the project, out of each other's way.
        case copies
        /// All in the folder itself.
        case folder
        /// In the folder, where they look and answer, and change nothing.
        case answers
    }

    /// How a seat's last turn ended.
    public enum End: Codable, Equatable, Sendable {
        case answered, interrupted
        /// It hit its limit, lost its connection, or something else in its program's words.
        case failed(String)
    }

    public struct Seat: Codable, Equatable, Identifiable, Sendable {
        /// Its conversation's.
        public var id: UUID
        public var pick: AgentPick
        /// The copy Lanes made for it.
        public var copy: ProjectCopy?
        /// Where Claude Code puts the one it makes itself.
        public var root: String?
        /// Why it never started.
        public var problem: String?
        /// At work, without the time it waited for the person: until now, and since when now.
        public var took: TimeInterval = 0
        public var since: Date?
        public var end: End?
        /// The person had its copy removed.
        public var isRemoved = false
        /// What it changed, when that was last looked at: enough for a list, without asking git again.
        public var sum: Sum?
        /// The chat whose copy its own began from.
        public var from: Origin?

        public init(id: UUID, pick: AgentPick, copy: ProjectCopy? = nil, root: String? = nil, problem: String? = nil, from: Origin? = nil) {
            (self.id, self.pick, self.copy, self.root, self.problem, self.from) = (id, pick, copy, root, problem, from)
        }

        public struct Sum: Codable, Equatable, Sendable {
            public var files: Int, added: Int, removed: Int
            /// What it made that git ignores, by name: that isn't among those, and stays in the copy. Only the first few.
            public var made: [String]?
            /// The project has all of it, though it wasn't brought in from here: with a pull request, or by hand.
            public var isThere: Bool?
            public init(files: Int, added: Int, removed: Int, made: [String]? = nil, isThere: Bool? = nil) { (self.files, self.added, self.removed, self.made, self.isThere) = (files, added, removed, made, isThere) }
            /// "3 files (+28 −9)".
            public var words: String {
                let lines = [added > 0 ? "+\(added)" : nil, removed > 0 ? "−\(removed)" : nil].compactMap { $0 }.joined(separator: " ")
                return (files == 1 ? "1 file" : "\(files) files") + (lines.isEmpty ? "" : " (\(lines))")
            }
        }

        public struct Origin: Codable, Equatable, Sendable {
            public var chat: UUID
            public var title: String
            /// The Claude account whose work is in it: no other one's goes on with that.
            public var account: UUID?
            /// Where that one's own copy began.
            public var start: String?
            /// That one's work is in the project by itself.
            public var isIn: Bool
            public init(chat: UUID, title: String, account: UUID? = nil, start: String? = nil, isIn: Bool = false) { (self.chat, self.title, self.account, self.start, self.isIn) = (chat, title, account, start, isIn) }
        }

        /// It has worked on the task, or does now.
        public var hasBegun: Bool { took > 0 || since != nil || end != nil }
        public var hasCopy: Bool { !isRemoved && (copy != nil || root != nil) }

        public mutating func begin(at now: Date = Date()) {
            guard since == nil else { return }
            (since, end) = (now, nil)
        }

        /// It waits for the person: that isn't time it took.
        public mutating func pause(at now: Date = Date()) {
            guard let since else { return }
            took += max(0, now.timeIntervalSince(since))
            self.since = nil
        }

        public mutating func finish(_ end: End, at now: Date = Date()) {
            pause(at: now)
            self.end = end
        }
    }

    /// The result that's in the project now, and what takes it out again.
    public struct Kept: Codable, Equatable, Sendable {
        public var seat: UUID
        /// The last time it was brought in, and the times before that, the first one first: each can be taken out by itself.
        public var what: ProjectCopy.Kept
        public var earlier: [ProjectCopy.Kept]?
        /// Its agent went on after that: there may be more to bring in.
        public var isBehind = false

        public init(seat: UUID, what: ProjectCopy.Kept) { (self.seat, self.what) = (seat, what) }

        public init?(seat: UUID, all: [ProjectCopy.Kept]) {
            guard let last = all.last else { return nil }
            (self.seat, what, earlier) = (seat, last, all.count > 1 ? Array(all.dropLast()) : nil)
        }

        public var all: [ProjectCopy.Kept] { (earlier ?? []) + [what] }
    }

    public var id: UUID
    /// In the person's own words, and the files that went with them.
    public var task: String
    public var files: [String]
    public var folder: String
    public var place: Place
    public var made: Date
    public var seats: [Seat]
    public var kept: Kept?
    /// Files that were in the way when a seat's result was to be kept, as the project had them when that seat was asked to sort it out.
    public var shown: [String: ProjectCopy.Seen]

    public init(id: UUID = UUID(), task: String, files: [String] = [], folder: String, place: Place, made: Date = Date(), seats: [Seat], kept: Kept? = nil, shown: [String: ProjectCopy.Seen] = [:]) {
        (self.id, self.task, self.files, self.folder, self.place, self.made, self.seats, self.kept, self.shown) = (id, task, files, folder, place, made, seats, kept, shown)
    }

    public subscript(seat id: UUID) -> Seat? {
        get { seats.first { $0.id == id } }
        set { if let newValue, let index = seats.firstIndex(where: { $0.id == id }) { seats[index] = newValue } }
    }

    /// This one still has to get its copy: it's made when it begins.
    public func needsCopy(_ id: UUID) -> Bool {
        self[seat: id].map { place == .copies && $0.copy == nil && $0.root == nil && $0.problem == nil && !$0.isRemoved } ?? false
    }

    /// What it changed is in the project, as far as it got.
    public func isIn(_ id: UUID) -> Bool { kept?.seat == id && kept?.isBehind == false || kept == nil && self[seat: id]?.sum?.isThere == true }

    /// Its copy has something that isn't in the project, and nobody else's was taken instead.
    public func hasWork(_ id: UUID) -> Bool {
        guard let seat = self[seat: id], seat.hasCopy, let sum = seat.sum else { return false }
        // It may have taken back all it did: that's news for the project too.
        if let kept { return kept.seat == id && kept.isBehind }
        return sum.files > 0 && sum.isThere != true
    }

    /// Lanes stopped while some were at it. Until they're heard of again, their time stands still.
    public mutating func wakeUp() { for index in seats.indices where seats[index].since != nil { seats[index].since = nil; seats[index].took = max(seats[index].took, 0.001) } }
}

/// What Lanes remembers of tasks given to agents: `together.json`.
public struct TogetherBook: Codable, Equatable, Sendable {
    /// The newest first.
    public var runs: [TogetherRun] = []
    /// By folder: who worked there last, as chosen on the start page.
    public var last: [String: Last] = [:]
    /// By maker: the commands its program has, as it last said.
    public var commands: [String: [MakerCommand]] = [:]
    /// Copies whose conversation was taken off the list. They're still on the disk.
    public var left: [Left] = []

    public struct Left: Codable, Equatable, Identifiable, Sendable {
        /// Its conversation's.
        public var id: UUID
        public var maker: Maker
        /// What its conversation was called, or was about.
        public var title: String
        public var folder: String
        public var copy: ProjectCopy?
        public var root: String?

        public init(_ seat: TogetherRun.Seat, title: String, folder: String) { (id, maker, self.title, self.folder, copy, root) = (seat.id, seat.pick.maker, title, folder, seat.copy, seat.root) }
    }

    public struct Last: Codable, Equatable, Sendable {
        /// One, or several at once.
        public var one: AgentPick?
        public var several: [AgentPick]
        public var at: Date

        public init(one: AgentPick? = nil, several: [AgentPick] = [], at: Date = Date()) { (self.one, self.several, self.at) = (one, several, at) }
    }

    public init() {}

    private enum CodingKeys: String, CodingKey { case runs, last, commands, left }

    /// One run a newer Lanes wrote in its own way doesn't take the others with it.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        runs = ((try? c.decode([Maybe<TogetherRun>].self, forKey: .runs)) ?? []).compactMap(\.value)
        last = ((try? c.decode([String: Maybe<Last>].self, forKey: .last)) ?? [:]).compactMapValues(\.value)
        commands = (try? c.decode([String: [MakerCommand]].self, forKey: .commands)) ?? [:]
        left = ((try? c.decode([Maybe<Left>].self, forKey: .left)) ?? []).compactMap(\.value)
    }

    private struct Maybe<Value: Decodable>: Decodable {
        let value: Value?
        init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
    }

    public static func load(_ file: URL) -> TogetherBook {
        guard let data = try? Data(contentsOf: file) else { return TogetherBook() }
        if let book = try? JSONDecoder().decode(TogetherBook.self, from: data) { return book }
        _ = SetAside.move(file)
        return TogetherBook()
    }

    public func save(to file: URL) throws {
        try AppPaths.ensurePrivateDirectory(file.deletingLastPathComponent())
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        try PrivateFile.write(encoder.encode(self), to: file)
    }

    /// Remembers a start for its folder. What was thought of one task (plan first, ask first) isn't for the next.
    public mutating func remember(_ picks: [AgentPick], in folder: String, at now: Date = Date()) {
        let plain = picks.map { var pick = $0; pick.mode = nil; return pick }
        var known = last[folder] ?? Last()
        if plain.count == 1 { known.one = plain[0] } else { known.several = plain }
        known.at = now
        last[folder] = known
        // Enough for the folders anyone goes back to.
        if last.count > 80, let oldest = last.min(by: { $0.value.at < $1.value.at }) { last[oldest.key] = nil }
    }
}

extension AppPaths {
    /// Tasks given to several agents at once (`TogetherBook`).
    public var togetherFile: URL { appSupport.appendingPathComponent("together.json") }
    /// Each one's results, written out for another agent to read.
    public var togetherDirectory: URL { appSupport.appendingPathComponent("together", isDirectory: true) }
}

/// The project a folder belongs to, when it's an agent's own copy: `…/shop/.claude/worktrees/fix-1a2b/web` is `…/shop/web`.
public enum CopyFolder {
    /// Where a file is now: one from a copy that's gone is in the project, if it was brought in.
    public static func found(_ path: String) -> String {
        guard path.contains("/.claude/worktrees/"), !FileManager.default.fileExists(atPath: path), case let there = project(of: path), FileManager.default.fileExists(atPath: there) else { return path }
        return there
    }

    public static func project(of folder: String) -> String {
        guard let mark = folder.range(of: "/.claude/worktrees/") else { return folder }
        let inside = folder[mark.upperBound...].split(separator: "/", omittingEmptySubsequences: true).dropFirst()
        return folder[..<mark.lowerBound] + inside.map { "/" + $0 }.joined()
    }
}
