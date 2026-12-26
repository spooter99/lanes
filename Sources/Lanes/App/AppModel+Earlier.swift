import Foundation
import LanesCore

/// The conversations another maker's program has saved on this Mac, as it listed them last.
struct EarlierList: Equatable {
    var list: [MakerConversation] = []
    var readAt: Date?
    var reading = false
    /// It didn't say, the last time it was asked.
    var silent = false
}

/// How reading a conversation begun outside Lanes went.
struct PastReading: Equatable {
    enum State: Equatable { case reading, read, openElsewhere, gone, failed(String) }
    var state: State
    var isCut = false
    /// Its program doesn't let Lanes see whether it's open somewhere else.
    var mayBeOpen = false
    var at = Date()
}

/// Conversations with the other makers' agents that weren't begun in Lanes: listing them, reading one, and
/// carrying it on in the same thread. Claude's are in Claude Code's own files (`readHistory`).
extension AppModel {
    // MARK: Listing

    /// Asks each agent's program what it has saved. It starts the program for a moment, so it's only done when the
    /// person looks for a conversation, and not again for a while.
    func readEarlier(_ only: Maker? = nil, olderThan age: TimeInterval = 180) {
        for maker in only.map({ [$0] }) ?? makersShown where preferences[maker].on && crew.status(maker).isReady {
            let known = crew.earlier[maker] ?? EarlierList()
            guard !known.reading, known.readAt.map({ Date().timeIntervalSince($0) >= age }) ?? true, let program = crew.status(maker).program, let engine = crew.engine(maker) else { continue }
            crew.earlier[maker, default: EarlierList()].reading = true
            Task {
                let found = await engine.earlier(program)
                var now = crew.earlier[maker] ?? EarlierList()
                (now.reading, now.readAt, now.silent) = (false, Date(), found == nil)
                if let found { now.list = found.sorted { $0.lastActive > $1.lastActive } }
                crew.earlier[maker] = now
            }
        }
    }

    /// Those that aren't in Lanes' own list, newest first.
    func earlier(of maker: Maker) -> [MakerConversation] {
        guard let list = crew.earlier[maker]?.list, !list.isEmpty else { return [] }
        let known = Set(records.compactMap { $0.threads[maker.rawValue] })
        return list.filter { !known.contains($0.id) }
    }

    // MARK: Reading one

    /// Puts it in Lanes' list and shows what was said. Nothing is sent, and its thread stays as it is.
    func openEarlier(_ conversation: MakerConversation, with maker: Maker) {
        if let known = records.first(where: { $0.threads[maker.rawValue] == conversation.id }) { show(known.id); return }
        guard let lane = maker.lane else { return }
        var record = SessionRecord(accountId: lane, name: ClaudeCommands.cleanSessionName(URL(fileURLWithPath: conversation.folder).folderName), folder: conversation.folder, conversationId: "",
                                   remoteControl: false, browserControl: false, createdAt: conversation.lastActive, lastStartedAt: conversation.lastActive, running: false)
        (record.maker, record.threads, record.mode) = (maker, [maker.rawValue: conversation.id], preferences[maker].mode)
        (record.autoTitle, record.asOf) = (TextSafety.clean(conversation.title), conversation.lastActive)
        addRecord(record)
        show(record.id)
    }

    /// Begun outside Lanes, with nothing said to it from here yet: what's shown is a copy of what its program has.
    func isOnlyRead(_ id: UUID) -> Bool { record(id)?.asOf != nil }

    /// Reads it again when it's looked at: it can have gone on where it was begun.
    func lookAtPast(_ id: UUID, olderThan age: TimeInterval = 120) async {
        // Another agent takes over: that sees to it, and what's written down for it must stay.
        if !crew.handing.contains(id) { await readPast(id, olderThan: age) }
    }

    func readPast(_ id: UUID, olderThan age: TimeInterval) async {
        if let under = crew.readingPasts[id] { await under.value }
        guard isOnlyRead(id), crew.pasts[id].map({ $0.state != .reading && Date().timeIntervalSince($0.at) >= age }) ?? true else { return }
        if let under = crew.readingPasts[id] { return await under.value }
        let task = Task { await self.readPastNow(id) }
        crew.readingPasts[id] = task
        await task.value
        crew.readingPasts[id] = nil
    }

    private func readPastNow(_ id: UUID) async {
        guard let record = record(id), let asOf = record.asOf, let thread = record.threads[record.maker.rawValue], let engine = crew.engine(record.maker) else { return }
        let maker = record.maker
        crew.pasts[id] = PastReading(state: .reading)
        if !crew.status(maker).looked { await findMaker(maker) }
        guard let program = crew.status(maker).program else {
            crew.pasts[id] = PastReading(state: .failed("\(maker.program) isn't installed. Settings > Agents shows how to get it."))
            return
        }
        let newest = crew.earlier[maker]?.list.first { $0.id == thread }
        let past = await engine.past(MakerConversation(id: thread, title: record.displayTitle, folder: record.folder, lastActive: newest?.lastActive ?? asOf), program)
        // Removed meanwhile, or somebody has it now.
        guard isOnlyRead(id) else { crew.pasts[id] = nil; return }
        switch past.trouble {
        case .gone?: crew.pasts[id] = PastReading(state: .gone)
        case .failed(let words)?: crew.pasts[id] = PastReading(state: .failed(words))
        case nil:
            let chat = sharedChat(id)
            await chat.load()
            await chat.replace(past.items)
            if let last = past.items.last?.date, last > asOf { updateRecord(id) { ($0.asOf, $0.lastStartedAt) = (last, last) } }
            crew.pasts[id] = PastReading(state: past.isOpenElsewhere == true ? .openElsewhere : .read, isCut: past.isCut, mayBeOpen: past.isOpenElsewhere == nil)
        }
    }

    // MARK: Carrying it on

    /// Before the first message from here goes: what was said since it was read, and whether its own program has it
    /// open. Two programs writing to one conversation don't hear each other.
    func carryOnPast(_ id: UUID) {
        openSoon(id) { await self.readPast(id, olderThan: 3) } _: {
            guard let record = self.record(id), !self.crew.handing.contains(id) else { return false }
            // Another agent has it by now.
            guard record.asOf != nil else { return true }
            switch self.crew.pasts[id]?.state {
            case .read?: break
            case .openElsewhere?:
                self.banner = "\(record.maker.name) has “\(self.title(of: id))” open somewhere else now, like Terminal or its own app. Close it there first, so two don't write to it at once."
                return false
            default: return false
            }
            self.updateRecord(id) { $0.asOf = nil }
            guard self.openMaker(id) else {
                // Its folder is gone, say. It's still only read.
                self.updateRecord(id) { $0.asOf = record.asOf }
                return false
            }
            self.crew.pasts[id] = nil
            return true
        }
    }
}
