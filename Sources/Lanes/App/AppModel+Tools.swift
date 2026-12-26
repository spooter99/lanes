import Foundation
import LanesCore
import LanesTools

/// What the agent that leads a project can do in Lanes (`lanes-tools`). It sees and touches the chats of
/// its own project, and nothing else.
extension AppModel {
    func answer(_ request: ToolRequest) async -> ToolReply {
        guard let id = leadDesk.conversation(request.secret), let lead = record(id), let project = project(lead.project), project.conversation == id, project.coordinates, !project.archived else {
            return ToolReply("This conversation doesn't lead a project in Lanes any more, so it has no chats to work with.", isError: true)
        }
        do {
            let words = switch try ToolAsk.read(request.tool, request.arguments) {
            case .listAgents: agents(for: project, lead)
            case .listChats(let resolved): await list(project, lead, resolved: resolved)
            case .startChat(let ask): try await start(ask, in: project, lead)
            case .readChat(let chat, let everything): try await read(find(chat, in: project), lead, everything: everything)
            case .messageChat(let chat, let message): try pass(message, to: find(chat, in: project), lead)
            case .stopChat(let chat): try stopWork(find(chat, in: project))
            case .resolveChat(let chat, let reopen): try resolve(find(chat, in: project), reopen: reopen)
            case .addFile(let file): try await add(file, to: project)
            case .waitForChats(let chats, let minutes): try await wait(for: chats.map { try find($0, in: project) }, in: project, lead, minutes: minutes)
            }
            return ToolReply(words)
        } catch let problem as ToolAsk.Problem {
            return ToolReply(problem.words, isError: true)
        } catch { return ToolReply("That didn't work: \(error.localizedDescription)", isError: true) }
    }

    /// The Claude account a project's Claude chats are with: its conversation's own, when Claude has that.
    private func claudeAccount(_ project: LanesProject, _ lead: SessionRecord) -> UUID? {
        guard !lead.hasClaude else { return account(lead.accountId)?.id }
        return account(for: project.worker.maker == .claude ? project.worker : .init(), in: project)
    }

    /// A conversation with one Claude account never goes to another, so its words don't either.
    func mayRead(_ record: SessionRecord, _ lead: UUID) -> Bool {
        guard let theirs = claudeBehind(record.id), let leading = self.record(lead) else { return true }
        return leading.hasClaude ? leading.accountId == theirs : project(record.project).flatMap { claudeAccount($0, leading) } == theirs
    }

    /// "[3f2a9c01]" in Lanes' own question, "3f2a9c01" in Claude Code's: a chat as the tools name it, by the name the person knows it by.
    func naming(_ words: String, in id: UUID) -> String {
        guard let project = projectLed(by: id) else { return words }
        return chats(in: project).reduce(words) { words, chat in
            guard words.contains(chat.id.short) else { return words }
            return ["[\(chat.id.short)]", "\"\(chat.id.short)\""].reduce(words) { $0.replacingOccurrences(of: $1, with: "“\(title(of: chat.id))”") }
        }
    }

    private func find(_ name: String, in project: LanesProject) throws -> SessionRecord {
        let chats = chats(in: project), id = name.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if let chat = chats.first(where: { $0.id.short == id || $0.id.uuidString.lowercased() == id }) { return chat }
        let named = chats.filter { title(of: $0.id).caseInsensitiveCompare(name) == .orderedSame }
        guard named.count == 1 else { throw ToolAsk.Problem("There's no chat “\(name)” in this project. list_chats has their ids.") }
        return named[0]
    }

    // MARK: Agents

    private static let makers: [String: Maker] = ["claude": .claude, "codex": .codex, "grok": .grok, "gemini": .google, "google": .google]

    /// Why an agent can't take a chat now; nil when it can.
    private func trouble(_ maker: Maker, _ project: LanesProject, _ lead: SessionRecord) -> String? {
        if maker == .claude {
            guard claudePath != nil else { return "isn't installed" }
            guard let account = claudeAccount(project, lead) else { return "has no account in this project" }
            return status(account).auth?.loggedIn == false ? "isn't signed in" : nil
        }
        guard preferences[maker].on else { return "is turned off in Lanes" }
        let status = crew.status(maker)
        return status.program == nil ? "isn't installed" : status.check.signedIn == false ? "isn't signed in" : nil
    }

