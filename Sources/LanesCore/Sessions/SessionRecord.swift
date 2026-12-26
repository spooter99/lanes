import Foundation

/// A session Lanes started, saved so it can be resumed after Lanes quits: a Claude Code
/// conversation, or a terminal in a folder.
public struct SessionRecord: Codable, Identifiable, Equatable, Sendable {
    /// What runs in it.
    public enum Kind: String, Codable, Sendable {
        /// Claude Code: a conversation.
        case claude
        /// The person's shell, in the session's folder and set up for its account, so `claude`
        /// there uses that account. Starting it again opens a new shell in the same folder.
        case terminal
    }

    public var id: UUID
    public var kind: Kind
    public var accountId: UUID
    public var name: String
    public var folder: String
    /// Claude Code's conversation id, for `claude --resume`. Empty for a terminal.
    public var conversationId: String
    public var remoteControl: Bool
    public var browserControl: Bool
    public var createdAt: Date
    public var lastStartedAt: Date
    /// True while it runs; still true after a quit or crash, so Lanes knows to offer a resume.
    public var running: Bool
    /// The claude.ai/code session id last seen (best effort).
    public var remoteSessionId: String?
    /// A name the person gave the conversation in Lanes.
    public var customTitle: String?
    /// The name Claude Code gave the conversation (its terminal title), kept for when it isn't running.
    public var autoTitle: String?
    /// Put to sleep by Lanes after being quiet for a while; opening it wakes it.
    public var asleep = false
    /// The person wants it kept running (to reach it from a phone, say).
    public var keepAwake = false
    /// Kept at the top of the sidebar.
    public var pinned = false
    /// Marked by the person to come back to, or finished unseen when Lanes quit. Opening it clears this.
    public var unread = false
    /// The conversation this one was branched off from, until Claude Code has saved it as its own.
    public var branchOf: String?
    /// Who has the conversation now.
    public var maker = Maker.claude
    /// The other makers' own ids for it, by maker: each carries on with its own when it's back.
    public var threads: [String: String] = [:]
    /// What the maker that has it now was set to. Claude Code keeps its own.
    public var model: String?
    public var effort: String?
    public var mode: String?
    /// When the maker that has it now took over; nil when it had it from the start.
    public var since: Date?
    /// Begun outside Lanes, and nothing was said to it from here yet: how recent what Lanes shows of it is.
    public var asOf: Date?
    /// It began with several agents at once: they share this.
    public var together: UUID?
    /// It may look around and answer, and change nothing.
    public var onlyLooks = false
    /// The conversation it was opened from, to help beside it.
    public var beside: UUID?

    /// Up to when it has been told about that one.
    public var heard: Date?
    /// The project it belongs to, and whether its work there is done.
    public var project: UUID?
    public var resolved = false
    /// The conversation where the person talks to that project.
    public var leads = false
    /// Its project gives each chat a copy of its own, and why this one works in the folder itself all the same.
    public var noCopy: ProjectCopy.WhyNot?

    /// Another maker has it, or had a part in it: Lanes keeps what was said (`ChatLog`).
    public var isShared: Bool { maker != .claude || !threads.isEmpty }
    /// Claude had it at some point, so it belongs to the account that did, and no other Claude account can take it.
    public var hasClaude: Bool { Maker(lane: accountId) == nil }

    /// What the sidebar calls it: the person's name for it, else Claude Code's, else the folder's
    /// (for a terminal, numbered when another of the account's terminals has that name).
    public var displayTitle: String {
        if let customTitle, !customTitle.isEmpty { return customTitle }
        if let autoTitle, !autoTitle.isEmpty { return autoTitle }
        return name
    }

    /// False for a conversation picked from Claude Code's list until Lanes learns its id, and
    /// for a terminal.
    public var hasConversation: Bool { !conversationId.isEmpty }

    public init(id: UUID = UUID(), kind: Kind = .claude, accountId: UUID, name: String, folder: String,
                conversationId: String, remoteControl: Bool, browserControl: Bool, createdAt: Date = Date(),
                lastStartedAt: Date = Date(), running: Bool = true, remoteSessionId: String? = nil) {
        self.id = id
        self.kind = kind
        self.accountId = accountId
        self.name = name
        self.folder = folder
        self.conversationId = conversationId
        self.remoteControl = remoteControl
        self.browserControl = browserControl
        self.createdAt = createdAt
        self.lastStartedAt = lastStartedAt
        self.running = running
        self.remoteSessionId = remoteSessionId
    }

