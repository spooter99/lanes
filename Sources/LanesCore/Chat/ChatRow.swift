import Foundation

/// A step as its row says it: "**Edit** ⟦src/cart.ts⟧", or only "Run the cart tests".
public struct StepLine: Equatable, Sendable {
    public var verb: String
    /// A file, command or address, shown in a small box of its own.
    public var chip: String?
    public var words: String
}

extension ToolCall {
    /// What its row says, with files named from the session's folder.
    public func line(in folder: String?, home: String? = nil) -> StepLine {
        StepLine(verb: kind == .read && picture != nil ? "Looked at" : verb, chip: path.map { ShortPath.short($0, in: folder, home: home) } ?? chip, words: verb.isEmpty && words.isEmpty ? title : LeadTools.words(self) ?? words)
    }

    /// Its row while it's under way.
    public var lineUnderWay: StepLine { StepLine(verb: "", chip: nil, words: doing) }

    /// The same while it's under way: "Editing cart.ts", "Run the cart tests".
    public var doing: String {
        let file = path.map { ($0 as NSString).lastPathComponent }
        switch kind {
        case .edit: return file.map { "Editing \($0)" } ?? "Editing a file"
        case .write: return file.map { "Writing \($0)" } ?? "Writing a file"
        case .read: return file.map { "Reading \($0)" } ?? "Reading a file"
        case .command: return verb.isEmpty ? title : "Running \(chip ?? "a command")"
        case .search: return "Searching the project"
        case .web: return verb.isEmpty ? "Searching the web" : "Reading \(chip ?? "a web page")"
        case .artifact: return "Making a page"
        case .todos: return "Updating to-dos"
        case .question: return "Asking you something"
        case .plan: return "Writing a plan"
        case .sent: return "Sending you a file"
        case .helper, .workflow, .other, .own: return LeadTools.doing(self) ?? title
        }
    }
}

/// File paths as people say them: from the project's folder, or from home.
public enum ShortPath {
    public static func short(_ path: String, in folder: String?, home: String? = nil) -> String {
        let path = plain(path)
        guard path.hasPrefix("/") else { return path }
        if let folder = folder.map(plain), folder.count > 1 {
            if path == folder { return (path as NSString).lastPathComponent }
            if path.hasPrefix(folder + "/") {
                let rest = String(path.dropFirst(folder.count + 1))
                // A separate copy of the project (a worktree) reads as the project itself.
                let parts = rest.split(separator: "/")
                return parts.count > 3 && parts[0] == ".claude" && parts[1] == "worktrees" ? parts.dropFirst(3).joined(separator: "/") : rest
            }
        }
        let home = plain(home ?? NSHomeDirectory())
        let away = path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
        let parts = away.split(separator: "/")
        return parts.count > 4 ? "…/" + parts.suffix(2).joined(separator: "/") : away
    }

    /// The Mac has two names for its temporary folders; Claude Code uses the longer one.
    private static func plain(_ path: String) -> String {
        var path = path
        for real in ["/private/var/", "/private/tmp/"] where path.hasPrefix(real) { path = String(path.dropFirst("/private".count)) }
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return path
    }
}

/// The person's message, split into their words and the files they added to it, which the writing
/// box puts in as `@/path`.
public struct AttachedFiles: Equatable, Sendable {
    public var words: String
    public var files: [String]
    /// The agent that leads the project wrote it (`LeadWords`), not the person.
    public var isLeads = false

