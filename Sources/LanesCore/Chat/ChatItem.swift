import Foundation

/// One thing in a conversation, as the chat view shows it.
public struct ChatItem: Identifiable, Codable, Equatable, Sendable {
    public enum Body: Codable, Equatable, Sendable {
        case user(text: String, images: [Data])
        /// Claude's words, in Markdown.
        case text(String)
        case thinking(seconds: Int?)
        case tool(ToolCall)
        /// A slash command the person ran, and what it said.
        case command(name: String, output: String)
        case note(Note)
    }

    public enum Note: Codable, Equatable, Sendable {
        case interrupted
        /// Earlier messages were summarised to make room.
        case summarised
        case error(String)
        /// Another agent carries on from here.
        case handover(from: Maker, to: Maker)
        /// News of a project's chats, which Lanes told its own conversation.
        case report(ProjectReport)
    }

    public let id: String
    public var date: Date?
    public var body: Body
    /// Whose work it is; nil for Claude's and the person's own.
    public var maker: Maker?

    public init(id: String, date: Date? = nil, body: Body, maker: Maker? = nil) {
        self.id = id
        self.date = date
        self.body = body
        self.maker = maker
    }
}

extension ChatItem.Body {
    /// A message that went to the agent: the person's, or news that Lanes sent it.
    public static func said(_ text: String, images: [Data] = []) -> ChatItem.Body {
        ProjectReport.read(text).map { .note(.report($0)) } ?? .user(text: text, images: images)
    }
}

/// A file Claude sent the person, on this Mac.
public struct SentFile: Codable, Equatable, Sendable {
    public var path: String
    public var bytes: Int?

    public init(path: String, bytes: Int? = nil) { (self.path, self.bytes) = (path, bytes) }
}

/// What an agent or a workflow took.
public struct Spent: Codable, Equatable, Sendable {
    public var seconds: Int?
    public var tokens: Int?
    public var steps: Int?

    public init(seconds: Int? = nil, tokens: Int? = nil, steps: Int? = nil) { (self.seconds, self.tokens, self.steps) = (seconds, tokens, steps) }
}

/// Something Claude did: a command, a file it read or changed, a search.
public struct ToolCall: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Equatable, Sendable {
        case command, read, edit, write, search, web, helper, workflow, sent, question, plan, artifact, todos, other
        /// Claude Code's own housekeeping: looking for a tool, checking what came in.
        case own
    }
    public enum State: String, Codable, Equatable, Sendable { case running, done, failed }

    public var kind: Kind
    /// In plain words: "Read cart.ts", "Run the tests".
    public var title: String
    /// The command, path or address behind it.
    public var detail: String
    /// What its row starts with, before the file: "Edit", "Read". Empty when the row is plain words.
    public var verb: String = ""
    /// A command, a pattern or an address, for the row's chip (a file's comes from `path`).
    public var chip: String?
    /// The row's plain words: "Run the cart tests", "22 items".
    public var words: String = ""
    public var state: State = .running
    public var output: String = ""
    /// The file it read or changed.
    public var path: String?
    public var change: FileChange?
    public var artifact: ArtifactLink?
    /// It went on in the background: its `SideTask`.
    public var task: String?
    /// An agent's id: its own conversation is saved beside this one.
    public var helper: String?
    /// What sort of agent: "Explore".
    public var agent: String?
    /// Claude Code's id for the call, and when it began.
    public var toolId = ""
    public var began: Date?
    /// What an agent took, once it's done.
    public var spent: Spent?
    /// Files Claude sent the person.
    public var files: [SentFile] = []
    /// What it saw, small: a picture it read, a screenshot it took.
    public var picture: Data?
    /// The connection a tool belongs to: "claude-in-chrome".
    public var server: String?
    public var questions: [Question] = []

    public init(kind: Kind, title: String, detail: String) {
        self.kind = kind
        self.title = title
        self.detail = detail
    }

    /// The person said no to it, or it may only look: nothing went wrong.
    public var wasRefused: Bool {
        state == .failed && (["You said no.", "It may only look here."].contains(output) || output.hasPrefix("It wasn't allowed to") || output.hasPrefix("The user doesn't want to proceed with this tool use"))
    }

    /// Nothing a person would miss: its to-dos show elsewhere, and housekeeping says nothing about the work.
    public var isQuiet: Bool { kind == .todos || kind == .own }

    public struct Question: Codable, Equatable, Sendable {
        public var text: String
        public var options: [String]
        public var answer: String?
    }
}

