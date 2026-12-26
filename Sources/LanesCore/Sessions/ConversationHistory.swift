import Foundation

/// Every conversation Claude Code has saved for an account, whoever started it (Lanes, Terminal, the
/// Claude app): its name, its folder and when it was last used. Read from the start and end of each
/// file only, and kept, so looking again is quick (PLAN.md §4.9: the format isn't documented).
public struct ConversationHistory: Equatable, Sendable {
    public struct Entry: Equatable, Identifiable, Sendable {
        /// Claude Code's conversation id.
        public let id: String
        public var title: String
        /// The folder it worked in.
        public var folder: String
        public var lastUsed: Date
        public var size: Int

        public init(id: String, title: String, folder: String, lastUsed: Date, size: Int) {
            (self.id, self.title, self.folder, self.lastUsed, self.size) = (id, title, folder, lastUsed, size)
        }
    }

    public private(set) var entries: [String: Entry] = [:]
    /// Files looked at that aren't conversations to show (runs by a script, or nothing said), by date.
    private var skipped: [String: Date] = [:]

    public init() {}

    /// Newest first.
    public var newestFirst: [Entry] { entries.values.sorted { $0.lastUsed > $1.lastUsed } }

    /// Looks through `<config>/projects`; only files that changed are read again.
    public func updated(configFolder: URL) -> ConversationHistory {
        let fm = FileManager.default
        let projects = configFolder.appendingPathComponent("projects", isDirectory: true)
        var next = ConversationHistory()
        for folder in (try? fm.contentsOfDirectory(atPath: projects.path)) ?? [] {
            let dir = projects.appendingPathComponent(folder, isDirectory: true)
            for name in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] where name.hasSuffix(".jsonl") {
                let id = String(name.dropLast(6))
                // Conversations are named by their id; anything else there is a helper's log.
                guard UUID(uuidString: id) != nil else { continue }
                let file = dir.appendingPathComponent(name)
                var info = stat()
                guard stat(file.path, &info) == 0, info.st_size > 0 else { continue }
                let date = Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec))
                if let known = entries[id], known.lastUsed == date, known.size == Int(info.st_size) { next.entries[id] = known; continue }
                if skipped[id] == date { next.skipped[id] = date; continue }
                if let entry = Self.read(file, id: id, date: date, size: Int(info.st_size)) { next.entries[id] = entry } else { next.skipped[id] = date }
            }
        }
        return next
    }

    static let edge = 192 * 1024

    static func read(_ file: URL, id: String, date: Date, size: Int) -> Entry? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: edge)) ?? Data()
        var tail = Data()
        if size > edge, (try? handle.seek(toOffset: UInt64(max(edge, size - edge)))) != nil { tail = (try? handle.read(upToCount: edge)) ?? Data() }
        var folder: String?, custom: String?, ai: String?, said: String?
        for part in [head, tail] {
            for line in part.split(separator: 0x0A) {
                // Cheap looks first: most lines are long and say nothing about these.
                let isTitle = line.range(of: titleMark) != nil
                guard isTitle || folder == nil || said == nil,
                      let o = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
                switch o["type"] as? String {
                case "custom-title": custom = clean(o["customTitle"]) ?? custom
                case "ai-title": ai = clean(o["aiTitle"]) ?? ai
                case "user", "assistant", "attachment", "system":
                    if folder == nil { folder = o["cwd"] as? String }
                    // Started by a script (`claude -p`, the SDK), not a conversation a person had.
                    if let how = o["entrypoint"] as? String, how.hasPrefix("sdk") { return nil }
                    if said == nil, o["type"] as? String == "user", o["isMeta"] as? Bool != true, o["isSidechain"] as? Bool != true,
                       let message = o["message"] as? [String: Any] {
                        let text = message["content"] as? String
                            ?? (message["content"] as? [[String: Any]])?.first { $0["type"] as? String == "text" }?["text"] as? String
                        if let text = text.map({ ChatTranscript.tidy(Handover.words(in: $0)) }), !text.isEmpty, !text.hasPrefix("<"), !text.hasPrefix("[Request") { said = clean(text) }
                    }
                default: break
                }
            }
        }
        guard let folder, let title = custom ?? ai ?? said else { return nil }
        return Entry(id: id, title: title, folder: folder, lastUsed: date, size: size)
    }

    private static let titleMark = Data("-title\"".utf8)

    private static func clean(_ value: Any?) -> String? {
        guard let text = (value as? String)?.split(whereSeparator: \.isNewline).first?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return nil }
        return String(text.prefix(120))
    }
}

/// How long Claude Code keeps conversations (`cleanupPeriodDays`, documented; 30 days unless set).
public enum Retention {
    public static let claudeDefault = 30
    public static let choices = [30, 90, 365]

    /// What the account's own settings say, if they say.
    public static func ownSetting(accountFolder: URL) -> Int? {
        let object = try? SettingsSync.readObject(accountFolder.appendingPathComponent("settings.json"))
        return (object?["cleanupPeriodDays"] as? NSNumber)?.intValue
    }

    /// Whole days until a conversation last used on `date` is deleted; 0 when it's due.
    public static func daysLeft(lastUsed date: Date, keepDays: Int, now: Date = Date()) -> Int {
        max(0, Int((date.addingTimeInterval(Double(keepDays) * 86_400).timeIntervalSince(now) / 86_400).rounded(.down)))
    }
}

/// Which quiet conversations Lanes can put to sleep: end their program, keep their place, and
/// continue them when they're opened.
public enum Sleep {
    public struct Candidate: Sendable {
        public var id: UUID
        /// Doing nothing and waiting for nothing.
        public var quiet: Bool
        /// On screen, or kept awake by the person.
        public var held: Bool
        /// It has something saved to continue from.
        public var saved: Bool
        /// Claude left something running in the background (a server, a watcher), which sleep would end.
        public var hasBackgroundWork: Bool
        public var lastActive: Date

        public init(id: UUID, quiet: Bool, held: Bool, saved: Bool, hasBackgroundWork: Bool, lastActive: Date) {
            self.id = id
            self.quiet = quiet
            self.held = held
            self.saved = saved
            self.hasBackgroundWork = hasBackgroundWork
            self.lastActive = lastActive
        }
    }

    public static func due(_ candidates: [Candidate], afterHours: Double, now: Date = Date()) -> [UUID] {
        guard afterHours > 0 else { return [] }
        return candidates.filter {
            $0.quiet && !$0.held && $0.saved && !$0.hasBackgroundWork && now.timeIntervalSince($0.lastActive) >= afterHours * 3600
        }.map(\.id)
    }
}
