import Foundation

/// A model a maker's program offers this person.
public struct MakerModel: Codable, Equatable, Identifiable, Sendable {
    public struct Effort: Codable, Equatable, Identifiable, Sendable {
        /// The program's own word: "xhigh".
        public var id: String
        public var name: String
        public var what: String?

        public init(id: String, name: String, what: String? = nil) { (self.id, self.name, self.what) = (id, name, what) }
    }

    public var id: String
    public var name: String
    public var what: String?
    public var isDefault: Bool
    /// How hard it can think, least first. Empty when there's nothing to choose.
    public var efforts: [Effort]
    public var usualEffort: String?
    public var takesPictures: Bool

    public init(id: String, name: String, what: String? = nil, isDefault: Bool = false, efforts: [Effort] = [], usualEffort: String? = nil, takesPictures: Bool = true) {
        (self.id, self.name, self.what, self.isDefault) = (id, name, what, isDefault)
        (self.efforts, self.usualEffort, self.takesPictures) = (efforts, usualEffort, takesPictures)
    }
}

/// How freely it acts. The program's own modes, matched to the ones Lanes shows for Claude where they mean the same.
public struct MakerMode: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case ask, edits, plan, auto, never, other

        /// How much it does by itself: more is freer.
        public var freedom: Int {
            switch self {
            case .plan: 0
            case .ask, .other: 1
            case .edits: 2
            case .auto: 3
            case .never: 4
            }
        }
    }
    public var id: String
    public var name: String
    public var what: String
    public var kind: Kind

    public init(id: String, name: String, what: String, kind: Kind) { (self.id, self.name, self.what, self.kind) = (id, name, what, kind) }
}

/// A command the program understands when it's sent as a message: "/compact".
public struct MakerCommand: Codable, Equatable, Identifiable, Sendable {
    public var name: String
    public var what: String
    public var hint: String?
    public var id: String { name }

    public init(name: String, what: String, hint: String? = nil) { (self.name, self.what, self.hint) = (name, what, hint) }
}

/// Something the program waits for the person to decide.
public struct MakerQuestion: Equatable, Identifiable, Sendable {
    public enum Kind: Equatable, Sendable { case command, change, access, choice }
    public struct Option: Equatable, Identifiable, Sendable {
        public enum Kind: String, Equatable, Sendable { case allowOnce, allowAlways, rejectOnce, rejectAlways, other }
        public var id: String
        public var name: String
        public var what: String?
        public var kind: Kind

        public init(id: String, name: String, what: String? = nil, kind: Kind) { (self.id, self.name, self.what, self.kind) = (id, name, what, kind) }
    }
    /// One thing asked, when it asks in words. Several come as one question's pages.
    public struct Part: Equatable, Identifiable, Sendable {
        public var id: String
        public var title: String
        public var text: String
        public var options: [Option]
        public var several: Bool
        /// The person can write an answer of their own.
        public var takesWords: Bool
        /// What's written is hidden, and never saved.
        public var secret: Bool

        public init(id: String, title: String = "", text: String, options: [Option], several: Bool = false, takesWords: Bool = false, secret: Bool = false) {
            (self.id, self.title, self.text, self.options, self.several, self.takesWords, self.secret) = (id, title, text, options, several, takesWords, secret)
        }
    }

    public var id: String
    public var kind: Kind
    /// "Run this command?"
    public var title: String
    /// Why it wants to, in its own words.
    public var reason: String?
    /// The command, or the address or folder it wants.
    public var detail: String?
    public var folder: String?
    public var changes: [FileChange]
    /// For a permission: its answers.
    public var options: [Option]
    /// For `choice`.
    public var parts: [Part]

    public init(id: String, kind: Kind, title: String, reason: String? = nil, detail: String? = nil, folder: String? = nil, changes: [FileChange] = [], options: [Option] = [], parts: [Part] = []) {
        (self.id, self.kind, self.title, self.reason, self.detail, self.folder) = (id, kind, title, reason, detail, folder)
        (self.changes, self.options, self.parts) = (changes, options, parts)
    }
}

public enum MakerAnswer: Equatable, Sendable {
    case option(String)
    /// By part: what was picked and what was written.
    case parts([String: [String]])
    /// Dismissed: the program is told no.
    case cancel
}

