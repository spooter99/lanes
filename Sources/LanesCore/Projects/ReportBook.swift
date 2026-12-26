import Foundation

/// Which news of its chats a project's own conversation hasn't heard yet, and whether it may hear it now.
/// Kept with the project, so a chat that finishes while Lanes is closed is still told.
public struct ReportBook: Codable, Equatable, Sendable {
    /// How a chat is doing, as far as this goes.
    public enum State: Equatable, Sendable {
        case working
        /// For the person: a permission, a question.
        case waits
        case done
        case failed(String)
        case limit(String)
        /// The person or the project's agent stopped it: no news to either.
        case stopped
    }

    public struct News: Codable, Equatable, Sendable {
        public var chat: UUID
        public var what: ProjectReport.What
        /// What went wrong, when that was said.
        public var words: String?
        public var at: Date
    }

    /// The oldest first, one for each chat: the latest is what counts.
    public private(set) var news: [News] = []
    /// Chats at work: what comes of it will be news.
    public private(set) var atWork: Set<UUID> = []
    /// Those that wait for the person now. That's news once.
    private var waiting: Set<UUID> = []
    /// The last words of each that its agent knows already (`ChatReading.mark`), so they aren't told again.
    private var known: [UUID: String] = [:]
    /// What's in the report that's on its way. Until that has arrived, it can come back.
    private var going: [News]?
    /// Turns that news has started since the person last said something.
    public private(set) var inARow = 0

    /// What its agent has given its chats to do since then, started or written to.
    private var given: Int?

    /// After this many, news waits for the person: agents can go on answering each other forever.
    public static let mostInARow = 10
    /// After this many, its agent asks the person before it gives its chats more: one that goes round in circles would use up a plan.
    public static let mostGiven = 30
    /// What happens this close together goes in one message. One thing after another doesn't put it off for longer than `longest`.
    public static let moment: TimeInterval = 2.5, longest: TimeInterval = 20

    public init() {}

    public mutating func saw(_ chat: UUID, _ state: State, at now: Date = Date()) {
        func add(_ what: ProjectReport.What, _ words: String? = nil) {
            if let known = news.first(where: { $0.chat == chat }), known.what == what { return }
            news.removeAll { $0.chat == chat }
            news.append(News(chat: chat, what: what, words: words, at: now))
        }
        if state != .waits { waiting.remove(chat) }
        switch state {
        case .working:
            // It went on: what it had to say before that is over.
            atWork.insert(chat)
            news.removeAll { $0.chat == chat }
        case .waits:
            atWork.insert(chat)
            if waiting.insert(chat).inserted { add(.waits) }
        case .done: if atWork.remove(chat) != nil { add(.finished) }
        case .failed(let words): if atWork.remove(chat) != nil { add(.failed, words) }
        case .limit(let words): if atWork.remove(chat) != nil { add(.limit, words) }
        case .stopped:
            atWork.remove(chat)
            news.removeAll { $0.chat == chat }
        }
    }

    /// The project's agent has just read about this chat with a tool, up to these words.
    public mutating func heard(_ chat: UUID, mark: String?) {
        news.removeAll { $0.chat == chat }
        if let mark { known[chat] = mark }
    }

    /// The chat is gone.
    public mutating func forget(_ chat: UUID) {
        saw(chat, .stopped)
        known[chat] = nil
    }

    public mutating func personSpoke() { (inARow, given) = (0, nil) }

    /// Its agent gives a chat something to do. False when that's enough until the person says something.
    public mutating func gives() -> Bool {
        guard given ?? 0 < Self.mostGiven else { return false }
        given = (given ?? 0) + 1
        return true
    }

    /// News waits for the person from now on.
    public mutating func hold() { inARow = Self.mostInARow }

    /// News is there, and only the person can let it through.
    public var isHeld: Bool { !news.isEmpty && inARow >= Self.mostInARow }

    /// The moment has passed, and there's room for another turn.
    public func isDue(_ now: Date = Date()) -> Bool {
        guard let first = news.map(\.at).min(), let last = news.map(\.at).max() else { return false }
        return !isHeld && (now.timeIntervalSince(last) >= Self.moment || now.timeIntervalSince(first) >= Self.longest)
    }

    /// News ready to be told. `mark`: the chat's last words; nil for what it asks, which is always new.
    public struct Telling: Equatable, Sendable {
        public var chat: UUID
        public var line: ProjectReport.Line
        public var mark: String?

        public init(chat: UUID, line: ProjectReport.Line, mark: String?) { (self.chat, self.line, self.mark) = (chat, line, mark) }
    }

    /// Takes the news out as one report. nil when there's nothing in it that its agent doesn't know.
    public mutating func take(_ all: [Telling]) -> ProjectReport? {
        let taken = news.filter { one in all.contains { $0.chat == one.chat } }
        news.removeAll { one in all.contains { $0.chat == one.chat } }
        let fresh = all.filter { $0.mark == nil || known[$0.chat] != $0.mark }
        guard !fresh.isEmpty else { return nil }
        for one in fresh where one.mark != nil { known[one.chat] = one.mark }
        inARow += 1
        going = (going ?? []) + taken.filter { one in fresh.contains { $0.chat == one.chat } }
        return ProjectReport(fresh.map(\.line))
    }

    /// Its agent is at work on the report.
    public mutating func arrived() { going = nil }

    /// It never got to its agent, which was signed out or didn't start, or Lanes was closed: it's news still, unless there's later.
    public mutating func cameBack() {
        guard let back = going else { return }
        going = nil
        for one in back { known[one.chat] = nil }
        news = back.filter { one in !atWork.contains(one.chat) && !news.contains { $0.chat == one.chat } } + news
        inARow = max(0, inARow - 1)
    }
}

extension ProjectPlace {
    /// What the project's conversation hasn't been told yet (`ReportBook`).
    public var reports: URL { folder.appendingPathComponent("reports.json") }
}