    private func agents(for project: LanesProject, _ lead: SessionRecord) -> String {
        let lines = Maker.allCases.map { maker -> String in
            if let trouble = trouble(maker, project, lead) { return "- \(maker.name) \(trouble)." }
            let models = maker == .claude
                ? StartChoices.Model.allCases.map { MakerModel(id: $0.rawValue, name: $0.rawValue.capitalized, efforts: StartChoices.Effort.allCases.map { .init(id: $0.rawValue, name: $0.rawValue) }) }
                : crew.status(maker).check.models
            guard !models.isEmpty else { return "- \(maker.name) is ready." }
            return "- \(maker.name) is ready. Models:\n" + models.map { model in
                "  - \(model.id)" + (model.name.lowercased() == model.id.lowercased() ? "" : " (\(model.name))") + (model.isDefault ? ", its usual one" : "")
                    + (model.efforts.isEmpty ? "" : "; efforts: " + model.efforts.map(\.id).joined(separator: ", "))
            }.joined(separator: "\n")
        }
        return lines.joined(separator: "\n") + "\n\nThe project's usual agent for chats: \(name(of: project.worker))."
    }

    private func name(of agent: LanesProject.Agent) -> String {
        let details = [agent.model, agent.effort].compactMap { $0 }
        return agent.maker.name + (details.isEmpty ? "" : " (\(details.joined(separator: ", ")))")
    }

    // MARK: Chats

    /// How a chat is doing, in words.
    private func state(of id: UUID, _ items: [ChatItem]) -> String {
        if leadDesk.isInLine(id) { return "waits its turn" }
        switch activity(of: id) {
        case .needsYou: return "waits for the person"
        case .working: return "working"
        case _ where isBusy(id): return "starting"
        default: break
        }
        // It was still in line when Lanes was closed.
        if items.isEmpty, !isRunning(id) { return "not started; send it the whole task with message_chat" }
        return record(id)?.resolved == true ? "done with" : "done"
    }

    private func digest(_ record: SessionRecord, _ lead: SessionRecord) async -> ChatDigest {
        let agent = name(of: .init(maker: record.maker, model: record.model, effort: record.effort)), items = await allItems(record.id), state = state(of: record.id, items)
        guard mayRead(record, lead.id) else {
            return ChatDigest(id: record.id.short, title: title(of: record.id), agent: agent, state: state + "; it's with another Claude account, so only the person can read it", folder: record.folder)
        }
        let text = ChatReading.lastReply(items), changes = items.changedFiles
        await knowWork(of: record.id)
        if !isBusy(record.id), !leadDesk.isInLine(record.id) { heard(record, items) }
        return ChatDigest(id: record.id.short, title: title(of: record.id), agent: agent, state: state, asks: activity(of: record.id).needsYou ? waitingFor(record.id) : nil, lastWords: text, changes: changes, folder: folder(of: record.id)?.path ?? record.folder, work: work(of: record.id))
    }

    /// What's in its copy is looked at a moment after it's done: that's waited for, so what's said is true.
    private func knowWork(of id: UUID) async {
        guard let seat = together.run(of: id)?[seat: id], seat.hasCopy, seat.hasBegun, !isBusy(id) else { return }
        if let now = together.reading[id] { await now.value } else if seat.sum == nil { await readSeat(id) }
    }

    /// The project's agent knows this now, so it isn't told again.
    private func heard(_ record: SessionRecord, _ items: [ChatItem]) {
        guard let project = record.project, leadDesk.books[project] != nil else { return }
        leadDesk.change(project, at: place(of: project)) { $0.heard(record.id, mark: ChatReading.mark(items)) }
    }

    private func list(_ project: LanesProject, _ lead: SessionRecord, resolved: Bool) async -> String {
        let all = chats(in: project), shown = all.filter { resolved || !$0.resolved }
        guard !shown.isEmpty else { return all.isEmpty ? "The project has no chats yet." : "No open chats. \(all.count) \(all.count == 1 ? "is" : "are") marked as done with." }
        var out: [String] = []
        for record in shown.prefix(40) { out.append(await digest(record, lead).text) }
        if shown.count > 40 { out.append("and \(shown.count - 40) older ones") }
        if shown.count < all.count { out.append("\(all.count - shown.count) more marked as done with.") }
        return out.joined(separator: "\n\n")
    }