/// How much of a plan is used, as the program itself says.
public struct MakerLimit: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    /// "This week", "Last 5 hours".
    public var name: String
    public var usedPercent: Double
    public var resetsAt: Date?

    public init(id: String, name: String, usedPercent: Double, resetsAt: Date? = nil) { (self.id, self.name, self.usedPercent, self.resetsAt) = (id, name, usedPercent, resetsAt) }
}

/// What a maker's program says, in Lanes' own words. Each engine translates its program's protocol into these.
public enum MakerEvent: Equatable, Sendable {
    /// Ready for messages. The id carries the conversation on later.
    case started(conversation: String)
    /// What was said before, when the program gives it back on carrying on.
    case history([ChatItem])
    case models([MakerModel], current: String?, effort: String?)
    case modes([MakerMode], current: String?)
    case commands([MakerCommand])
    /// It took a message and works on it.
    case began
    /// A new item, or a newer version of the one with this id. Ids stay the same and are the conversation's own.
    case item(ChatItem)
    /// More words of a reply; `item` with the same id has all of them in the end.
    case words(id: String, String)
    /// More of what a step printed.
    case output(id: String, String)
    /// What it does right now, when it says so: "Thinking".
    case doing(String?)
    case todos([TodoItem])
    case asks(MakerQuestion)
    /// A question that no longer waits: answered, or given up.
    case settled(question: String)
    /// How full the conversation is, in tokens.
    case context(used: Int, size: Int?)
    case limits([MakerLimit])
    case title(String)
    case ended(MakerTurnEnd)
    case signInNeeded
    /// Something the person should know, that isn't part of the conversation.
    case notice(String)
    /// The program ended. `problem` is nil when Lanes closed it.
    case closed(problem: String?)
}

/// Where a link puts what its program says. Words and output can come in thousands of tiny pieces a second: those
/// that follow each other within a few hundredths of one go on as one, so whoever listens isn't woken for each.
final class MakerFeed: @unchecked Sendable {
    let events: AsyncStream<MakerEvent>
    private let feed: AsyncStream<MakerEvent>.Continuation
    private let lock = NSLock()
    /// Pieces that haven't gone yet: words of a reply, or what a step printed.
    private var piece: (id: String, isOutput: Bool, text: String)?
    private var isDue = false
    static let moment = 0.03

    init() { (events, feed) = AsyncStream.makeStream(of: MakerEvent.self, bufferingPolicy: .unbounded) }

    func yield(_ event: MakerEvent) {
        lock.withLock {
            switch event {
            case .words(let id, let words): add(words, to: id, isOutput: false)
            case .output(let id, let text): add(text, to: id, isOutput: true)
            default:
                send()
                feed.yield(event)
            }
        }
    }

    private func add(_ text: String, to id: String, isOutput: Bool) {
        if piece?.id == id, piece?.isOutput == isOutput { piece?.text += text } else {
            send()
            piece = (id, isOutput, text)
        }
        guard !isDue else { return }
        isDue = true
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + Self.moment) { [weak self] in
            guard let self else { return }
            lock.withLock { self.isDue = false; self.send() }
        }
    }

    private func send() {
        guard let piece else { return }
        self.piece = nil
        feed.yield(piece.isOutput ? .output(id: piece.id, piece.text) : .words(id: piece.id, piece.text))
    }

    func finish() {
        lock.withLock { send() }
        feed.finish()
    }

    /// Nobody listens any more, though it goes on.
    func whenUnheard(_ act: @escaping @Sendable () -> Void) { feed.onTermination = { if case .cancelled = $0 { act() } } }
}

public enum MakerTurnEnd: Equatable, Sendable {
    case done
    case interrupted
    /// The plan's limit is reached.
    case limit(String, resetsAt: Date?)
    case failed(String)
}

public struct MakerMessage: Equatable, Sendable {
    public var text: String
    /// Pictures and files on this Mac that go with it.
    public var files: [String]

    public init(_ text: String, files: [String] = []) { (self.text, self.files) = (text, files) }
}

