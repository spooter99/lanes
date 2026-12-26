import AppKit
import LanesCore

/// Conversations with the other makers' agents, and handing one from one agent to another.
extension AppModel {
    // MARK: Their programs

    /// Who has the conversation now. A terminal has nobody.
    func maker(of id: UUID) -> Maker { record(id)?.maker ?? .claude }

    /// Whether a program runs in it: Claude Code or a shell in its terminal, or another maker's.
    func isRunning(_ id: UUID) -> Bool {
        if maker(of: id) != .claude { return crew.sessions[id]?.isOpen == true }
        return terminals[id]?.isRunning == true
    }

    /// The makers the person uses beside Claude: turned on, and either ready here or with conversations.
    var makersShown: [Maker] {
        Maker.others.filter { maker in preferences[maker].on && (crew.status(maker).isReady || records.contains { $0.accountId == maker.lane }) }
    }

    /// The person's own environment, as their terminal has it, for another maker's program.
    var makerEnvironment: [String: String] {
        MakerLocator.environment(from: LaunchEnvironment.build(.init(
            lanesEnvironment: ProcessInfo.processInfo.environment, shellEnvironment: shellEnvironment, home: paths.home, userName: ProcessInfo.processInfo.userName,
            folder: .standard, browser: .systemDefault, browserScript: nil, claudeExecutable: nil, localeIdentifier: Self.localeIdentifier, appVersion: appVersion)).variables)
    }

    /// Looks for the makers' programs, and asks each about its sign-in, models and limits.
    func findMakers() async {
        if crew.statuses.isEmpty, let data = try? Data(contentsOf: paths.makersFile), let saved = try? JSONDecoder().decode([String: MakerCheck].self, from: data) {
            for (name, check) in saved { if let maker = Maker(rawValue: name) { crew.statuses[maker] = MakerStatus(check: check) } }
        }
        await withTaskGroup(of: Void.self) { group in
            for maker in Maker.others where preferences[maker].on { group.addTask { await self.findMaker(maker) } }
        }
    }

    func findMaker(_ maker: Maker) async {
        let environment = makerEnvironment, home = paths.home, picked = preferences[maker].path
        let program = await MakerLocator.locate(maker, home: home, override: picked, environment: environment, onlyAtHome: home.path != NSHomeDirectory())
        crew.statuses[maker, default: MakerStatus()].program = program
        crew.statuses[maker, default: MakerStatus()].looked = true
        if program != nil { await checkMaker(maker) }
    }

    /// Asks a maker's program about itself. No conversation, and nothing goes to a model.
    func checkMaker(_ maker: Maker, olderThan age: TimeInterval = 0) async {
        let now = crew.status(maker)
        guard let program = now.program, !now.checking, let engine = crew.engine(maker), now.checkedAt.map({ Date().timeIntervalSince($0) >= age }) ?? true else { return }
        crew.statuses[maker]?.checking = true
        var check = await engine.check(program)
        // It didn't say this time: its models are still the ones it had.
        if check.models.isEmpty { check.models = now.check.models }
        if check.modes.isEmpty { check.modes = now.check.modes }
        crew.statuses[maker]?.check = check
        crew.statuses[maker]?.checkedAt = Date()
        crew.statuses[maker]?.checking = false
        saveMakers()
    }

    /// Installed, signed in or out, or updated: what waited for that goes on.
    func makerChanged(_ maker: Maker) async {
        await findMaker(maker)
        guard crew.status(maker).check.signedIn != false else { return }
        for session in crew.open where session.maker == maker && session.needsSignIn { restart(session.id) }
    }

    private func saveMakers() {
        // Without its trouble, if it had any: that's only true now, and in its program's own words, which can name anything.
        let saved = Dictionary(uniqueKeysWithValues: crew.statuses.map { maker, status in var check = status.check; check.problem = nil; return (maker.rawValue, check) })
        guard let data = try? JSONEncoder().encode(saved) else { return }
        try? PrivateFile.write(data, to: paths.makersFile)
    }

    // MARK: Opening

    /// What was said in a conversation another maker had a part in.
    func sharedChat(_ id: UUID) -> SharedChat {
        if let known = crew.chats[id] { return known }
        let made = SharedChat(file: paths.chatsDirectory.appendingPathComponent("\(id.uuidString).jsonl")) { [weak self] in self?.record(id).map { ($0.maker, $0.since) } }
        crew.chats[id] = made
        return made
    }

    /// Starts a new conversation with another maker's agent.
    @discardableResult
    func startMaker(_ maker: Maker, folder: URL, name: String? = nil, message: String? = nil, model: String? = nil, effort: String? = nil, mode: String? = nil,
                    beside: UUID? = nil, together: UUID? = nil, project: UUID? = nil, leads: Bool = false, onlyLooks: Bool = false, id: UUID = UUID(), copying run: TogetherRun? = nil, waits: Bool = false) -> SessionRecord? {
        guard let lane = maker.lane, crew.status(maker).program != nil else {
            banner = "\(maker.program) isn't on this Mac yet. Settings > Other agents shows how to get it."
            return nil
        }
        let usual = preferences[maker]
        var record = SessionRecord(id: id, accountId: lane, name: ClaudeCommands.cleanSessionName(folder.folderName), folder: folder.path, conversationId: "",
                                   remoteControl: false, browserControl: false, running: false)
        record.maker = maker
        record.model = model ?? usual.model
        record.effort = effort ?? (model == nil ? usual.effort : nil)
        record.mode = mode ?? usual.mode
        record.customTitle = name.map(ClaudeCommands.cleanSessionName).flatMap { $0.isEmpty ? nil : $0 }
        (record.beside, record.together, record.project, record.leads) = (beside, run?.id ?? together, project, leads)
        record.onlyLooks = onlyLooks
        addRecord(record)
        if let run { self.together.add(run) }
        if waits, let project {
            updateRecord(id) { $0.running = false }
            let words = message ?? ""
            chat(id).sent(words)
            chat(id).outbox = [words]
            drafts.save()
            if record.customTitle == nil, let title = MakerTitle.from(words) { updateRecord(id) { $0.autoTitle = title } }
            leadDesk.lineUp(id, project: project) { [weak self] in if self?.openMaker(id) == false { self?.chat(id).takeBackAll() } }
            return self.record(id)
        }
        // Its copy is made for its first message: until there's one, nothing is opened either.
        if run != nil, message?.contains(where: { !$0.isWhitespace }) != true {
            updateRecord(id) { $0.running = false }
            showStarted(id)
            return self.record(id)
        }
        guard openMaker(record.id) else { forget(record.id); return nil }
        if let message = message?.trimmingCharacters(in: .whitespacesAndNewlines), !message.isEmpty { sendToMaker(message, in: record.id) }
        return self.record(record.id)
    }