/// The lines one edit changed.
public struct FileChange: Codable, Equatable, Sendable {
    public struct Line: Codable, Equatable, Sendable {
        public enum Kind: String, Codable, Equatable, Sendable { case added, removed, same, gap }
        public var kind: Kind
        public var text: String
        /// Its number in the file after the change (before it, for a removed line).
        public var number: Int?

        public init(_ kind: Kind, _ text: String, _ number: Int? = nil) {
            self.kind = kind
            self.text = text
            self.number = number
        }
    }

    public var path: String
    public var isNew: Bool
    public var lines: [Line]
    public var added: Int { lines.lazy.filter { $0.kind == .added }.count }
    public var removed: Int { lines.lazy.filter { $0.kind == .removed }.count }

    public init(path: String, isNew: Bool, lines: [Line]) {
        self.path = path
        self.isNew = isNew
        self.lines = lines
    }
}

/// Something to open beside the chat: a page, document or picture Claude made.
public struct ArtifactLink: Codable, Equatable, Hashable, Sendable {
    public var title: String
    /// The file on this Mac, when there is one.
    public var path: String?
    /// Its page on claude.ai, when Claude published it.
    public var url: URL?

    public init(title: String, path: String? = nil, url: URL? = nil) {
        self.title = title
        self.path = path
        self.url = url
    }

    /// Files worth a card of their own: they're made to be looked at.
    public static let previewable: Set<String> = ["html", "htm", "svg", "md", "markdown", "pdf", "png", "jpg", "jpeg", "gif", "webp"]

    public static func isPicture(_ path: String) -> Bool {
        ["png", "jpg", "jpeg", "gif", "webp", "heic", "tiff"].contains((path as NSString).pathExtension.lowercased())
    }

    /// A note an agent keeps for itself (Claude Code's memory, or a Lanes project's): nothing made for the person.
    public static func isMemory(_ path: String) -> Bool {
        let parts = path.split(separator: "/")
        guard parts.count > 3, parts[parts.count - 2] == "memory", parts[parts.count - 4] == "projects" else { return false }
        // As the two name a project there: a folder called "memory" in someone's ~/projects/app is their work, and its changes show.
        return parts[parts.count - 3].hasPrefix("-") || UUID(uuidString: String(parts[parts.count - 3])) != nil
    }

    public static func isPreviewable(_ path: String) -> Bool {
        previewable.contains((path as NSString).pathExtension.lowercased())
    }
}

/// Steps in a row that say the same thing take one line: pictures looked at one after another, or one
/// connection used again and again.
public enum StepRun {
    public static func together(_ steps: some Sequence<ChatItem>) -> [[ChatItem]] {
        steps.reduce(into: []) { runs, item in
            if let kind = kind(of: item), let last = runs.last?.last, Self.kind(of: last) == kind { runs[runs.count - 1].append(item) } else { runs.append([item]) }
        }
    }

    private static func kind(of item: ChatItem) -> String? {
        // One that's still under way, or went wrong, is worth a line of its own.
        guard case .tool(let call) = item.body, call.state == .done else { return nil }
        return call.kind == .read && call.picture != nil ? "pictures" : call.server.flatMap { $0 == LeadTools.server ? nil : "server " + $0 }
    }
}

/// What the chat shows, in order: Claude's steps between two messages fold into one line.
public enum ChatEntry: Identifiable, Equatable, Sendable {
    case message(ChatItem)
    case steps(id: String, items: [ChatItem])
    case artifact(id: String, ArtifactLink)

