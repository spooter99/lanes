import Foundation
import Observation
import LanesCore

/// How one of a task's agents is doing, in the order the person would want to know.
enum SeatState: Equatable {
    /// Its program is on its way.
    case starting
    case working
    /// "Needs permission", "Has a question".
    case asks(String)
    case signedOut
    case done
    /// The person stopped it.
    case stopped
    case failed(String)
    /// Lanes closed while it was at it.
    case cut
    /// The task is still in its box.
    case unsent

    /// It goes on by itself, or waits for an answer: its result isn't there yet.
    var isUnderWay: Bool { switch self { case .starting, .working, .asks: true; default: false } }
    var needsPerson: Bool { switch self { case .asks, .signedOut, .cut, .unsent: true; default: false } }

    var words: String {
        switch self {
        case .starting: "Starting"
        case .working: "Working"
        case .asks(let what): what
        case .signedOut: "Signed out"
        case .done: "Done"
        case .stopped: "Stopped"
        case .failed: "Couldn't finish"
        case .cut: "Interrupted when Lanes closed"
        case .unsent: "Hasn't started"
        }
    }
}

/// A file one of them changed, in its copy or by its own steps.
struct SeatFile: Equatable, Identifiable {
    /// In the project.
    let path: String
    let added: Int
    let removed: Int
    var isNew = false
    var isDeleted = false
    var isBinary = false
    var was: String?
    let change: FileChange
    var id: String { path }
}

/// What came of it for one of them.
struct SeatResult: Equatable {
    var answer = TogetherAnswer()
    var files: [SeatFile] = []
    /// Why its copy couldn't be looked at.
    var problem: String?
    var added: Int { files.reduce(0) { $0 + $1.added } }
    var removed: Int { files.reduce(0) { $0 + $1.removed } }
}

/// Tasks given to several agents at once: what's saved of them, and what the window shows.
@MainActor
@Observable
final class Together {
    private(set) var runs: [TogetherRun] = []
    @ObservationIgnored private(set) var book = TogetherBook()
    @ObservationIgnored private var file: URL?
    /// By conversation: the task it's part of.
    @ObservationIgnored private var places: [UUID: UUID] = [:]
    /// By conversation.
    private(set) var results: [UUID: SeatResult] = [:]
    /// The task whose results are looked at, in place of its conversations.
    var comparing: UUID?
    /// The window has no room for all of a task's conversations: one shows at a time.
    var oneAtATime = false
    /// The result that's looked at, by task.
    var chosen: [UUID: UUID] = [:]
    /// Copies are being made for one that's about to start.
    var preparing: Preparing?
    /// The one being brought in, taken out or removed now.
    var busy: UUID?
    /// What went wrong with that, by task.
    var trouble: [UUID: Trouble] = [:]
    /// What removing copies would lose, before it's done; by task.
    var leaving: [UUID: Leaving] = [:]
    /// What was just done, by task: "Removed 2 copies."
    var said: [UUID: String] = [:]
    /// Waiting for the person's answer.
    @ObservationIgnored var asking: Set<UUID> = []
    /// Being read now, by conversation.
    @ObservationIgnored var reading: [UUID: Task<Void, Never>] = [:]
    /// Tasks whose end was told already.
    @ObservationIgnored var told: Set<UUID> = []
    /// Chats of a project whose own copy is being made now, before they begin.
    var making: Set<UUID> = []
    /// What begins each of those once it's there: whoever has the chat by then. None when the person stopped it.
    @ObservationIgnored var begins: [UUID: (AppModel.CopyWay) -> Bool] = [:]
    @discardableResult
    func isMade(_ id: UUID) -> ((AppModel.CopyWay) -> Bool)? {
        making.remove(id)
        return begins.removeValue(forKey: id)
    }
    /// When a project's copies were last looked at because its list came up.
    @ObservationIgnored var looked: [UUID: Date] = [:]
    /// Conversations whose results are on the screen.
    @ObservationIgnored var onScreen: Set<UUID> = []
    /// What a conversation was called as it left the list: its copy goes by that from then on.
    @ObservationIgnored var titles: [UUID: String] = [:]
    /// Copies whose conversation isn't in the list any more.
    var left: [TogetherBook.Left] { book.left }

    struct Preparing: Equatable {
        let id: UUID
        let folder: String
        let picks: [AgentPick]
        /// Those whose copy is there.
        var ready: Set<Int> = []
    }