/// A maker's program, where it is and what it runs with.
public struct MakerProgram: Equatable, Sendable {
    public var maker: Maker
    public var path: String
    public var version: String?
    public var environment: [String: String]

    public init(maker: Maker, path: String, version: String? = nil, environment: [String: String]) {
        (self.maker, self.path, self.version, self.environment) = (maker, path, version, environment)
    }
}

/// A tool server the program starts itself (MCP over its input and output).
public struct MakerTools: Equatable, Sendable {
    public var name: String
    public var command: String
    public var arguments: [String]
    public var environment: [String: String]
    /// The tools of it that are used without asking the person. The others follow the conversation's mode.
    public var allowed: [String]

    public init(name: String, command: String, arguments: [String] = [], environment: [String: String] = [:], allowed: [String] = []) {
        (self.name, self.command, self.arguments, self.environment, self.allowed) = (name, command, arguments, environment, allowed)
    }
}

public struct MakerStart: Equatable, Sendable {
    public var folder: String
    /// The program's id for a conversation to carry on.
    public var conversation: String?
    public var model: String?
    public var effort: String?
    public var mode: String?
    /// It may look and answer, and nothing else.
    public var onlyLooks: Bool
    /// What it's told before the first message (a project's brief), in the way its program has for that.
    public var instructions: String?
    /// Other folders it may read and write.
    public var folders: [String]
    /// Tools Lanes gives it.
    public var tools: [MakerTools]
    /// Where it's kept which projects may start programs of their own. Without it, the person is asked each time.
    public var trust: ProjectTrust?

    public init(folder: String, conversation: String? = nil, model: String? = nil, effort: String? = nil, mode: String? = nil, onlyLooks: Bool = false,
                instructions: String? = nil, folders: [String] = [], tools: [MakerTools] = []) {
        (self.folder, self.conversation, self.model, self.effort, self.mode, self.onlyLooks) = (folder, conversation, model, effort, mode, onlyLooks)
        (self.instructions, self.folders, self.tools) = (instructions, folders, tools)
    }
}

/// What a maker's program says about itself without a conversation.
public struct MakerCheck: Codable, Equatable, Sendable {
    /// nil when it didn't say.
    public var signedIn: Bool?
    /// "ChatGPT Pro".
    public var plan: String?
    public var models: [MakerModel]
    public var modes: [MakerMode]
    public var limits: [MakerLimit]
    public var problem: String?

    public init(signedIn: Bool? = nil, plan: String? = nil, models: [MakerModel] = [], modes: [MakerMode] = [], limits: [MakerLimit] = [], problem: String? = nil) {
        (self.signedIn, self.plan, self.models, self.modes, self.limits, self.problem) = (signedIn, plan, models, modes, limits, problem)
    }
}

/// One running conversation with a maker's program. Everything it says comes out of `events`, in order;
/// the stream ends after `closed`.
public protocol MakerLink: AnyObject, Sendable {
    var events: AsyncStream<MakerEvent> { get }
    /// The program's process, while it runs.
    var pid: Int32? { get }
    /// Sends a message. While it works, the message goes into the same turn where the program can take that;
    /// false means it can't, and the message waits for the turn's end.
    func send(_ message: MakerMessage) async -> Bool
    func interrupt() async
    func answer(_ question: String, _ answer: MakerAnswer) async
    func set(model: String, effort: String?) async
    func set(mode: String) async
    /// Closes the program: its input first, and it's ended if it doesn't follow.
    func close() async
}

/// How to talk to one maker's program.
public protocol MakerEngine: Sendable {
    /// Starts the program and opens (or carries on) a conversation.
    func open(_ program: MakerProgram, _ start: MakerStart) -> any MakerLink
    /// Asks for its sign-in, models and limits, with no conversation and no request to a model.
    func check(_ program: MakerProgram) async -> MakerCheck
    /// The conversations it has saved on this Mac, whoever began them, the newest first. nil when it didn't say. It
    /// starts the program for a moment; no conversation is opened, and nothing goes to a model.
    func earlier(_ program: MakerProgram) async -> [MakerConversation]?
    /// What was said in one of them. Reading leaves it as it is, also when another program has it open.
    func past(_ conversation: MakerConversation, _ program: MakerProgram) async -> MakerPast
}
