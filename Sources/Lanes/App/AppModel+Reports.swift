import Foundation
import LanesCore
import LanesTools

/// Following a project's chats: what comes of them reaches its own conversation, and the next in line starts.
extension AppModel {
    func openLeadDesk() {
        for project in openProjects { leadDesk.load(project.id, at: place(of: project.id)) }
        leadDesk.open(paths.toolsSocket.path) { [weak self] request in await self?.answer(request) ?? ToolReply("Lanes is closing.", isError: true) }
        for record in records where record.leads && isRunning(record.id) && record.maker == .claude {
            // Kept running while Lanes was closed, with the tools it started with.
            let file = SharingCoordinator.mcpFile(paths: paths, sessionKey: record.id.uuidString)
            if let secret = MCPConfigBuilder.environment(of: ToolList.server, in: file)[ToolProgram.secretVariable] { leadDesk.know(secret, of: record.id) }
        }
        // What was at work and didn't go on without Lanes.
        for (project, book) in leadDesk.books {
            leadDesk.change(project, at: place(of: project)) { $0.cameBack() }
            for id in book.atWork where !isRunning(id) { leadDesk.change(project, at: place(of: project)) { $0.saw(id, .stopped) } }
            tellSoon(project)
        }
    }

    /// Something changed in how a conversation is doing.
    /// - Parameter how: how its turn ended, when its program says so.
    func noticed(_ id: UUID, _ how: MakerTurnEnd? = nil) {
        guard !isQuitting, let record = record(id), let project = project(record.project) else { return }
        adoptCopy(id)
        let activity = activity(of: id)
        guard !record.leads else {
            if activity == .working, chats[id]?.hasWaiting != true { leadDesk.change(project.id, at: place(of: project.id)) { $0.arrived() } }
            if !isRunning(id) { leadDesk.revoke(id) } else if isQuiet(id) { tellSoon(project.id) }
            return
        }
        let state: ReportBook.State = switch (activity, how) {
        case (.working, _): .working
        case (.needsYou, _): .waits
        case (_, .limit(let words, _)): .limit(words)
        case (_, .failed(let words)): .failed(words)
        case (_, .interrupted), (.stopped, _): .stopped
        default: .done
        }
        // Until it's seen at it, a chat that was just asked something isn't done.
        if state == .done, isBusy(id) { return }
        leadDesk.asked[id] = nil
        leadDesk.change(project.id, at: place(of: project.id)) { $0.saw(id, state) }
        startNext(in: project.id)
        tellSoon(project.id)
    }

    /// At work, or about to be.
    func isBusy(_ id: UUID) -> Bool {
        switch activity(of: id) {
        case .working: return true
        case .needsYou: return false
        default: break
        }
        if let asked = leadDesk.asked[id], Date().timeIntervalSince(asked) < 20 { return true }
        guard isRunning(id), let chat = chats[id] else { return false }
        return chat.hasWaiting
    }

    // MARK: In line

    func hasRoom(in project: UUID) -> Bool { records.lazy.filter { $0.project == project && !$0.leads && self.isBusy($0.id) }.count < LeadDesk.mostAtWork }

    func startNext(in project: UUID) {
        guard self.project(project)?.paused == false else { return }
        while let next = leadDesk.line.first(where: { $0.project == project }), hasRoom(in: project) {
            leadDesk.startsQuietly(next.id)
            startNow(next.id)
        }
    }

    /// Its turn has come, or the person doesn't want to wait for it.
    func startNow(_ id: UUID) {
        guard let next = leadDesk.leaveLine(id) else { return }
        expect(id, in: next.project)
        next.start()
    }

    /// It was just given something to do: whatever comes of that is news, also when it can't even start.
    func expect(_ id: UUID, in project: UUID) {
        leadDesk.asked[id] = Date()
        leadDesk.change(project, at: place(of: project)) { $0.saw(id, .working) }
    }

    // MARK: News for the project's conversation

    /// A report couldn't go to it after all.
    func newsCameBack(_ id: UUID) {
        guard let project = record(id)?.project, leadDesk.books[project] != nil else { return }
        leadDesk.change(project, at: place(of: project)) { $0.cameBack() }
    }

    /// The person said something in the project: its agent may go on by itself again for a while.
    func personSpoke(in id: UUID) {
        guard let project = record(id)?.project, leadDesk.books[project] != nil else { return }
        leadDesk.change(project, at: place(of: project)) { $0.personSpoke() }
    }