    private static let mention = try! NSRegularExpression(pattern: #"(?<!\S)@(?:"(/[^"\n]+)"|(/[^\s"]+))"#)

    public init(_ text: String) {
        words = text
        files = []
        if let said = LeadWords.read(text) { (words, isLeads) = (said, true); return }
        guard text.contains("@/") || text.contains("@\"/") else { return }
        let whole = text as NSString
        for match in Self.mention.matches(in: text, range: NSRange(location: 0, length: whole.length)).reversed() {
            let range = match.range(at: 1).location == NSNotFound ? match.range(at: 2) : match.range(at: 1)
            files.insert(whole.substring(with: range), at: 0)
            words = (words as NSString).replacingCharacters(in: match.range, with: "")
        }
        words = words.replacingOccurrences(of: #"[ \t]{2,}"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #" +\n"#, with: "\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// An entry in its place in the conversation: how it sits under the one before it, and, on the
/// last of a turn, what the turn came to.
public struct ChatRow: Identifiable, Equatable, Sendable {
    public enum Gap: Equatable, Sendable { case first, within, afterPerson, afterCommand, afterNews, turn }

    /// Claude's finished turn: its last words, when, and how long it took.
    public struct TurnEnd: Equatable, Sendable {
        public let textId: String
        public let text: String
        public let date: Date?
        public let seconds: Int?
    }

    public let entry: ChatEntry
    public let gap: Gap
    public let end: TurnEnd?
    public var id: String { entry.id }

    /// `working`: Claude is still on the last turn.
    public static func rows(_ entries: ArraySlice<ChatEntry>, working: Bool) -> [ChatRow] {
        var out: [ChatRow] = []
        out.reserveCapacity(entries.count)
        var asked: Date?
        var last: ChatItem?
        for index in entries.indices {
            let entry = entries[index], previous = index > entries.startIndex ? entries[index - 1] : nil
            if entry.opensTurn {
                if case .message(let item) = entry { asked = item.date }
                last = nil
            } else if case .message(let item) = entry, case .text = item.body {
                last = item
            }
            var end: TurnEnd?
            let isLast = index == entries.index(before: entries.endIndex)
            if isLast ? !working : entries[index + 1].opensTurn, !entry.opensTurn, let last, case .text(let text) = last.body {
                let seconds = asked.flatMap { from in last.date.map { Int($0.timeIntervalSince(from).rounded()) } }
                end = TurnEnd(textId: last.id, text: text, date: last.date, seconds: seconds.flatMap { $0 > 0 ? $0 : nil })
            }
            let gap: Gap = previous == nil ? .first : entry.opensTurn ? (previous!.opensTurn ? .within : .turn) : previous!.isMessage ? .afterPerson : previous!.isNews ? .afterNews : previous!.opensTurn ? .afterCommand : .within
            out.append(ChatRow(entry: entry, gap: gap, end: end))
        }
        return out
    }
}

extension ChatEntry {
    /// The person's own: a message, or a command they ran.
    public var isPersons: Bool {
        guard case .message(let item) = self else { return false }
        switch item.body { case .user, .command: return true; default: return false }
    }

    /// What its agent works on next begins here: the person's own, or news that Lanes told it.
    public var opensTurn: Bool { isNews || isPersons }

    /// News of a project's chats, which Lanes told its agent.
    public var isNews: Bool {
        if case .message(let item) = self, case .note(.report) = item.body { return true }
        return false
    }

    /// Something the person wrote, not a command.
    public var isMessage: Bool {
        if case .message(let item) = self, case .user = item.body { return true }
        return false
    }

    /// The steps that get a row. Claude thinks between most of them, so only a long think is one;
    /// its to-dos have a list of their own, and its housekeeping is its own business. Verbose leaves nothing out.
    public static func shownSteps(_ items: [ChatItem], _ detail: Preferences.ChatDetail = .normal) -> [ChatItem] {
        items.filter {
            switch $0.body {
            case .tool(let call): return !call.isQuiet || detail == .verbose
            case .thinking(let seconds): return (seconds ?? 0) >= (detail == .verbose ? 1 : longThink)
            default: return false
            }
        }
    }
    static let longThink = 20

    /// What Claude is on now, for when the steps themselves are folded away.
    public static func doing(_ entries: ArraySlice<ChatEntry>) -> String? {
        guard case .steps(_, let items)? = entries.last else { return nil }
        let running = items.compactMap { if case .tool(let call) = $0.body, call.state == .running { call } else { nil } }
        return running.count > 1 ? "\(running.count) things at once" : running.first?.doing
    }

    /// How many of a run of steps wait behind one line: all of them in a summary, the first of a long
    /// run usually ("12 earlier steps": hiding one or two isn't worth a line), none when everything shows.
    public static func earlierSteps(_ count: Int, _ detail: Preferences.ChatDetail = .normal) -> Int {
        switch detail {
        case .summary: count
        case .normal: count > 8 ? count - 5 : 0
        case .verbose: 0
        }
    }
}

/// "2m 14s", "45s", "1h 3m".
public enum ShortDuration {
    public static func words(_ seconds: Int) -> String {
        let s = max(0, seconds)
        if s < 60 { return "\(s)s" }
        if s < 3600 { return s % 60 == 0 ? "\(s / 60)m" : "\(s / 60)m \(s % 60)s" }
        return s / 60 % 60 == 0 ? "\(s / 3600)h" : "\(s / 3600)h \(s / 60 % 60)m"
    }
}