    private func start(_ ask: ToolAsk.Start, in project: LanesProject, _ lead: SessionRecord) async throws -> String {
        // Asked first: what's true of this moment comes after it.
        let wantsCopy = ask.ownCopy ?? project.ownCopies || ask.from != nil, why = wantsCopy ? await ProjectCopy.whyNot(folder(of: project), environment: makerEnvironment) : nil
        try mayStart(in: self.project(project.id) ?? project)
        var agent = project.worker
        if let name = ask.agent {
            guard let maker = Self.makers[name] else { throw ToolAsk.Problem("There's no agent “\(name)”. Choose one of: \(ToolList.agents.joined(separator: ", ")).") }
            if maker != agent.maker { agent = .init(maker: maker) }
        }
        if let trouble = trouble(agent.maker, project, lead) { throw ToolAsk.Problem("\(agent.maker.name) \(trouble), so it can't take a chat now. Tell the person: Settings > Other agents in Lanes is where that's put right.") }
        if agent.maker == .claude { agent.account = claudeAccount(project, lead) }
        try choose(ask, for: &agent)
        let origin = try ask.from.map { try find($0, in: project) }
        if let origin {
            guard mayRead(origin, lead.id) else { throw ToolAsk.Problem("“\(title(of: origin.id))” has another Claude account's work in it, so only the person can start a chat from it.") }
            if let why = whyNotFrom(origin.id, for: agent, in: project) { throw ToolAsk.Problem(why) }
        }
        let id = UUID(), room = hasRoom(in: project.id), before = banner, mode = try mode(for: agent, lead, inCopy: wantsCopy && why == nil)
        try give(in: project.id)
        if room { leadDesk.startsQuietly(id) }
        startChat(in: project, title: ask.title, message: LeadWords.message(ask.task), agent: agent, mode: mode.id, ownCopy: wantsCopy, from: origin?.id, id: id, waits: !room)
        guard record(id) != nil else {
            throw ToolAsk.Problem("The chat couldn't start. " + (banner == before ? "" : banner ?? ""))
        }
        if room { expect(id, in: project.id) }
        let place = origin.map { ", in a copy of its own with the work of “\(title(of: $0.id))”" }
            ?? why.map { ", in the project's folder itself (\($0.words))" } ?? (wantsCopy ? ", in its own copy of the project" : "")
        return room ? "Started “\(ask.title)” (chat \(id.short)) with \(agent.maker.name)\(place).\(mode.words) Lanes tells you here when it's done or needs something."
            : "“\(ask.title)” (chat \(id.short)) waits its turn: \(LeadDesk.mostAtWork) chats are at work. It starts by itself with \(agent.maker.name)\(place), and Lanes tells you here when it's done.\(mode.words)"
    }

    /// A mode for a chat its agent starts, when what's usual for it would be freer than that agent is itself; else nil.
    /// One that asks first, or only plans, can't have a chat do what it may not. `words` say so.
    private func mode(for agent: LanesProject.Agent, _ lead: SessionRecord, inCopy: Bool) throws -> (id: String?, words: String) {
        let known = modes(of: agent.maker), usual = usualMode(for: AgentPick(maker: agent.maker, account: agent.account)), most = freedom(of: lead)
        // Where Lanes isn't told, Claude Code goes by its settings files, which can say anything: then asking first is said.
        guard usual == nil || !known.isEmpty else { throw ToolAsk.Problem("Lanes is still finding out how \(agent.maker.name) works here. Try again in a moment.") }
        let wanted = usual.map { kind($0, known).freedom } ?? (agent.maker == .claude || inCopy ? MakerMode.Kind.edits.freedom : MakerMode.Kind.ask.freedom)
        guard wanted > most, let mode = known.filter({ $0.kind.freedom <= most }).max(by: { $0.kind.freedom < $1.kind.freedom }) ?? known.min(by: { $0.kind.freedom < $1.kind.freedom }) else { return (nil, "") }
        return (mode.id, usual == nil && mode.kind == .ask ? "" : " It works in “\(mode.name)”: a chat doesn't act more freely than you do here.")
    }

    /// How freely the project's agent acts now.
    private func freedom(of lead: SessionRecord) -> Int {
        guard lead.maker == .claude else {
            let session = crew.sessions[lead.id]
            return (session?.mode ?? lead.mode).map { kind($0, (session?.modes ?? []) + modes(of: lead.maker)) }?.freedom ?? MakerMode.Kind.ask.freedom
        }
        readMode(lead.id)
        let mode = chats[lead.id]?.mode ?? account(lead.accountId).flatMap { usualChoices(for: $0).mode } ?? .manual
        return kind(mode.flag, modes(of: .claude)).freedom
    }