    /// Records saved before Lanes had terminals have no `kind`: they're conversations. A kind
    /// this Lanes doesn't know (from a newer one) reads as a conversation too, rather than
    /// making the whole file unreadable.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        kind = (try? values.decodeIfPresent(Kind.self, forKey: .kind)) ?? .claude
        accountId = try values.decode(UUID.self, forKey: .accountId)
        name = try values.decode(String.self, forKey: .name)
        folder = try values.decode(String.self, forKey: .folder)
        conversationId = try values.decode(String.self, forKey: .conversationId)
        remoteControl = try values.decode(Bool.self, forKey: .remoteControl)
        browserControl = try values.decode(Bool.self, forKey: .browserControl)
        createdAt = try values.decode(Date.self, forKey: .createdAt)
        lastStartedAt = try values.decode(Date.self, forKey: .lastStartedAt)
        running = try values.decode(Bool.self, forKey: .running)
        remoteSessionId = try values.decodeIfPresent(String.self, forKey: .remoteSessionId)
        customTitle = try values.decodeIfPresent(String.self, forKey: .customTitle)
        autoTitle = try values.decodeIfPresent(String.self, forKey: .autoTitle)
        asleep = (try? values.decodeIfPresent(Bool.self, forKey: .asleep)) ?? false
        keepAwake = (try? values.decodeIfPresent(Bool.self, forKey: .keepAwake)) ?? false
        pinned = (try? values.decodeIfPresent(Bool.self, forKey: .pinned)) ?? false
        unread = (try? values.decodeIfPresent(Bool.self, forKey: .unread)) ?? false
        branchOf = (try? values.decodeIfPresent(String.self, forKey: .branchOf)) ?? nil
        maker = (try? values.decodeIfPresent(Maker.self, forKey: .maker)) ?? .claude
        threads = (try? values.decodeIfPresent([String: String].self, forKey: .threads)) ?? [:]
        model = (try? values.decodeIfPresent(String.self, forKey: .model)) ?? nil
        effort = (try? values.decodeIfPresent(String.self, forKey: .effort)) ?? nil
        mode = (try? values.decodeIfPresent(String.self, forKey: .mode)) ?? nil
        since = (try? values.decodeIfPresent(Date.self, forKey: .since)) ?? nil
        asOf = (try? values.decodeIfPresent(Date.self, forKey: .asOf)) ?? nil
        together = (try? values.decodeIfPresent(UUID.self, forKey: .together)) ?? nil
        onlyLooks = (try? values.decodeIfPresent(Bool.self, forKey: .onlyLooks)) ?? false
        beside = (try? values.decodeIfPresent(UUID.self, forKey: .beside)) ?? nil
        heard = (try? values.decodeIfPresent(Date.self, forKey: .heard)) ?? nil
        project = (try? values.decodeIfPresent(UUID.self, forKey: .project)) ?? nil
        resolved = (try? values.decodeIfPresent(Bool.self, forKey: .resolved)) ?? false
        leads = (try? values.decodeIfPresent(Bool.self, forKey: .leads)) ?? false
        noCopy = (try? values.decodeIfPresent(ProjectCopy.WhyNot.self, forKey: .noCopy)) ?? nil
    }
}

/// `sessions.json`: the list alone, as every Lanes so far can read it, so going back to 0.10 finds
/// every conversation there (it leaves out what it doesn't know, like pins). Once an older Lanes would
/// misread the list, it goes in an object with a version: `{"version": 3, "sessions": […]}`.
/// Previews of 0.11 saved it that way already, as version 2.
public struct SessionRegistry: Sendable {
    public static let currentVersion = 2
    public let file: URL
    /// Daily copies, to fall back on when the file can't be read.
    public let copies: SafetyCopies?

    public init(file: URL, copies: SafetyCopies? = nil) {
        self.file = file
        self.copies = copies
    }

    private struct Saved: Decodable {
        var sessions: [SessionRecord]
    }

    private enum Contents {
        case records([SessionRecord])
        case newer(Int)
    }