    struct Trouble: Equatable {
        let seat: UUID
        let problem: ProjectCopy.Problem
        /// While taking out what was kept, not while keeping.
        var undoing = false
        /// The chat whose work has to go in before this one's.
        var first: UUID?
    }

    struct Leaving: Equatable {
        struct Copy: Equatable, Identifiable { let id: UUID, losses: [ProjectCopy.Loss] }
        let copies: [Copy]
        var isEmpty: Bool { copies.allSatisfy(\.losses.isEmpty) }
    }

    func open(_ file: URL) {
        self.file = file
        book = TogetherBook.load(file)
        for index in book.runs.indices { book.runs[index].wakeUp() }
        show()
    }

    private func show() {
        runs = book.runs
        places = Dictionary(runs.flatMap { run in run.seats.map { ($0.id, run.id) } }) { first, _ in first }
    }

    private func save() {
        guard let file else { return }
        do { try book.save(to: file) } catch { log.error("The list of tasks couldn't be saved: \(error.localizedDescription)") }
    }

    func run(_ id: UUID?) -> TogetherRun? { id.flatMap { id in runs.first { $0.id == id } } }
    func run(of conversation: UUID) -> TogetherRun? { places[conversation].flatMap { run($0) } }

    /// Whether a folder is in a copy that an agent got, also when that's gone or nobody's any more.
    func isCopy(_ folder: String) -> Bool {
        (runs.lazy.flatMap(\.seats).compactMap { $0.copy?.root ?? $0.root } + left.compactMap { $0.copy?.root ?? $0.root }).contains { folder == $0 || folder.hasPrefix($0 + "/") }
    }

    func add(_ run: TogetherRun) {
        book.runs.insert(run, at: 0)
        show()
        save()
    }

    func change(_ id: UUID, _ body: (inout TogetherRun) -> Void) {
        guard let index = book.runs.firstIndex(where: { $0.id == id }) else { return }
        let before = book.runs[index]
        body(&book.runs[index])
        guard book.runs[index] != before else { return }
        show()
        save()
    }

    /// It isn't a task after all: its agent works in the folder like any other.
    func drop(_ id: UUID) {
        book.runs.removeAll { $0.id == id }
        show()
        save()
    }

    /// A chat's work went into the project, or came out again: those that began from it are told.
    func mark(_ chat: UUID, isIn: Bool) {
        for run in runs { for seat in run.seats where seat.from?.chat == chat { change(run.id) { $0[seat: seat.id]?.from?.isIn = isIn } } }
    }

    /// Of the copies left behind, those that are still there, as far as that can be seen: a project's disk may not be plugged in.
    func keepLeft(_ roots: [String]) {
        let there = book.left.filter { left in (left.copy?.root ?? left.root).map(roots.contains) == true || !FileManager.default.fileExists(atPath: left.folder) }
        guard there.count != book.left.count else { return }
        book.left = there
        save()
    }

    /// Results are large, and quick to read again: only the latest tasks' stay.
    func set(_ result: SeatResult, of conversation: UUID) {
        guard results[conversation] != result else { return }
        results[conversation] = result
        let known = Set(runs.prefix(2).flatMap(\.seats).map(\.id)).union(run(comparing)?.seats.map(\.id) ?? []).union(onScreen).union([conversation])
        if results.keys.contains(where: { !known.contains($0) }) { results = results.filter { known.contains($0.key) } }
    }

    /// Tasks none of whose conversations are in the list any more.
    func keepOnly(_ conversations: Set<UUID>) {
        let left = book.runs.filter { run in run.seats.contains { conversations.contains($0.id) } }
        guard left.count != book.runs.count else { return }
        for run in book.runs where !left.contains(where: { $0.id == run.id }) {
            // Their copies stay on the disk until the person says otherwise.
            for seat in run.seats where seat.hasCopy { book.left.insert(.init(seat, title: titles[seat.id] ?? run.task.split(whereSeparator: \.isNewline).first.map(String.init) ?? "", folder: run.folder), at: 0) }
            // What was written down for an agent to read goes too.
            if let folder = file?.deletingLastPathComponent().appendingPathComponent("together/\(run.id.uuidString)", isDirectory: true) { try? FileManager.default.removeItem(at: folder) }
        }
        book.runs = left
        show()
        save()
    }

    func remember(_ picks: [AgentPick], in folder: String) {
        book.remember(picks, in: folder)
        save()
    }

    func remember(_ commands: [MakerCommand], of maker: Maker) {
        guard book.commands[maker.rawValue] != commands else { return }
        book.commands[maker.rawValue] = commands
        save()
    }
}
