import Foundation

/// Where one of a project's chats stands: the groups its Overview has.
public enum ChatStanding: Int, CaseIterable, Sendable {
    case waiting, working, ready, idle, done

    public var title: String {
        switch self {
        case .waiting: "Waiting on you"
        case .working: "Working"
        case .ready: "Ready to look at"
        case .idle: "Idle"
        case .done: "Done"
        }
    }

    /// What decides it.
    public struct Signs: Equatable, Sendable {
        /// It asked something, needs a permission or a sign-in, or ended on an error.
        public var needsYou: Bool
        public var working: Bool
        /// It finished and nobody has looked, or its pull request waits for a review.
        public var isNew: Bool
        /// Marked done.
        public var resolved: Bool
        /// Its copy has changes that aren't in the project yet.
        public var hasWork: Bool
        /// What it changed in its copy is in the project.
        public var isIn: Bool
        public var lastActive: Date

        public init(needsYou: Bool = false, working: Bool = false, isNew: Bool = false, resolved: Bool = false, hasWork: Bool = false, isIn: Bool = false, lastActive: Date = Date()) {
            (self.needsYou, self.working, self.isNew, self.resolved, self.hasWork, self.isIn, self.lastActive) = (needsYou, working, isNew, resolved, hasWork, isIn, lastActive)
        }
    }

    /// Quiet for this long counts as done.
    public static let quietIsDone: TimeInterval = 7 * 24 * 3600

    /// What goes on now comes before what was said about it: one marked done that asks something still asks.
    public static func of(_ signs: Signs, now: Date = Date()) -> ChatStanding {
        if signs.needsYou { return .waiting }
        if signs.working { return .working }
        if signs.resolved || signs.isIn { return .done }
        // Work nobody brought in is never done with by itself, however long ago it was.
        if signs.isNew || signs.hasWork { return .ready }
        return now.timeIntervalSince(signs.lastActive) > quietIsDone ? .done : .idle
    }

    /// The groups that have something in them, in order; each keeps the order its chats came in.
    public static func groups<Chat>(_ chats: [Chat], standing: (Chat) -> ChatStanding) -> [(standing: ChatStanding, chats: [Chat])] {
        let sorted = Dictionary(grouping: chats, by: standing)
        return allCases.compactMap { one in sorted[one].map { (one, $0) } }
    }
}

/// A chat in a few words, for a list: what it's on, what it last said, and what it changed.
public struct ChatGlance: Equatable, Sendable {
    /// What it does right now: "Editing cart.ts".
    public var doing: String?
    /// The last thing its agent said, in a line.
    public var said: String?
    /// What it was asked first.
    public var asked: String?
    public var files = 0
    public var added = 0
    public var removed = 0
    /// Pages, documents and pictures it made, the newest first.
    public var made: [MadeThing] = []
    /// It ended by asking the person this, and nobody has answered.
    public var asks: String?

    public init() {}

    public init(_ items: [ChatItem]) {
        var answered = false
        for item in items.reversed() {
            switch item.body {
            case .text(let text) where said == nil:
                said = Self.line(text)
                if !answered { asks = LastWords.ask(text) }
            case .user, .command: answered = true
            case .tool(let call) where doing == nil && said == nil && call.state == .running && !call.isQuiet:
                doing = call.doing
            default: break
            }
            if said != nil { break }
        }
        for case .user(let text, _) in items.lazy.map(\.body) {
            asked = Self.line(MessageFiles.split(LeadWords.words(in: text)).text)
            break
        }
        made = MadeThing.all(in: items)
        // What it made to be looked at shows as itself, not as lines.
        let shown = Set(made.compactMap(\.link.path)), changes = items.changedFiles.filter { !shown.contains($0.path) }
        files = changes.count
        added = changes.reduce(0) { $0 + $1.added }
        removed = changes.reduce(0) { $0 + $1.removed }
    }

    /// The first line with words in it, without Markdown's marks: headings, bold, code and links read as plain text.
    public static func line(_ text: String) -> String? {
        for raw in text.split(whereSeparator: \.isNewline) {
            guard !raw.hasPrefix("```"), !raw.hasPrefix("|") else { continue }
            var line = raw.trimmingCharacters(in: .whitespaces)
            line = line.replacingOccurrences(of: #"^(#{1,6}|>|[-*+]|\d+[.)])\s+(\[[ xX]\]\s+)?"#, with: "", options: .regularExpression)
            line = line.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
            line = line.replacingOccurrences(of: #"(\*\*|__|`)"#, with: "", options: .regularExpression)
            line = line.replacingOccurrences(of: #"(?<![\w*])\*([^*\s][^*]*)\*(?![\w*])"#, with: "$1", options: .regularExpression)
            if line.contains(where: { $0.isLetter || $0.isNumber }) { return String(line.prefix(300)) }
        }
        return nil
    }
}

extension ToolCall {
    /// A project's agent started a chat with Lanes' own tools (`start_chat`): "Lanes: started “Fix rounding”".
    public var startsChats: Bool { server?.lowercased() == "lanes" && title.lowercased().contains(": start") }

    /// The chats it started: the ones its answer names by their id, or by the first eight letters of it, as
    /// the tools do; else the one with the title it was given.
    public func startedChats(among chats: [(id: UUID, title: String)]) -> [UUID] {
        guard startsChats else { return [] }
        let named = chats.filter { output.range(of: "\\b" + $0.id.uuidString.prefix(8) + "\\b", options: [.caseInsensitive, .regularExpression]) != nil }.map(\.id)
        if !named.isEmpty { return named }
        guard state == .done, let title = askedTitle else { return [] }
        return chats.first { $0.title == title }.map { [$0.id] } ?? []
    }

    /// The title it asked for, from its input.
    public var askedTitle: String? {
        guard let input = try? JSONSerialization.jsonObject(with: Data(detail.utf8)) as? [String: Any] else { return nil }
        return (input["title"] as? String ?? input["name"] as? String)?.nonEmpty
    }
}