    private func kind(_ mode: String, _ known: [MakerMode]) -> MakerMode.Kind { known.first { $0.id == mode }?.kind ?? (mode == PermissionMode.bypass.flag ? .never : .ask) }

    /// Its agent gives a chat something to do, if that isn't too much without a word from the person.
    private func give(in project: UUID) throws {
        var may = true
        leadDesk.change(project, at: place(of: project)) { may = $0.gives() }
        guard may else {
            throw ToolAsk.Problem("You've given your chats \(ReportBook.mostGiven) things to do since the person last said something here. Tell them how it stands and what you'd do next, and end your turn. Once they answer you can go on.")
        }
    }

    private func mayStart(in project: LanesProject) throws {
        guard !project.paused else { throw ToolAsk.Problem("The person has paused this project, so nothing starts in it now. Only they can resume it.") }
    }

    /// The model and effort it asked for, by the names they have.
    private func choose(_ ask: ToolAsk.Start, for agent: inout LanesProject.Agent) throws {
        let isClaude = agent.maker == .claude, models = crew.status(agent.maker).check.models
        if let asked = ask.model {
            let name = asked.lowercased()
            let found = isClaude ? StartChoices.Model.allCases.first { name.contains($0.rawValue) }?.rawValue : models.isEmpty ? asked : models.first { $0.id.lowercased() == name || $0.name.lowercased() == name }?.id
            guard let found else {
                let names = isClaude ? StartChoices.Model.allCases.map(\.rawValue) : models.map(\.id)
                throw ToolAsk.Problem("\(agent.maker.name) has no model “\(asked)”. It has: \(names.joined(separator: ", ")).")
            }
            (agent.model, agent.effort) = (found, nil)
        }
        guard let asked = ask.effort else { return }
        let offered = isClaude ? StartChoices.Effort.allCases.map(\.rawValue) : (models.first { $0.id == agent.model } ?? models.first(where: \.isDefault))?.efforts.map(\.id) ?? [asked]
        guard offered.contains(asked) else {
            throw ToolAsk.Problem(offered.isEmpty ? "That model has no efforts to choose from." : "There's no effort “\(asked)” there. Choose one of: \(offered.joined(separator: ", ")).")
        }
        agent.effort = asked
    }

    private func read(_ record: SessionRecord, _ lead: SessionRecord, everything: Bool) async throws -> String {
        guard mayRead(record, lead.id) else { throw ToolAsk.Problem("“\(title(of: record.id))” is with another Claude account, so it stays there. The person can open it.") }
        let items = await allItems(record.id), state = state(of: record.id, items), head = "“\(title(of: record.id))”, \(record.maker.name), \(state)"
        if !isBusy(record.id) { heard(record, items) }
        await knowWork(of: record.id)
        let work = work(of: record.id).flatMap { if case .folder = $0 { nil } else { $0.forAgent } }.map { "\n" + $0 } ?? ""
        guard !items.isEmpty else { return head + ". Nothing was said there yet." + work }
        if everything { return head + work + "\n\n" + ChatReading.everything(items) }
        guard let reply = ChatReading.lastReply(items) else { return head + ". Its agent hasn't said anything yet." }
        return head + (state == "working" ? ", so there may be more to come" : "") + "." + work + (work.isEmpty ? " " : "\n") + "Its agent said:\n\n" + reply
    }

    private func pass(_ message: String, to record: SessionRecord, _ lead: SessionRecord) throws -> String {
        let id = record.id, name = title(of: id)
        guard mayRead(record, lead.id) else { throw ToolAsk.Problem("“\(name)” is with another Claude account, so it stays there. The person can write to it.") }
        if let project = project(record.project) { try mayStart(in: project) }
        guard !Self.isCommand(message) else { throw ToolAsk.Problem("Commands like \(message.prefix(20)) are the person's to run. Say it in words.") }
        if let gone = copyGone(id) { throw ToolAsk.Problem(gone + " Start another chat for what's next.") }
        guard !openElsewhere(record) else { throw ToolAsk.Problem("“\(name)” is open in another program now, so Lanes can't write to it.") }
        // Another agent, perhaps another company's, takes over with the next message there: that one is the person's to send.
        guard chats[id]?.next == nil else { throw ToolAsk.Problem("The person has just chosen another agent for “\(name)”, which takes over when they write there. Leave it to them.") }
        if let project = record.project { try give(in: project) }
        let message = LeadWords.message(message)
        if record.resolved { updateRecord(id) { $0.resolved = false } }
        if leadDesk.isInLine(id) {
            chat(id).sent(message)
            chat(id).outbox.append(message)
            return "“\(name)” still waits its turn. It gets this with its task."
        }
        let asks = activity(of: id).needsYou, works = activity(of: id) == .working
        if !isRunning(id) { leadDesk.startsQuietly(id) }
        if !asks, !works, let project = record.project { expect(id, in: project) }
        passMessage(message, to: id)
        if record.maker != .claude, !isRunning(id) { throw ToolAsk.Problem("“\(name)” couldn't go on. " + (banner ?? "")) }
        return asks ? "Sent, but “\(name)” waits for the person's answer first. It reads this after that."
            : works ? "Sent. “\(name)” reads it at its next step." : "Sent. “\(name)” is on it, and Lanes tells you here when it's done."
    }