    /// Looks in a moment whether there's news to tell, so that what happens together is told together.
    func tellSoon(_ project: UUID) {
        guard leadDesk.books[project]?.news.isEmpty == false, leadDesk.due.insert(project).inserted else { return }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64((ReportBook.moment + 0.1) * 1_000_000_000))
            guard let self else { return }
            leadDesk.due.remove(project)
            await tell(project)
        }
    }

    /// Whether news can start a turn there now. It never goes in between the person's words and the answer.
    private func isFree(_ id: UUID) -> Bool {
        guard isQuiet(id), !crew.handing.contains(id) else { return false }
        if let chat = chats[id], chat.hasWaiting || chat.keysTaken || chat.next != nil { return false }
        return maker(of: id) == .claude ? canType(id) : crew.sessions[id]?.state == .ready && crew.sessions[id]?.needsSignIn == false
    }

    private func tell(_ id: UUID) async {
        guard !isQuitting, let project = project(id), project.reports, project.coordinates, !project.archived, !project.paused, let lead = project.conversation, let book = leadDesk.books[id], !book.news.isEmpty else { return }
        guard book.isDue() else {
            if !book.isHeld { tellSoon(id) }
            return
        }
        guard isFree(lead) else {
            // At rest, but something is in the way that doesn't say when it's over, like a menu.
            if isQuiet(lead) { tellSoon(id) }
            return
        }
        // Its own last turn didn't get through, at a limit say: more news would only end the same way.
        switch ChatReading.ending(await allItems(lead)) {
        case .failed, .limit: leadDesk.change(id, at: place(of: id)) { $0.hold() }
        default: await tellNow(project, lead, book.news)
        }
    }

    private func tellNow(_ project: LanesProject, _ lead: UUID, _ news: [ReportBook.News], waking: Bool = false) async {
        var all: [ReportBook.Telling] = []
        for one in news {
            guard let telling = await telling(one, to: lead) else {
                leadDesk.change(project.id, at: place(of: project.id)) { $0.saw(one.chat, .stopped) }
                continue
            }
            all.append(telling)
        }
        // Reading them took a moment: something may have gone on since.
        guard !all.isEmpty, waking || isFree(lead), news.allSatisfy({ leadDesk.books[project.id]?.news.contains($0) == true || !all.map(\.chat).contains($0.chat) }) else { tellSoon(project.id); return }
        var report: ProjectReport?
        leadDesk.change(project.id, at: place(of: project.id)) { report = $0.take(all) }
        guard let text = report?.text else { return }
        if maker(of: lead) == .claude { pass(text, toClaudeIn: lead); return }
        chat(lead).outbox.append(text)
        if crew.sessions[lead]?.isOpen == true { flushMaker(lead) } else if !openMaker(lead) { chat(lead).takeBackAll() }
    }

    /// One piece of news in words. nil when there's nothing to say after all.
    private func telling(_ news: ReportBook.News, to lead: UUID) async -> ReportBook.Telling? {
        guard let record = record(news.chat) else { return nil }
        let name = title(of: news.chat)
        func line(_ what: ProjectReport.What, _ words: String?, _ changed: String? = nil) -> ProjectReport.Line {
            // Another Claude account's conversation stays there: only that something happened is said.
            let ours = mayRead(record, lead)
            return .init(chat: news.chat.short, title: name, what: what, words: ours ? words : nil, changed: ours ? changed : nil)
        }
        if news.what == .waits { return .init(chat: news.chat, line: line(.waits, waitingFor(news.chat)), mark: nil) }
        let items = await allItems(news.chat), mark = ChatReading.mark(items)
        switch news.what == .finished ? ChatReading.ending(items) : news.what == .limit ? .limit(news.words ?? "") : .failed(news.words ?? "") {
        case .failed(let words): return .init(chat: news.chat, line: line(.failed, words), mark: mark)
        case .limit(let words): return .init(chat: news.chat, line: line(.limit, words), mark: mark)
        case .stopped: return nil
        default:
            let last = items.last { if case .text = $0.body { true } else { false } }
            let words: String? = if case .text(let text)? = last?.body { text } else { nil }
            let changed = items.changedFiles.counted.map { $0 + (together.run(of: news.chat)?[seat: news.chat]?.hasCopy == true ? ProjectReport.inCopy : "") }
            return .init(chat: news.chat, line: line(.finished, words, changed), mark: mark)
        }
    }

    /// How many chats have news that waits for the person: too many turns in a row, or the conversation isn't open.
    func newsWaiting(in id: UUID) -> Int {
        guard let record = record(id), record.leads, let project = project(record.project), project.reports, !project.paused, let book = leadDesk.books[project.id], !book.news.isEmpty,
              book.isHeld || (activity(of: id) == .stopped && chats[id]?.outbox.isEmpty != false) else { return 0 }
        return book.news.count
    }

    /// The person lets it through.
    func tellNow(in id: UUID) {
        guard let project = project(record(id)?.project), let news = leadDesk.books[project.id]?.news, !news.isEmpty else { return }
        personSpoke(in: id)
        Task { await tellNow(project, id, news, waking: true) }
    }
}