    private static func read(_ data: Data) -> Contents? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let list = try? decoder.decode([SessionRecord].self, from: data) { return .records(list) }
        // The number first: a newer file's sessions may not read at all.
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let version = object["version"] as? Int else { return nil }
        if version > currentVersion { return .newer(version) }
        return (try? decoder.decode(Saved.self, from: data)).map { .records($0.sessions) }
    }

    public func load() -> [SessionRecord] {
        loadOrSetAside().records
    }

    public struct Loaded: Sendable {
        public var records: [SessionRecord]
        /// Where a file Lanes couldn't read was moved (never deleted).
        public var setAside: URL?
        /// True when the file couldn't be read or moved aside: saving would write over it.
        public var readOnly: Bool
        /// The daily copy the records came from, when the file itself couldn't be read.
        public var restoredFrom: URL?
        /// The file is from a newer Lanes. It stays as it is.
        public var fromNewerLanes = false
    }

    /// Loads the records. A file that can't be read is moved aside, so the next save
    /// doesn't write over it. If it can't be moved either, `readOnly` says not to save.
    public func loadOrSetAside() -> Loaded {
        guard FileManager.default.fileExists(atPath: file.path) else { return Loaded(records: [], setAside: nil, readOnly: false) }
        if let data = try? Data(contentsOf: file) {
            switch Self.read(data) {
            case .records(let records)?: return Loaded(records: records, setAside: nil, readOnly: false)
            case .newer?: return Loaded(records: [], setAside: nil, readOnly: true, fromNewerLanes: true)
            case nil: break
            }
        }
        guard let kept = SetAside.move(file) else { return Loaded(records: [], setAside: nil, readOnly: true) }
        for copy in copies?.copies(of: file.lastPathComponent) ?? [] {
            guard let data = try? Data(contentsOf: copy), case .records(let records)? = Self.read(data) else { continue }
            return Loaded(records: records, setAside: kept, readOnly: false, restoredFrom: copy)
        }
        return Loaded(records: [], setAside: kept, readOnly: false)
    }

    public func save(_ records: [SessionRecord]) throws {
        try AppPaths.ensurePrivateDirectory(file.deletingLastPathComponent())
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try PrivateFile.write(try encoder.encode(records), to: file)
    }
}

/// Small, best-effort readers of Claude Code's own files (PLAN.md §4.9). Each has a
/// fallback, because these formats aren't documented and can change.
public enum ClaudeSessionFiles {
    /// The claude.ai/code session id (`session_…`) of a running session, from
    /// `<config>/sessions/<pid>.json`. Only that one field is read; the `.key` files
    /// next to it are never touched.
    public static func remoteSessionId(configFolder: URL, pid: Int32) -> String? {
        let file = configFolder.appendingPathComponent("sessions/\(pid).json")
        guard let data = try? Data(contentsOf: file),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = object["bridgeSessionId"] as? String, isRemoteSessionId(id) else { return nil }
        return id
    }

    /// True when Claude Code has saved a conversation under this id (`projects/<folder>/<id>.jsonl`).
    /// Only the file's name is checked, never its content. Used for a conversation picked from Claude
    /// Code's list: while the list is open, Claude Code already reports an id with nothing behind it.
    public static func hasTranscript(configFolder: URL, conversationId: String) -> Bool {
        guard !conversationId.isEmpty, !conversationId.contains("/"), conversationId != ".", conversationId != ".." else { return false }
        let projects = configFolder.appendingPathComponent("projects", isDirectory: true)
        guard let folders = try? FileManager.default.contentsOfDirectory(atPath: projects.path) else { return false }
        return folders.contains { folder in
            FileManager.default.fileExists(atPath: projects.appendingPathComponent(folder)
                .appendingPathComponent("\(conversationId).jsonl").path)
        }
    }

    /// How many conversations Claude Code has saved for a folder in one config folder
    /// (`projects/<folder key>/*.jsonl`; names only, never content). nil when Lanes can't tell
    /// which folder key Claude Code used.
    public static func conversationCount(configFolder: URL, projectFolder: URL) -> Int? {
        let projects = configFolder.appendingPathComponent("projects", isDirectory: true)
        guard let key = ProjectKey.folderName(for: ProjectKey.realPath(projectFolder), existingIn: projects) else { return nil }
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: projects.appendingPathComponent(key).path)) ?? []
        return entries.filter { $0.hasSuffix(".jsonl") }.count
    }

    public static func isRemoteSessionId(_ id: String) -> Bool {
        // Both forms are documented (cli-reference, `--cloud`).
        (id.hasPrefix("session_") || id.hasPrefix("cse_")) && (9...80).contains(id.count)
            && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }
    }

    /// The page for a Remote Control session; claude.ai/code when the id isn't known.
    public static func remoteURL(sessionId: String?) -> URL {
        if let sessionId, isRemoteSessionId(sessionId) {
            return URL(string: "https://claude.ai/code/\(sessionId)")!
        }
        return URL(string: "https://claude.ai/code")!
    }

    /// Finds a claude.ai/code session link in text Claude Code showed (its `/rc` link).
    public static func remoteSessionId(inLink link: String) -> String? {
        guard let url = URL(string: link), url.host == "claude.ai" else { return nil }
        let parts = url.path.split(separator: "/")
        guard parts.count >= 2, parts[0] == "code" else { return nil }
        let id = String(parts[1])
        return isRemoteSessionId(id) ? id : nil
    }
}