    private func stopWork(_ record: SessionRecord) throws -> String {
        let id = record.id, name = title(of: id)
        if leadDesk.leaveLine(id) != nil {
            chat(id).takeBackAll()
            return "“\(name)” is out of the line. message_chat starts it."
        }
        guard isBusy(id) || activity(of: id).needsYou else { return "“\(name)” isn't at work." }
        // A question on Claude Code's own screen takes Escape as an answer, so its program ends instead.
        if record.maker == .claude, activity(of: id) != .working { stop(id) } else { interrupt(id) }
        leadDesk.asked[id] = nil
        return "Stopped “\(name)”. What it did so far stays."
    }

    private func resolve(_ record: SessionRecord, reopen: Bool) throws -> String {
        let name = title(of: record.id)
        guard reopen || !(isBusy(record.id) || leadDesk.isInLine(record.id)) else { throw ToolAsk.Problem("“\(name)” is still at work. Wait until it's done, or stop it first.") }
        guard reopen || work(of: record.id)?.isWaiting != true else { throw ToolAsk.Problem("“\(name)” has work that isn't in the project yet. The person brings it in, or says it's done with, in Lanes.") }
        setResolved(record.id, !reopen)
        return reopen ? "“\(name)” is open again." : "“\(name)” is marked as done with."
    }

    // MARK: Files

    private func add(_ file: ToolAsk.File, to project: LanesProject) async throws -> String {
        let places = [folder(of: project).path, place(of: project.id).folder.path] + project.folders + chats(in: project).map { folder(of: $0.id)?.path ?? $0.folder }, files = place(of: project.id).files
        let name = try await Task.detached { try AgentFile.add(file.source, named: file.name, to: files, from: places) }.value
        return "Added “\(name)” to the project's files: \(files.appendingPathComponent(name).path)"
    }

    // MARK: Waiting

    private func wait(for chosen: [SessionRecord], in project: LanesProject, _ lead: SessionRecord, minutes: Double) async throws -> String {
        // Also those with something to say that hasn't been told yet.
        let unheard = Set(leadDesk.books[project.id]?.news.map(\.chat) ?? [])
        let ids = (chosen.isEmpty ? chats(in: project).filter { isBusy($0.id) || leadDesk.isInLine($0.id) || unheard.contains($0.id) } : chosen).map(\.id)
        guard !ids.isEmpty else { return "No chat is at work now." }
        let end = Date().addingTimeInterval(minutes * 60)
        func rests(_ id: UUID) -> Bool { !isBusy(id) && !leadDesk.isInLine(id) }
        while !ids.contains(where: rests), Date() < end { try await Task.sleep(nanoseconds: 500_000_000) }
        let rest = ids.filter(rests), others = ids.filter { !rests($0) }
        guard !rest.isEmpty else { return "The time is up, and \(ids.count == 1 ? "it's" : "they're all") still at work. End your turn: Lanes tells you here when one is done." }
        var out: [String] = []
        for record in rest.compactMap(record) { out.append(await digest(record, lead).text) }
        if !others.isEmpty { out.append("Still at work: " + others.map { "“\(title(of: $0))”" }.joined(separator: ", ") + ".") }
        return out.joined(separator: "\n\n")
    }
}

private extension ToolAsk.File {
    var name: String? { switch self { case .text(_, let name): name; case .copy(_, let name): name } }
    var source: AgentFile.Source { switch self { case .text(let words, _): .text(words); case .copy(let path, _): .file(path) } }
}
