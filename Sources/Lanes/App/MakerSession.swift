import Foundation
import Observation
import LanesCore

/// One conversation with a maker's program while it's open: what the program says goes into the shared
/// chat, and what it's set to and waits for shows here.
@MainActor
@Observable
final class MakerSession: Identifiable {
    enum State: Equatable { case starting, ready, working, closed }

    /// The conversation's own id, the same as its record's.
    let id: UUID
    let maker: Maker
    let folder: URL
    let startedAt = Date()
    private(set) var state = State.starting
    /// What it waits for the person to decide, the oldest first.
    private(set) var asked: [MakerQuestion] = []
    private(set) var models: [MakerModel] = []
    private(set) var model: String?
    private(set) var effort: String?
    private(set) var modes: [MakerMode] = []
    private(set) var mode: String?
    private(set) var commands: [MakerCommand] = []
    /// What it says it's doing: "Thinking".
    private(set) var doing: String?
    private(set) var todos: [TodoItem] = []
    /// How full the conversation is, in tokens.
    private(set) var used: Int?
    private(set) var room: Int?
    private(set) var needsSignIn = false
    /// Why it closed, when Lanes didn't close it.
    private(set) var problem: String?
    /// Its last answer ended on an error or at a limit.
    private(set) var failed = false
    /// The reply it's writing.
    @ObservationIgnored private(set) var writing: LiveText?
    @ObservationIgnored private(set) var lastEvent = Date()
    /// Lanes is ending it.
    @ObservationIgnored private(set) var closing = false
    /// Its own thread is gone, so it doesn't know what was said here before.
    @ObservationIgnored var isAfresh = false
    /// It has just been told what happened before it took over.
    @ObservationIgnored var isTold = false

    @ObservationIgnored let chat: SharedChat
    @ObservationIgnored private let link: any MakerLink
    @ObservationIgnored private var listening: Task<Void, Never>?
    /// What the app does about it: remember it, tell the person, send what waits.
    @ObservationIgnored var onEvent: (MakerSession, MakerEvent) -> Void = { _, _ in }

    var isOpen: Bool { state != .closed }
    var pid: Int32? { link.pid }

    init(id: UUID, maker: Maker, folder: URL, chat: SharedChat, start: MakerStart, link: any MakerLink) {
        (self.id, self.maker, self.folder, self.chat, self.link) = (id, maker, folder, chat, link)
        (model, effort, mode) = (start.model, start.effort, start.mode)
    }

    func listen() {
        guard listening == nil else { return }
        let events = link.events
        listening = Task { [weak self] in
            for await event in events { self?.take(event) }
            // It ended without a word.
            if let self, state != .closed { take(.closed(problem: closing ? nil : "\(maker.program) stopped.")) }
        }
    }

    private func take(_ event: MakerEvent) {
        // Lanes closed it, and whoever comes next may be at work in the same chat.
        guard !closing || state != .closed else { return }
        lastEvent = Date()
        switch event {
        case .started:
            needsSignIn = false
            if state == .starting { state = .ready }
        case .history(let items):
            // Only when Lanes has nothing of it yet: otherwise it's the same words again.
            if !chat.items.contains(where: { $0.maker == maker }) { for item in ChatStore.part(of: items, since: nil) { put(item) } }
        case .models(let list, let current, let effort):
            if !list.isEmpty { models = list }
            model = current ?? model
            self.effort = effort ?? self.effort
        case .modes(let list, let current):
            if !list.isEmpty { modes = list }
            mode = current ?? mode
        case .commands(let list): commands = list
        case .began:
            if state != .closed { state = .working }
            (problem, failed) = (nil, false)
        case .item(let item):
            if case .text = item.body, writing?.id == item.id { writing = nil }
            put(item)
        case .words(let id, let words):
            if writing?.id == id { writing?.text += words } else { writing = LiveText(id: id, text: words, isFinal: false) }
        case .output(let id, let text): chat.add(output: text, to: id)
        case .doing(let what): if doing != what { doing = what }
        case .todos(let list): if todos != list { todos = list }
        case .asks(let question):
            if let index = asked.firstIndex(where: { $0.id == question.id }) { asked[index] = question } else { asked.append(question) }
        case .settled(let id): asked.removeAll { $0.id == id }
        case .context(let used, let size): (self.used, room) = (used, size ?? room)
        case .limits, .title, .notice: break
        case .ended(let how):
            state = state == .closed ? .closed : .ready
            (doing, writing) = (nil, nil)
            asked = []
            switch how {
            case .done: break
            case .interrupted: note(.interrupted)
            case .limit(let words, _), .failed(let words):
                failed = true
                note(.error(words))
                // Who knows whether it heard any of it: until it has said something, it's told again.
                isTold = false
            }
        case .signInNeeded:
            needsSignIn = true
            if state == .starting { state = .ready }
        case .closed(let problem):
            if state == .working { chat.closeSteps() }
            state = .closed
            (doing, writing) = (nil, nil)
            asked = []
            self.problem = closing ? nil : problem
            // It stopped in the middle: that's said once, with the program's own reason.
            if let problem = self.problem, var last = chat.items.last, case .note(.error(let said)) = last.body, !said.contains(problem), let date = last.date, Date().timeIntervalSince(date) < 3 {
                last.body = .note(.error(said + "\n" + problem))
                chat.put(last)
            }
            chat.save()
        }
        chat.onNews?()
        onEvent(self, event)
    }

    private func put(_ item: ChatItem) {
        var item = item
        item.maker = maker
        chat.put(item)
    }

    private func note(_ note: ChatItem.Note) { chat.put(ChatItem(id: "note-" + UUID().uuidString, date: Date(), body: .note(note), maker: maker)) }

    /// Hands a message over. `words` is what the chat shows; `message` is what the program gets, with the
    /// handover before it. False when it can't take one now.
    func send(_ words: String, as message: MakerMessage) async -> Bool {
        guard state == .ready || state == .working, !needsSignIn, !closing else { return false }
        let steers = state == .working, said = ChatItem(id: "said-" + UUID().uuidString, date: Date(), body: .said(words))
        // Before anything it answers. One that joins a turn under way comes where that turn is by then.
        if !steers { state = .working; chat.put(said) }
        guard await link.send(message) else {
            if !steers { chat.remove(said.id); if state == .working { state = .ready } }
            return false
        }
        if steers { chat.put(said) }
        return true
    }

    /// Only what's under way: one that's quiet has nothing to stop, and the chat shouldn't say the person did.
    func interrupt() {
        guard state == .working else { return }
        Task { await link.interrupt() }
    }

    /// Only the very question the person saw: the program can have put another in its place since, under the same id.
    func answer(_ question: MakerQuestion, _ answer: MakerAnswer) {
        guard asked.contains(question) else { return }
        asked.removeAll { $0.id == question.id }
        Task { await link.answer(question.id, answer) }
    }

    func set(model: String, effort: String?) {
        (self.model, self.effort) = (model, effort)
        Task { await link.set(model: model, effort: effort) }
    }

    func set(mode: String) {
        self.mode = mode
        Task { await link.set(mode: mode) }
    }

    func close() async {
        closing = true
        await link.close()
        // Its last words are still on their way here. Whoever asked for this goes on once they're in, or without them.
        for _ in 0..<40 where state != .closed { try? await Task.sleep(nanoseconds: 25_000_000) }
        if state != .closed { take(.closed(problem: nil)) }
        chat.save()
    }
}