    /// Opens the maker's program for a conversation, carrying on with its own thread when it has one.
    /// False when it can't, and the window says why.
    /// - Parameter takesOver: it was just given the conversation. While one changes hands, nobody else opens in it.
    @discardableResult
    func openMaker(_ id: UUID, takesOver: Bool = false) -> Bool {
        guard takesOver || !crew.handing.contains(id) else { return false }
        if crew.sessions[id]?.isOpen == true { return true }
        guard !isQuitting, let record = record(id), record.maker != .claude, let engine = crew.engine(record.maker) else { return false }
        guard preferences[record.maker].on else {
            banner = "\(record.maker.name) is turned off, so “\(title(of: id))” can't go on with it. Turn it on in Settings > Agents."
            return false
        }
        // An update can have put it somewhere else since: it's looked for again.
        if let known = crew.status(record.maker).program, !FileManager.default.isExecutableFile(atPath: known.path) {
            crew.statuses[record.maker]?.program = nil
            crew.statuses[record.maker]?.looked = false
        }
        // Begun outside Lanes: first, how it is there now.
        if record.asOf != nil { carryOnPast(id); return true }
        guard let program = crew.status(record.maker).program else {
            // Lanes has only just opened and is still looking for it: this waits until it has.
            guard crew.status(record.maker).looked else {
                openSoon(id) { await self.findMaker(record.maker) } _: { self.openMaker(id) }
                return true
            }
            banner = "\(record.maker.program) isn't installed, so “\(title(of: id))” can't go on with it. Settings > Other agents shows how to get it."
            return false
        }
        if startsWithCopy(id, { [weak self] _ in self?.openMaker(id) ?? false }) { return true }
        if let gone = copyGone(id) { banner = gone; return false }
        // The copy Claude Code made for it, when Claude had it before.
        let folder = ownCopy(of: id)?.path ?? record.folder
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder, isDirectory: &isFolder), isFolder.boolValue else {
            banner = "The folder \(paths.displayPath(URL(fileURLWithPath: folder))) isn't there any more, so “\(title(of: id))” can't go on."
            return false
        }
        var start = MakerStart(folder: folder, conversation: record.threads[record.maker.rawValue], model: record.model, effort: record.effort, mode: record.mode, onlyLooks: record.onlyLooks)
        start.trust = ProjectTrust(file: paths.trustFile)
        if let project = projectStart(record) {
            start.instructions = try? String(contentsOf: project.brief, encoding: .utf8)
            (start.folders, start.tools) = (project.own + project.folders, project.tools)
        }
        let session = MakerSession(id: id, maker: record.maker, folder: URL(fileURLWithPath: folder, isDirectory: true), chat: sharedChat(id), start: start,
                                   link: engine.open(program, start))
        session.onEvent = { [weak self] session, event in self?.heard(event, from: session) }
        crew.sessions[id] = session
        updateRecord(id) { $0.running = true; $0.asleep = false; $0.lastStartedAt = Date() }
        Task {
            // What was said before comes first.
            await session.chat.load()
            session.listen()
        }
        showStarted(id)
        updatePower()
        return true
    }

    /// Opens it once something else has been seen to. When that was for a message the person took back meanwhile, it stays closed.
    func openSoon(_ id: UUID, after ready: @escaping () async -> Void, _ open: @escaping () -> Bool) {
        guard crew.opening.insert(id).inserted else { return }
        let hasWords = chats[id]?.outbox.isEmpty == false
        Task {
            await ready()
            crew.opening.remove(id)
            if hasWords, chats[id]?.outbox.isEmpty != false { return }
            if !open() { takeBackAll(id) }
        }
    }

    private func heard(_ event: MakerEvent, from session: MakerSession) {
        let id = session.id
        guard crew.sessions[id] === session else { return }
        switch event {
        case .started(let conversation):
            // It couldn't find its own thread any more: what was said is told to it again.
            if let known = record(id)?.threads[session.maker.rawValue], !known.isEmpty, known != conversation { session.isAfresh = true }
            updateRecord(id) { $0.threads[session.maker.rawValue] = conversation }
            flushMaker(id)
        case .models(let list, _, _):
            if !list.isEmpty, crew.status(session.maker).check.models != list { crew.statuses[session.maker]?.check.models = list; saveMakers() }
            if crew.status(session.maker).check.signedIn != true { crew.statuses[session.maker]?.check.signedIn = true }
            updateRecord(id) { ($0.model, $0.effort) = (session.model, session.effort) }
        case .modes(let list, _):
            // One that may only look has no other mode: that's about this conversation, not about its agent.
            if !list.isEmpty, record(id)?.onlyLooks != true, crew.status(session.maker).check.modes != list { crew.statuses[session.maker]?.check.modes = list }
            updateRecord(id) { $0.mode = session.mode }
        case .limits(let limits):
            // Said again with every turn, and the sidebar and every chat look at it.
            guard crew.status(session.maker).check.limits != limits else { return }
            crew.statuses[session.maker]?.check.limits = limits
            saveMakers()
        case .title(let title):
            let clean = TextSafety.clean(title).trimmingCharacters(in: .whitespacesAndNewlines)
            // In a chat that changed hands, the name it had stays.
            if !clean.isEmpty, let record = record(id), !record.hasClaude || record.autoTitle == nil { updateRecord(id) { $0.autoTitle = String(clean.prefix(120)) } }
        case .asks(let question):
            markWaiting(id, since: Date())
            guard preferences.notifyWaiting, !isFrontmost(id) else { break }
            tell(id, "\(title(of: id)) \(question.kind == .choice ? "has a question" : "needs your permission")." + ((question.detail ?? question.parts.first?.text).map { "\n" + String($0.prefix(200)) } ?? ""))
        case .settled: if session.asked.isEmpty { markWaiting(id, since: nil) }
        case .began: worked(id, "working")
        case .ended(let how):
            markWaiting(id, since: nil)
            updateRecord(id) { $0.lastStartedAt = Date() }
            let took = worked(id, "done"), last = session.chat.items.last { if case .text = $0.body { return true } else { return false } }
            if case .text(let words)? = last?.body { setOutcome(id, ChatGlance.line(words)) }
            if how != .interrupted, !isFrontmost(id) {
                markFinished(id)
                if preferences.notifyFinished, let took, took > worthSaying, !endsTogether(id) { tell(id, "\(title(of: id)) " + (how == .done ? "finished." : "stopped.") + (outcome(id).map { "\n" + $0 } ?? "")) }
            }
            flushMaker(id)
        case .signInNeeded:
            crew.statuses[session.maker]?.check.signedIn = false
            takeBackAll(id)
            markWaiting(id, since: Date())
            if preferences.notifyWaiting, !isFrontmost(id) { tell(id, "\(title(of: id)) needs you to sign in to \(session.maker.program).") }
        // Read there and then it goes by itself; from anywhere else it says which conversation it's about.
        case .notice(let words): if isFrontmost(id) { passingNote(words) } else { banner = "“\(title(of: id))”: \(words)" }
        case .closed:
            if !isQuitting { updateRecord(id) { $0.running = false } }
            // Written to while it was closing: it opens again for that.
            if crew.reopening.remove(id) == nil || crew.handing.contains(id) || !openMaker(id) { takeBackAll(id) }
            markWaiting(id, since: nil)
            // It fell over in the middle of something: whoever waits for that should hear.
            if let problem = session.problem, let took = worked(id, "done"), took > worthSaying, preferences.notifyFinished, !isFrontmost(id), !endsTogether(id) { tell(id, "\(title(of: id)) stopped.\n\(problem)") }
        case .commands(let list): together.remember(list, of: session.maker); return
        case .history, .item, .words, .output, .doing, .todos, .context: return
        }
        switch event {
        case .ended(let how): noticed(id, how)
        case .closed(let problem): noticed(id, problem.map { .failed($0) })
        default: noticed(id)
        }
        updatePower()
        togetherNews(id)
    }

    private func tell(_ id: UUID, _ words: String) {
        Notifier.shared.notify(title: maker(of: id).name, body: Redaction.text(words), session: id, sound: preferences.notifySound)
    }

    // MARK: Talking

    /// Sends a message to the agent that has the conversation, or to the one chosen to take over with it.
    func sendToMaker(_ text: String, in id: UUID, fromPerson: Bool = true) {
        let chat = chat(id)
        chat.sent(text)
        if record(id)?.customTitle == nil, record(id)?.autoTitle == nil, let title = MakerTitle.from(MessageFiles.split(LeadWords.words(in: text)).text) { updateRecord(id) { $0.autoTitle = title } }
        let next = fromPerson ? chat.next : nil
        if fromPerson { chat.next = nil }
        // While it changes hands, what's said waits for whoever has it then, or for the one chosen since.
        if crew.handing.contains(id) || next.map({ $0.maker != maker(of: id) }) == true {
            chat.passing.append(.init(text: text, to: next))
            // Out of the box, and with nobody yet: from here on it's kept, whatever happens to Lanes.
            drafts.save()
            if crew.handing.insert(id).inserted { Task { await passOn(id) } }
            return
        }
        chat.outbox.append(text)
        drafts.save()
        guard let session = crew.sessions[id], session.isOpen else {
            if !openMaker(id) { chat.takeBackAll() }
            return
        }
        // The card over the box says so: the words stay there until it's signed in.
        if session.needsSignIn { chat.takeBackAll() } else if session.closing { crew.reopening.insert(id) } else { flushMaker(id) }
    }

    /// What the person said last, when an error is all that came of it: nil when there's nothing of theirs to send again.
    func toTryAgain(_ id: UUID) -> String? {
        guard maker(of: id) != .claude, crew.sessions[id]?.state != .working, !crew.handing.contains(id) else { return nil }
        let items = sharedChat(id).items
        guard case .note(.error)? = items.last?.body else { return nil }
        for item in items.reversed() {
            if case .user(let text, _) = item.body { return text }
            // News Lanes told it is told again by itself.
            if case .note(.report) = item.body { return nil }
        }
        return nil
    }

    func tryAgain(_ id: UUID) { if let words = toTryAgain(id) { sendMessage(words, to: id) } }

    /// Gives the program what waits for it: at once when it's free, and into the turn under way when it takes that.
    func flushMaker(_ id: UUID) {
        guard let session = crew.sessions[id], session.isOpen, !session.closing, session.state != .starting, !session.needsSignIn,
              let chat = chats[id], !chat.outbox.isEmpty, !chat.keysTaken, !crew.handing.contains(id) else { return }
        chat.keysTaken = true
        let text = chat.outbox.removeFirst()
        chat.going = text
        Task {
            await session.chat.load()
            let parts = MessageFiles.split(fromItsCopy(text, id)), items = session.chat.items, maker = session.maker, folder = session.folder.path, afresh = session.isAfresh
            // The first thing it hears after taking over is what happened before; beside another conversation, what's new there.
            let tells = afresh || (!session.isTold && Handover.isNew(maker, to: items))
            let words = tells ? await Task.detached { Handover.message(items, to: maker, folder: folder, words: parts.text, afresh: afresh) }.value
                : await besideWords(parts.text, for: id)
            let at = Date(), went = await session.send(text, as: MakerMessage(words, files: parts.files))
            if went { await session.chat.saved() }
            (chat.keysTaken, chat.going) = (false, nil)
            guard went else {
                // There won't be a turn for it any more: it goes back in the box. (One that's changing hands takes it along.)
                guard crew.handing.contains(id) || (crew.sessions[id] === session && session.isOpen && !session.closing && !session.needsSignIn) else { chat.takeBack(text); return }
                chat.outbox.insert(text, at: 0)
                // It has nothing to do, and still didn't take it: it's changing something, like its model.
                guard session.state == .ready else { return }
                try? await Task.sleep(nanoseconds: 250_000_000)
                flushMaker(id)
                return
            }
            // Written down as said, and only then out of the box: if Lanes falls over now, it's in one of the two.
            chat.arrived(text)
            drafts.save()
            if tells { (session.isAfresh, session.isTold) = (false, true) }
            if record(id)?.beside != nil { updateRecord(id) { $0.heard = at } }
            flushMaker(id)
            // A quick one has answered by now, and while this message counted as waiting, that didn't count as done.
            guard chat.going == nil, isQuiet(id) else { return }
            noticed(id)
            togetherNews(id)
        }
    }

    /// What waits for an agent that can't take it goes back in the box. While the conversation changes hands, that's seen to there.
    private func takeBackAll(_ id: UUID) { if !crew.handing.contains(id) { chats[id]?.takeBackAll() } }

    // MARK: Words for Claude

    /// Claude gets a message with what it missed while others had the conversation, or with what's new in the one it helps beside.
    func pass(_ text: String, toClaudeIn id: UUID) {
        guard let record = record(id), record.isShared || record.beside != nil else { sendWhenReady(text, to: id); return }
        chat(id).passing.append(.init(text: text))
        drafts.save()
        Task { await catchUp(id) }
    }

    private func catchUp(_ id: UUID) async {
        let chat = chat(id)
        guard crew.catchingUp.insert(id).inserted else { return }
        defer { crew.catchingUp.remove(id) }
        while let one = chat.passing.first, !crew.handing.contains(id), !isQuitting, let record = record(id) {
            let words = await forClaude(one.text, record)
            // Taken back meanwhile, or another agent takes over: that's seen to there.
            guard chat.passing.first?.id == one.id, !crew.handing.contains(id), !isQuitting else { continue }
            chat.passing.removeFirst()
            sendWhenReady(words, to: id)
        }
    }

    private func forClaude(_ text: String, _ record: SessionRecord) async -> String {
        let parts = MessageFiles.split(text)
        var words = parts.text
        if record.beside != nil {
            words = await besideWords(words, for: record.id)
            updateRecord(record.id) { $0.heard = Date() }
        }
        if record.isShared {
            let shared = sharedChat(record.id), saved = hasSaved(record)
            await shared.load()
            // It took over and hasn't been told yet (the message came back to the box, or Lanes was closed), or its own file is gone.
            let hasHeard = await claudesPart(record).contains { if case .user = $0.body { true } else { false } }
            if !saved || (Handover.isNew(.claude, to: shared.items) && !hasHeard) { words = await handover(shared.items, to: .claude, record, words, afresh: !saved) }
        }
        return MessageFiles.join(words, files: parts.files)
    }

    private func handover(_ items: [ChatItem], to maker: Maker, _ record: SessionRecord, _ words: String, afresh: Bool) async -> String {
        await Task.detached { Handover.message(items, to: maker, folder: record.folder, words: words, afresh: afresh) }.value
    }

    /// Claude Code has a file for the conversation, so it can go on with it.
    func hasSaved(_ record: SessionRecord) -> Bool {
        guard record.hasClaude, let account = account(record.accountId) else { return false }
        return ClaudeSessionFiles.hasTranscript(configFolder: account.folder.url(home: paths.home), conversationId: record.conversationId)
    }

    /// Where a conversation other agents had a part in shows from.
    func sharedPart(_ id: UUID) -> ChatStore.SharedPart? {
        guard let record = record(id), record.isShared || !record.hasClaude else { return nil }
        return .init(chat: sharedChat(id), maker: record.maker, since: record.since, session: crew.sessions[id])
    }

    // MARK: Changing hands

    /// The agent that has it now stops, and the next one gets the conversation with this message.
    func handOver(_ id: UUID, to next: MakerChoice, saying text: String) async {
        chat(id).passing.append(.init(text: text, to: next))
        if crew.handing.insert(id).inserted { await passOn(id) }
    }

    /// Sees to everything that was said since another agent was asked to take over, one after the other. Until
    /// that's done nothing else starts in the conversation: two programs never have it.
    private func passOn(_ id: UUID) async {
        let chat = chat(id)
        while let one = chat.passing.first, record(id) != nil, !isQuitting {
            if let next = one.to, next.maker != maker(of: id) { await give(one, next, in: id); continue }
            chat.passing.removeFirst()
            if let next = one.to { set(next, in: id) }
            chat.outbox.append(one.text)
        }
        crew.handing.remove(id)
        if chat.next?.maker == maker(of: id) { chat.next = nil }
        guard !isQuitting else { return }
        // Whoever has it now gets what waits; one whose copy is still being made, when that's there.
        if !isMakingCopy(id) {
            if maker(of: id) == .claude {
                if terminals[id]?.isRunning == true { flushOutbox(id) } else { chat.takeBackAll(); await takeBackUnheard(id) }
            } else if let session = crew.sessions[id], session.isOpen, !session.needsSignIn { flushMaker(id) } else { chat.takeBackAll() }
        }
        noticed(id)
        togetherNews(id)
    }

    /// One handover. Until the agent that has the conversation has ended, the person can take the message back
    /// or stop, and it stays where it is.
    private func give(_ message: ChatStore.Passing, _ chosen: MakerChoice, in id: UUID) async {
        guard let before = record(id) else { return }
        let chat = chat(id), shared = sharedChat(id)
        func wanted() -> MakerChoice? { isQuitting ? nil : chat.passing.first { $0.id == message.id }?.to }
        func refuse(_ why: String) {
            guard wanted() != nil else { return }
            banner = why
            chat.takeBackPassing()
            chat.next = chosen
        }
        guard mayHave(chosen, before) else { chat.takeBackPassing(); return }
        await shared.load()
        // All of it goes along, also when it was only opened a moment ago.
        await readPast(id, olderThan: 3)
        if before.asOf != nil, shared.items.isEmpty { refuse("What was said in “\(title(of: id))” couldn't be read, so \(chosen.maker.name) would know nothing of it."); return }
        // Before anything stops: nobody's left with a conversation the next one can't take.
        if let why = await whyNot(chosen, before) { refuse(why); return }
        guard wanted() != nil else { return }
        // Whoever has it now ends first.
        if before.maker == .claude {
            guard await closeClaude(id) else { refuse("Claude Code didn't stop in “\(title(of: id))”, so it still has the conversation."); return }
        } else if let session = crew.sessions[id] {
            session.interrupt()
            await session.close()
            // Whether a message it was just being given has reached it shows by now.
            for _ in 0..<40 where chat.going != nil { try? await Task.sleep(nanoseconds: 25_000_000) }
            crew.sessions[id] = nil
        }
        let part = before.maker == .claude ? await claudesPart(before) : []
        guard let next = wanted() else { return }
        let account = next.maker == .claude ? claudeAccount(next, before).flatMap(account) : nil
        guard next.maker != .claude || account != nil else { refuse("There's no Claude account signed in to take “\(title(of: id))” over."); return }

        // From here on it's the next one's, also when the person stops it now: then only the message stays.
        for item in part { shared.put(item.ended) }
        // What was said to it and never reached it is part of the conversation: the next one reads it there.
        for one in unheard(chat, part + shared.items, before.maker) { shared.put(ChatItem(id: "said-" + UUID().uuidString, date: one.date, body: .said(one.text))) }
        // Until that's on the disk they're in the box again if Lanes ends, but nobody can take them back any more.
        chat.settling = (chat.inPrompt.map { [$0.text] } ?? []) + chat.outbox
        (chat.outbox, chat.inPrompt) = ([], nil)
        var from = before.maker
        if let last = shared.items.last, case .note(.handover(let earlier, _)) = last.body {
            // The one that has it never got to say or hear anything, so it's as if it never had it.
            shared.remove(last.id)
            from = earlier
        }
        let hasWords = shared.items.contains { if case .note = $0.body { false } else { true } }
        if hasWords, from != next.maker { shared.put(ChatItem(id: "handover-" + UUID().uuidString, date: Date(), body: .note(.handover(from: from, to: next.maker)))) }
        await shared.saved()
        updateRecord(id) {
            $0.maker = next.maker
            // It never had it before: from now on it belongs to this account.
            if let account, !before.hasClaude || !before.hasConversation {
                ($0.accountId, $0.conversationId) = (account.id, UUID().uuidString.lowercased())
                ($0.remoteControl, $0.browserControl) = (startsRemote(account.id), account.browserControl)
            }
            ($0.model, $0.effort, $0.mode) = (next.model, next.effort, next.maker == .claude ? nil : preferences[next.maker].mode)
            ($0.since, $0.asOf) = (Date(), nil)
            // It had a part in it, also when its program never said which conversation this is.
            if hasWords, $0.threads[before.maker.rawValue] == nil { $0.threads[before.maker.rawValue] = before.maker == .claude ? before.conversationId : "" }
            $0.lastStartedAt = Date()
        }
        chat.settling = []
        drafts.save()
        crew.pasts[id] = nil
        guard wanted() != nil else { return }
        var words = message.text
        if next.maker == .claude, let record = record(id) {
            let parts = MessageFiles.split(words)
            words = MessageFiles.join(await handover(shared.items, to: .claude, record, parts.text, afresh: !hasSaved(record)), files: parts.files)
            guard wanted() != nil else { return }
        }
        chat.passing.removeAll { $0.id == message.id }
        chat.outbox.insert(words, at: 0)
        func open() -> Bool { next.maker == .claude ? openClaude(id, model: next.model, effort: next.effort) : openMaker(id, takesOver: true) }
        // It took a moment, and the person may be somewhere else by now.
        if !(selectedSessions.contains(id) || chatsInPanes.contains(id) || poppedOut.contains(id) ? open() : keepingTheScreen(open)) { chat.takeBackAll() }
    }

    /// Why this agent can't take a conversation over now; nil when it can, as far as Lanes knows.
    private func whyNot(_ next: MakerChoice, _ record: SessionRecord) async -> String? {
        let id = record.id, folder = ownCopy(of: id)?.path ?? record.folder
        // Never in the project itself instead.
        if let gone = copyGone(id) { return gone }
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder, isDirectory: &isFolder), isFolder.boolValue else {
            return "The folder \(paths.displayPath(URL(fileURLWithPath: folder))) isn't there any more, so “\(title(of: id))” can't go on with \(next.maker.name)."
        }
        guard next.maker == .claude else {
            guard preferences[next.maker].on else { return "\(next.maker.name) is turned off. Turn it on in Settings > Agents." }
            func isHere() -> Bool { crew.status(next.maker).program.map { FileManager.default.isExecutableFile(atPath: $0.path) } ?? false }
            if !isHere() { await findMaker(next.maker) } else if crew.status(next.maker).check.signedIn == false { await checkMaker(next.maker) }
            if !isHere() { return "\(next.maker.program) isn't on this Mac any more. Settings > Agents shows how to get it." }
            return crew.status(next.maker).check.signedIn == false ? "\(next.maker.program) is signed out. Sign in in Settings > Agents, then send this again." : nil
        }
        guard claudePath != nil else { return "Claude Code isn't installed, so it can't take “\(title(of: id))” over." }
        guard let account = claudeAccount(next, record) else { return "There's no Claude account signed in to take “\(title(of: id))” over." }
        if status(account).auth?.loggedIn == false { return "\(displayName(account)) is signed out. Sign in in its settings, then send this again." }
        // What Claude said in one account stays with it, also what it told another agent to do.
        if let lead = project(record.project)?.conversation.flatMap({ self.record($0) }), lead.hasClaude, lead.accountId != account, sharedChat(id).items.contains(where: { if case .user(let text, _) = $0.body { LeadWords.read(text) != nil } else { false } }) {
            return "“\(title(of: id))” was given its work by \(displayName(lead.accountId)), so it can't go on with another Claude account."
        }
        guard record.hasClaude else { return nil }
        // Claude Code can have it open somewhere else: then it isn't Lanes' to carry on.
        if !knowsWhatsOpen(account) { await refreshSessions(account) }
        return SessionGuard.holding(conversation: record.conversationId, in: externalSessions(account)).isEmpty ? nil
            : "Claude has “\(title(of: id))” open somewhere else now, like Terminal or the Claude app. Close it there first."
    }

    /// The account Claude takes it over in: the one it was with, or the one chosen, or the one used in its folder.
    private func claudeAccount(_ next: MakerChoice, _ record: SessionRecord) -> UUID? {
        (claudeHome(record) ?? next.account ?? lastAccount(for: URL(fileURLWithPath: record.folder)) ?? signedInAccounts.first?.id).flatMap(account)?.id
    }

    /// What the person said to an agent that it hasn't heard. Claude Code can have taken a message and not come to it: then
    /// it isn't in its file. What was said to others before counts as said, also when the window hasn't come to showing it.
    private func unheard(_ chat: ChatStore, _ items: [ChatItem], _ maker: Maker) -> [(text: String, date: Date)] {
        var out = maker == .claude ? unsaid(chat.pending, items, coming: chat.passing.map(\.text)).map { (text: $0.text, date: $0.date) } : []
        for text in chat.outbox.map(ChatStore.own) where !out.contains(where: { $0.text == text }) { out.append((text, Date())) }
        return out.filter { !Self.isCommand($0.text) }
    }

    /// Messages on their way that aren't in the conversation, but for those that go to whoever takes over.
    private func unsaid(_ sent: [ChatStore.Pending], _ items: [ChatItem], coming: [String] = []) -> [ChatStore.Pending] {
        let sent = sent.filter { !$0.hasArrived }
        guard let first = sent.map(\.date).min() else { return [] }
        var said = items.filter { ($0.date ?? .distantFuture) > first.addingTimeInterval(-2) }.compactMap { item in if case .user(let text, _) = item.body { (key: ChatStore.key(text), date: item.date ?? .distantFuture) } else { nil } }
        var coming = coming
        return sent.filter { one in
            if let index = coming.firstIndex(of: one.text) { coming.remove(at: index); return false }
            if let index = said.firstIndex(where: { $0.key == ChatStore.key(one.text) && $0.date > one.date.addingTimeInterval(-2) }) { said.remove(at: index); return false }
            return true
        }
    }

    /// Claude Code took these while it was at work, and ended before it came to them. It doesn't have them the next time,
    /// so they go back in the box.
    func takeBackUnheard(_ id: UUID) async {
        guard let chat = chats[id], !chat.pending.isEmpty, maker(of: id) == .claude, !crew.handing.contains(id) else { return }
        let ended = Date(), wasAtWork = isAtWork(id), items = await allItems(id)
        guard chats[id] === chat, maker(of: id) == .claude, !crew.handing.contains(id) else { return }
        let sent = chat.onTheWay.filter { $0.date < ended }
        // With nothing left to do it had come to an overdue one, and wrote it down in other words.
        let lost = unsaid(sent, items).filter { $0.canComeBack && (wasAtWork || !$0.isOverdue) }
        chat.arrived(only: Set(sent.map(\.id)).subtracting(lost.map(\.id)))
        for one in lost.reversed() { chat.takeBack(one.text) }
    }

    /// Claude is done with something: what was sent to it and is in its file by now needs no keeping. The rest can be what
    /// it does next, and once it has had nothing to do for a while there's no rest.
    func letGoOfHeard(_ id: UUID) {
        guard let chat = chats[id], let record = record(id) else { return }
        let sent = chat.onTheWay
        guard !sent.isEmpty else { return }
        Task {
            let left = Set(unsaid(sent, await claudesPart(record, newest: 2_000_000)).map(\.id))
            chat.arrived(only: Set(sent.map(\.id)).subtracting(left))
            chat.overdue(left)
            drafts.save()
            guard !left.isEmpty else { return }
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard chats[id] === chat, terminals[id]?.isRunning == true, !isAtWork(id), !isQuitting else { return }
            chat.arrived(only: left)
            drafts.save()
        }
    }

    /// As Claude Code said last, also just after it ended.
    private func isAtWork(_ id: UUID) -> Bool { ["working", "blocked"].contains(lastProgramState[id] ?? "") }

    /// The same for what was on its way when Lanes fell over, and its programs with it.
    func takeBackLeft() async {
        for (id, sent) in drafts.left where record(id) != nil && terminals[id]?.isRunning != true {
            let lost = unsaid(sent.map { .init(text: $0.text, date: $0.date) }, await allItems(id))
            for one in lost.reversed() where record(id) != nil { chat(id).takeBack(one.text) }
            // Seen to, also when nothing was written.
            drafts.clearSent(id, sent)
        }
    }

    /// What Claude said and did in a conversation since it last took it over. `newest`: only about that many bytes of it.
    func claudesPart(_ record: SessionRecord, newest: UInt64? = nil) async -> [ChatItem] {
        guard record.hasClaude, let file = await claudeFile(record) else { return [] }
        let since = record.since
        return await Task.detached { ChatStore.part(of: ChatTranscript().updated(from: file, newest: newest).items, since: since) }.value
    }

    /// Everything said in a conversation, whoever said it.
    func allItems(_ id: UUID) async -> [ChatItem] {
        guard let record = record(id) else { return [] }
        guard record.isShared else { return await claudesPart(record) }
        let shared = sharedChat(id)
        await shared.load()
        guard record.maker == .claude else { return shared.items }
        // When it took over is saved to the second, so something from just before that can be in both.
        let part = await claudesPart(record), known = Set(shared.items.lazy.map(\.id))
        return shared.items + part.filter { !known.contains($0.id) }
    }

    // MARK: Helping beside

    /// Who can be asked something beside a conversation: every agent that's ready, but the one that has it.
    func helpers(for id: UUID) -> [Maker] {
        guard record(id)?.kind == .claude else { return [] }
        let claude = account(record(id)?.accountId ?? UUID()) != nil || !signedInAccounts.isEmpty
        return ((claude && claudePath != nil ? [.claude] : []) + Maker.others.filter { preferences[$0].on && crew.status($0).isReady }).filter { $0 != maker(of: id) }
    }

    /// Asks another agent something while this one goes on. It opens beside the conversation, knows what was
    /// said in it, and stays there for the next question.
    @discardableResult
    func askBeside(_ maker: Maker, _ words: String, from id: UUID, name: String? = nil) -> UUID? {
        guard let origin = record(id) else { return nil }
        if let helper = records.first(where: { $0.beside == id && $0.maker == maker }) {
            showBeside(helper.id)
            sendMessage(words, to: helper.id)
            return helper.id
        }
        let folder = folder(of: id) ?? URL(fileURLWithPath: origin.folder, isDirectory: true)
        let helper: UUID?
        if maker == .claude {
            // Claude helps from the account the conversation is in, or the one used in this folder.
            guard let account = claudeHome(origin) ?? lastAccount(for: folder) ?? signedInAccounts.first?.id else { banner = "There's no Claude account signed in to ask."; return nil }
            helper = keepingTheScreen { startSession(accountId: account, folder: folder, choices: StartChoices(mode: .manual), beside: id)?.id }
        } else {
            // It asks before it changes anything: someone else is at work in the same folder.
            let ask = crew.status(maker).check.modes.first { $0.kind == .ask }?.id ?? "default"
            helper = keepingTheScreen { startMaker(maker, folder: folder, mode: ask, beside: id)?.id }
        }
        guard let helper else { return nil }
        if let name { if maker == .claude { firstWords[helper] = name } else { updateRecord(helper) { $0.autoTitle = name } } }
        if !selectedSessions.contains(id) { show(id) }
        showBeside(helper)
        sendMessage(words, to: helper)
        return helper
    }

    /// With what's new in the conversation it helps beside, since it was last asked.
    func besideWords(_ words: String, for id: UUID) async -> String {
        guard let record = record(id), let origin = self.record(record.beside ?? id), origin.id != id else { return words }
        let heard = record.maker == .claude ? await heardByClaude(record) : record.heard
        let news = await allItems(origin.id).filter { item in heard.map { (item.date ?? .distantPast) > $0 } ?? true }
        return Handover.aside(news, with: origin.maker, folder: origin.folder, words: words, again: heard != nil)
    }

    /// Up to when Claude knows what was said in the conversation it helps beside. What was made for it to read can have
    /// come back before it was sent, or been left out as Lanes closed: its own file has what it really got.
    private func heardByClaude(_ record: SessionRecord) async -> Date? {
        guard let heard = record.heard, let file = await claudeFile(record) else { return nil }
        let told = await Task.detached {
            ChatTranscript().updated(from: file).items.compactMap { item -> Date? in
                guard case .user(let text, _) = item.body, case let words = MessageFiles.split(text).text, Handover.words(in: words) != words else { return nil }
                return item.date
            }
        }.value
        return told.contains { $0 > heard.addingTimeInterval(-2) } ? heard : told.last
    }

    /// Puts what a helper said in the box of the conversation it helps, to be read over and sent.
    func giveBack(_ reply: String, from helper: UUID) {
        guard let origin = record(helper)?.beside, record(origin) != nil else { return }
        let chat = chat(origin), said = "\(maker(of: helper).name) says:\n\n" + reply.trimmingCharacters(in: .whitespacesAndNewlines)
        chat.draft = chat.draft.isEmpty ? said : chat.draft + "\n\n" + said
        if selectedSessions.contains(origin) { focus(origin) } else { showBeside(origin) }
        chat.focusRequests += 1
    }

    // MARK: What it's set to

    /// Chooses who goes on with a conversation, and with which model. The same maker changes model at once;
    /// another one takes over with the next message, so nothing goes to another company before that.
    func choose(_ choice: MakerChoice, for id: UUID) {
        guard let record = record(id) else { return }
        let chat = chat(id)
        guard mayHave(choice, record) else { return }
        // Changing hands now: it's about whoever will have it.
        let coming = crew.handing.contains(id) ? chat.passing.lastIndex { $0.to != nil } : nil
        guard choice.maker == coming.flatMap({ chat.passing[$0].to?.maker }) ?? record.maker else { chat.next = choice; chat.focusRequests += 1; return }
        chat.next = nil
        if let coming { chat.passing[coming].to = choice } else { set(choice, in: id) }
    }

    /// Another model for the maker that has it.
    private func set(_ choice: MakerChoice, in id: UUID) {
        guard choice.maker != .claude, let model = choice.model else { return }
        updateRecord(id) { ($0.model, $0.effort) = (model, choice.effort) }
        crew.sessions[id]?.set(model: model, effort: choice.effort)
    }

    /// Who gets the next message: the one chosen, or the one it's on its way to, or the one that has it.
    func holder(of id: UUID) -> Maker { chats[id].flatMap { chat in chat.next?.maker ?? (crew.handing.contains(id) ? chat.passing.last { $0.to != nil }?.to?.maker : nil) } ?? maker(of: id) }

    /// Stops an agent, or a message that's on its way to one: that goes back in the box.
    func interruptMaker(_ id: UUID) {
        if crew.handing.contains(id) {
            guard let chat = chats[id], !chat.passing.isEmpty else { return }
            let next = chat.passing.last { $0.to != nil }?.to
            chat.takeBackPassing()
            chat.next = next?.maker == maker(of: id) ? nil : next
        } else if isMakingCopy(id) { dontBegin(id) } else if crew.opening.contains(id) || crew.sessions[id]?.state == .starting { chats[id]?.takeBackAll() } else { crew.sessions[id]?.interrupt() }
    }

    /// A conversation Claude had stays with that Claude account, also when others had it since, and so do those around it.
    private func mayHave(_ choice: MakerChoice, _ record: SessionRecord) -> Bool {
        guard choice.maker == .claude, let home = claudeHome(record), let account = choice.account, account != home else { return true }
        banner = claudeBehind(record.id) != nil ? "“\(title(of: record.id))” belongs to \(displayName(home)). A conversation stays with its own Claude account."
            : "“\(title(of: record.id))” goes with a conversation of \(displayName(home)). What's said there stays with that Claude account."
        return false
    }

    func setMakerMode(_ mode: String, of id: UUID) {
        updateRecord(id) { $0.mode = mode }
        crew.sessions[id]?.set(mode: mode)
        // Codex takes it with the next message, and Grok between two: someone who wants it to ask first has to know.
        if crew.sessions[id]?.state == .working, [.codex, .grok].contains(maker(of: id)) { passingNote("\(maker(of: id).name) goes on as it began until this answer is done. Escape stops it now.") }
    }

    /// One that was only to look may make changes from its next message on: its program opens again for that.
    func letWork(_ id: UUID) {
        guard record(id)?.onlyLooks == true, crew.sessions[id]?.state != .working else { return }
        updateRecord(id) { ($0.onlyLooks, $0.mode) = (false, nil) }
        closeMaker(id)
        chat(id).focusRequests += 1
    }

    func answer(_ question: MakerQuestion, _ answer: MakerAnswer, in id: UUID) {
        crew.sessions[id]?.answer(question, answer)
        if crew.sessions[id]?.asked.isEmpty == true { markWaiting(id, since: nil) }
    }

    /// Closes the maker's program. The conversation stays, and writing to it opens it again.
    func closeMaker(_ id: UUID) {
        guard let session = crew.sessions[id], session.isOpen else { return }
        Task {
            session.interrupt()
            await session.close()
        }
    }

    /// Programs that have been quiet for a while end: what was said is kept, and they're quick to come back.
    func restMakers(after quiet: TimeInterval = 1_200) {
        crew.rest { chats[$0]?.loaded == true }
        for session in crew.open where session.state == .ready && session.asked.isEmpty && !session.closing && Date().timeIntervalSince(session.lastEvent) > quiet
            && !selectedSessions.contains(session.id) && !chatsInPanes.contains(session.id) && !poppedOut.contains(session.id) && record(session.id).map({ $0.keepAwake || leadsWork($0) }) != true { closeMaker(session.id) }
    }
}

/// A name for a conversation from its first message, until its program has a better one.
enum MakerTitle {
    static func from(_ message: String) -> String? {
        let line = message.split(whereSeparator: \.isNewline).first.map { TextSafety.clean(String($0)).trimmingCharacters(in: .whitespaces) } ?? ""
        guard !line.isEmpty else { return nil }
        guard line.count > 60 else { return line }
        let cut = line.prefix(60)
        return (cut.lastIndex(of: " ").map { String(cut[..<$0]) } ?? String(cut)) + "…"
    }
}