    public var id: String {
        switch self {
        case .message(let item): return item.id
        case .steps(let id, _): return "steps-" + id
        case .artifact(let id, _): return "artifact-" + id
        }
    }

    public static func entries(_ items: [ChatItem]) -> [ChatEntry] {
        var out: [ChatEntry] = []
        var steps: [ChatItem] = []
        var made: [(String, ArtifactLink)] = []
        /// Files with a card of their own already, where they were sent.
        var sent: Set<String> = []

        func closeSteps() {
            // Thinking alone isn't a step worth a line.
            if steps.contains(where: { if case .tool(let call) = $0.body { return !call.isQuiet } else { return false } }) {
                out.append(.steps(id: steps[0].id, items: steps))
            }
            steps = []
        }
        func closeTurn() {
            closeSteps()
            for (id, link) in made where link.path.map({ !sent.contains($0) }) ?? true { out.append(.artifact(id: id, link)) }
            made = []
            sent = []
        }
        func make(_ id: String, _ link: ArtifactLink) {
            // One card for each file in a turn, however often Claude rewrote it.
            if let index = made.firstIndex(where: { ($0.1.path != nil && $0.1.path == link.path) || ($0.1.url != nil && $0.1.url == link.url) }) {
                made[index].1.url = link.url ?? made[index].1.url
                if link.url != nil { made[index].1.title = link.title }
            } else {
                made.append((id, link))
            }
        }

        for item in items {
            switch item.body {
            case .thinking:
                steps.append(item)
            case .tool(let call):
                if [.question, .plan].contains(call.kind) || call.startsChats || (call.kind == .sent && call.state == .done && !call.files.isEmpty) {
                    closeSteps()
                    out.append(.message(item))
                    sent.formUnion(call.files.map(\.path))
                    continue
                }
                steps.append(item)
                guard call.state == .done else { continue }
                if let link = call.artifact {
                    make(item.id, link)
                } else if call.kind == .write, let path = call.path, ArtifactLink.isPreviewable(path), !ArtifactLink.isMemory(path) {
                    make(item.id, ArtifactLink(title: (path as NSString).lastPathComponent, path: path))
                }
            case _ where item.opensTurn:
                closeTurn()
                out.append(.message(item))
            case .user, .command, .text, .note:
                closeSteps()
                out.append(.message(item))
            }
        }
        closeTurn()
        return out
    }

    /// "Ran 3 commands, read 2 files, edited cart.ts".
    public static func summary(_ items: [ChatItem]) -> String {
        let calls = items.compactMap { item -> ToolCall? in if case .tool(let c) = item.body { return c } else { return nil } }
        if calls.count == 1, let only = calls.first, only.picture == nil || only.kind != .read { return only.title }
        func files(_ kinds: Set<ToolCall.Kind>) -> [String] {
            var seen = Set<String>()
            return calls.filter { kinds.contains($0.kind) }.compactMap(\.path).filter { seen.insert($0).inserted }
        }
        func count(_ n: Int, _ one: String, _ many: String) -> String? { n == 0 ? nil : n == 1 ? one : many.replacingOccurrences(of: "#", with: "\(n)") }
        let edited = files([.edit, .write]), seen = calls.filter { $0.kind == .read && $0.picture != nil }.count
        let read = calls.filter { $0.picture == nil }.isEmpty ? [] : files([.read]).filter { path in !calls.contains { $0.path == path && $0.picture != nil } }
        // Each connection by its own name, in the order they came.
        var servers: [(name: String, times: Int)] = []
        for name in calls.compactMap(\.server) where name != LeadTools.server {
            if let index = servers.firstIndex(where: { $0.name == name }) { servers[index].times += 1 } else { servers.append((name, 1)) }
        }
        let names = edited.map { ($0 as NSString).lastPathComponent }
        let other = calls.filter { [.other, .artifact].contains($0.kind) && $0.server == nil }.count
        var parts = [
            edited.isEmpty ? nil : edited.count <= 2 ? "edited " + names.joined(separator: " and ") : "edited \(edited.count) files",
            count(calls.filter { $0.kind == .command }.count, "ran a command", "ran # commands"),
            count(read.count, "read a file", "read # files"),
            count(seen, "looked at a picture", "looked at # pictures"),
            count(calls.filter { $0.kind == .search }.count, "searched the project", "searched the project # times"),
            count(calls.filter { $0.kind == .web }.count, "looked on the web", "looked on the web # times"),
            count(calls.filter { $0.kind == .helper }.count, "used an agent", "used # agents"),
            count(calls.filter { $0.kind == .workflow }.count, "ran a workflow", "ran # workflows"),
            count(calls.filter { $0.kind == .todos }.count, "updated the to-do list", "updated the to-do list"),
            count(other, "used a tool", "used # tools"),
        ].compactMap { $0 }
        let started = calls.filter { $0.server == LeadTools.server && $0.words.hasPrefix(LeadTools.started) }.count
        if let words = count(started, "started a chat", "started # chats") { parts.append(words) } else if calls.contains(where: { $0.server == LeadTools.server }) { parts.append("looked after the chats") }
        parts += servers.map { $0.times == 1 ? "used \($0.name)" : "used \($0.name) \($0.times) times" }
        let text = parts.joined(separator: ", ")
        return text.prefix(1).uppercased() + text.dropFirst()
    }
}

extension Array where Element == ChatItem {
    /// Every file changed in the conversation, last changed first, with its edits joined.
    public var changedFiles: [FileChange] { changedFiles(after: []) }

    /// The same, when this is what came after a part of it that changed these.
    func changedFiles(after before: [FileChange]) -> [FileChange] {
        guard contains(where: { if case .tool(let call) = $0.body { return call.state == .done && call.change != nil } else { return false } }) else { return before }
        var byPath = Dictionary(before.map { ($0.path, $0) }) { first, _ in first }
        var order = before.reversed().map(\.path)
        for item in self {
            guard case .tool(let call) = item.body, call.state == .done, let change = call.change, !ArtifactLink.isMemory(change.path) else { continue }
            order.removeAll { $0 == change.path }
            order.append(change.path)
            if var sofar = byPath[change.path] {
                sofar.lines.append(.init(.gap, ""))
                sofar.lines += change.lines
                byPath[change.path] = sofar
            } else {
                byPath[change.path] = change
            }
        }
        return order.reversed().compactMap { byPath[$0] }
    }
}

/// A chat's entries and the files changed in it, kept as it grows. Only what came since the last message that opens a
/// turn is made again: in a chat of thousands of items everything before it stays as it was.
public struct ChatEntries: Sendable {
    public private(set) var all: [ChatEntry] = []
    public private(set) var changes: [FileChange] = []
    /// The turns that are over: how many items they are, and what was made of them.
    private var past: (items: Int, entries: [ChatEntry], changes: [FileChange]) = (0, [], [])
    /// How many of its entries, from the start, are the same as before the last update.
    public private(set) var unchanged = 0

    public init() {}

    /// From which item on it wants to be given the chat again, when the first one that changed is this one.
    public func start(changedFrom first: Int) -> Int { first < past.items ? 0 : past.items }

    /// The chat's items from `start` on, which it asked for.
    public mutating func update(_ items: [ChatItem], from start: Int) {
        if start != past.items { past = (0, [], []) }
        unchanged = past.entries.count
        let cut = items.lastIndex { $0.opensTurn } ?? 0
        if cut > 0 {
            let over = Array(items[..<cut])
            past = (start + cut, past.entries + ChatEntry.entries(over), over.changedFiles(after: past.changes))
        }
        let last = cut > 0 ? Array(items[cut...]) : items
        all = past.entries + ChatEntry.entries(last)
        changes = last.changedFiles(after: past.changes)
    }
}

extension ChatItem {
    /// Everything before it is over: the cards of what was made come before it (`ChatEntry.entries`).
    var opensTurn: Bool {
        switch body {
        case .user, .command, .note(.handover), .note(.report): true
        default: false
        }
    }
}
