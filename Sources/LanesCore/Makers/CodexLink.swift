import Foundation

/// One `codex app-server` and the conversation it has. What it says is read in order, one line at a time.
actor CodexLink: MakerLink {
    nonisolated var events: AsyncStream<MakerEvent> { feed.events }
    private nonisolated let feed = MakerFeed()
    private nonisolated let process: LineProcess
    private let start: MakerStart
    private var talk: CodexTranslator

    /// How a request came out.
    enum Answer: Sendable {
        case result(CodexJSON)
        case failed(String)
        /// It didn't say anything in time.
        case silent
        /// The program ended.
        case gone
    }
    private struct Call {
        let answered: CheckedContinuation<Answer, Never>
        /// Before the next line is read, so nothing is missed in between.
        let first: ((CodexJSON) -> Void)?
    }
    private var calls: [Int: Call] = [:], lastCall = 0

    private enum Phase { case opening, signedOut, open, over }
    private var phase = Phase.opening
    private var untilOpen: [CheckedContinuation<Void, Never>] = []
    private var closing = false
    /// Messages go one after the other.
    private var sending: Task<Bool, Never>?
    /// They're counted as they come: how many there were, up to which the person wants them stopped, and the one
    /// this turn is for. Codex refuses a stop before the turn has begun, so one that comes early waits for that.
    private var sent = 0, stopped = 0, current: Int?
    private var isStopping: Bool { current.map { $0 <= stopped } ?? false }
    private var untilFree: [CheckedContinuation<Void, Never>] = []

    private var models: [MakerModel] = []
    private var model: String?, effort: String?
    private var modes: [CodexMode] = []
    private var mode: CodexMode
    private var canPlan = false
    private var skills: [String: String] = [:]
    /// What to do about the plan it just wrote.
    private var planQuestion: String?

    init(_ program: MakerProgram, _ start: MakerStart) {
        process = LineProcess(program.path, ["app-server"], environment: program.environment, folder: start.folder)
        self.start = start
        talk = CodexTranslator(folder: ProjectKey.realPath(URL(fileURLWithPath: start.folder)).path)
        (model, effort) = (start.model, start.effort)
        mode = start.onlyLooks ? .look : CodexMode.all(onlyLooks: false, canPlan: true).first { $0.mode.id == start.mode } ?? .ask
        // Nobody listens any more: the program has no reason to go on.
        feed.whenUnheard { [weak self] in if let self { Task { await self.close() } } }
    }

    nonisolated var pid: Int32? { process.exitCode == nil ? process.pid : nil }

    // MARK: Opening

    func run() async {
        guard await greet() else { return }
        async let account = call("account/read", [:], patience: 15)
        async let config = call("config/read", ["cwd": start.folder], patience: 15)
        async let planning = call("collaborationMode/list", [:], patience: 15)
        if case .result(let answer) = await planning { canPlan = answer.list("data").contains { $0.text("mode") == "plan" } }
        modes = CodexMode.all(onlyLooks: start.onlyLooks, canPlan: canPlan)
        if !modes.contains(mode) { mode = modes[0] }
        tell([.modes(modes.map(\.mode), current: mode.mode.id)])
        let owner = await account
        guard phase == .opening else { return }
        if case .result(let answer) = owner, answer.flag("requiresOpenaiAuth") == false { talk.needsAccount = false }
        if case .result(let answer) = owner, Self.signedIn(answer) == false {
            phase = .signedOut
            wake()
            await readModels()
            tell([.signInNeeded])
            return
        }
        var guides = ["CLAUDE.md"]
        if case .result(let answer) = await config { guides = (answer.object("config")?.texts("project_doc_fallback_filenames") ?? []).filter { $0 != "CLAUDE.md" } + guides }
        guard await openThread(guides), phase == .opening else { return }
        phase = .open
        wake()
        tell([.started(conversation: talk.thread ?? "")])
        async let known: Void = readModels()
        async let limits: Void = readLimits()
        async let commands: Void = readCommands()
        _ = await (known, limits, commands)
    }

    /// Starts the program and says who's calling.
    func greet() async -> Bool {
        let turn = await CodexDoor.shared.enter()
        defer { Task { await CodexDoor.shared.leave(turn) } }
        // Closed again before it came to that.
        guard phase == .opening else { return false }
        do { try process.start() } catch {
            gone("Codex couldn't be started: \(error.localizedDescription)")
            return false
        }
        Task {
            for await line in process.lines { take(line) }
            gone(nil)
        }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? LanesCore.version
        // What Lanes has no use for, some of it long and often.
        let quiet = ["turn/diff/updated", "item/reasoning/textDelta", "rawResponseItem/completed", "app/list/updated", "skills/changed", "thread/settings/updated"]
        let answer = await call("initialize", ["clientInfo": ["name": "lanes", "title": "Lanes", "version": version],
                                               "capabilities": ["experimentalApi": true, "requestAttestation": false, "optOutNotificationMethods": quiet]])
        switch answer {
        case .result:
            process.send(["method": "initialized"])
            return true
        case .failed(let words): await end("Codex didn't let Lanes in: \(words)")
        case .silent: await end("Codex started, but didn't answer.")
        case .gone: break
        }
        return false
    }

    private func openThread(_ guides: [String]) async -> Bool {
        // Only the look-only sandbox here: with a wider one Codex notes the folder as trusted in the person's own
        // settings. Each message brings the sandbox of its mode.
        var config: [String: Any] = ["project_doc_fallback_filenames": guides]
        for tool in start.tools {
            // Codex gives a tool a minute by itself; one of Lanes' waits for others at work. What only looks isn't asked about.
            config["mcp_servers.\(tool.name)"] = ["command": tool.command, "args": tool.arguments, "env": tool.environment, "tool_timeout_sec": 600, "default_tools_approval_mode": "writes",
                                                   "tools": Dictionary(uniqueKeysWithValues: tool.allowed.map { ($0, ["approval_mode": "approve"]) })] as [String: Any]
        }
        var params: [String: Any] = ["cwd": start.folder, "sandbox": "read-only", "approvalPolicy": mode.approval, "approvalsReviewer": "user", "config": config]
        if let model { params["model"] = model }
        if let instructions = start.instructions, !instructions.isEmpty { params["developerInstructions"] = instructions }
        var why: String?
        if let earlier = start.conversation, !earlier.isEmpty {
            var turns: [CodexJSON] = [], file: String?
            let answer = await call("thread/resume", params.merging(["threadId": earlier]) { $1 }, patience: 120) { turns = $0.object("thread")?.list("turns") ?? []; file = $0.object("thread")?.text("path"); self.opened($0) }
            switch answer {
            case .result:
                if turns.isEmpty { turns = await savedTurns(earlier) }
                let items = talk.history(turns)
                if !items.isEmpty { tell([.history(items)]) }
                tell(OpenFile.warning(.codex, file.map { [$0] } ?? []))
                return true
            case .failed(let words): why = words
            case .silent: await end("Codex didn't open this conversation in time."); return false
            case .gone: return false
            }
        }
        switch await call("thread/start", params, patience: 120, first: { self.opened($0) }) {
        case .result:
            if let why { tell([.notice("Codex couldn't open its part of this conversation (\(CodexWords.short(why, 120))), so it starts afresh.")]) }
            return true
        case .failed(let words): await end("Codex couldn't start a conversation: \(CodexWords.unwrapped(words))")
        case .silent: await end("Codex didn't start a conversation in time.")
        case .gone: break
        }
        return false
    }

    private func opened(_ answer: CodexJSON) {
        // Unless the person has chosen another meanwhile.
        if model == start.model { model = answer.text("model") ?? model }
        effort = effort ?? answer.text("reasoningEffort")
        // `started` waits until messages can go.
        tell(talk.opened(answer).filter { if case .started = $0 { return false } else { return true } })
    }

    /// Newer versions keep what was said apart from the conversation itself.
    private func savedTurns(_ thread: String) async -> [CodexJSON] {
        var turns: [CodexJSON] = [], next: String?
        for _ in 0..<10 {
            var params: [String: Any] = ["threadId": thread, "itemsView": "full", "sortDirection": "desc", "limit": 50]
            if let next { params["cursor"] = next }
            guard case .result(let page) = await call("thread/turns/list", params) else { break }
            turns += page.list("data")
            next = page.text("nextCursor")
            if next == nil { break }
        }
        return turns.reversed()
    }

    private func readModels() async {
        var found: [MakerModel] = [], next: String?
        for _ in 0..<5 {
            var params: [String: Any] = ["limit": 100]
            if let next { params["cursor"] = next }
            guard case .result(let page) = await call("model/list", params) else { break }
            found += page.list("data").filter { $0.flag("hidden") != true }.compactMap(Self.model)
            next = page.text("nextCursor")
            if next == nil { break }
        }
        models = found
        tellModels()
    }

    private func tellModels() {
        guard !models.isEmpty || model != nil else { return }
        let current = model ?? models.first(where: \.isDefault)?.id
        tell([.models(models, current: current, effort: effort ?? models.first { $0.id == current }?.usualEffort)])
    }

    private func readLimits() async {
        if case .result(let answer) = await call("account/rateLimits/read") { tell(talk.limits(Self.buckets(answer))) }
    }

    /// What it can do besides answering, and the person's own skills.
    private func readCommands() async {
        var commands = start.onlyLooks ? [] : [MakerCommand(name: "/review", what: "Goes through the changes that aren't committed yet", hint: "what to look at instead")]
        commands.append(MakerCommand(name: "/compact", what: "Sums up what was said, to make room"))
        if !start.onlyLooks { commands.append(MakerCommand(name: "/stop", what: "Stops the commands it left running")) }
        if case .result(let answer) = await call("skills/list", ["cwds": [start.folder]], patience: 15) {
            for skill in answer.list("data").flatMap({ $0.list("skills") }) where skill.flag("enabled") != false && skill.text("scope") != "system" {
                guard let name = skill.text("name"), let path = skill.text("path"), skills[name] == nil, !commands.contains(where: { $0.name == "/" + name }) else { continue }
                skills[name] = path
                commands.append(MakerCommand(name: "/" + name, what: CodexWords.short(skill.object("interface")?.text("shortDescription") ?? skill.text("shortDescription") ?? skill.text("description") ?? "", 160)))
            }
        }
        tell([.commands(commands)])
    }

    // MARK: Without a conversation

    func check() async -> MakerCheck {
        guard await greet() else { return MakerCheck(problem: problem ?? "Codex didn't start.") }
        async let account = call("account/read", [:], patience: 15)
        async let limits = call("account/rateLimits/read", patience: 20)
        async let planning = call("collaborationMode/list", [:], patience: 15)
        async let listed: Void = readModels()
        var check = MakerCheck()
        if case .result(let answer) = await account { (check.signedIn, check.plan) = (Self.signedIn(answer), answer.object("account").flatMap(CodexWords.plan)) }
        await listed
        check.models = models
        if case .result(let answer) = await planning { canPlan = answer.list("data").contains { $0.text("mode") == "plan" } }
        check.modes = CodexMode.all(onlyLooks: false, canPlan: canPlan).map(\.mode)
        if case .result(let answer) = await limits, case .limits(let told)? = talk.limits(Self.buckets(answer)).first { check.limits = told }
        await close()
        return check
    }

    /// nil when it doesn't say. A provider of the person's own needs no OpenAI sign-in.
    private static func signedIn(_ answer: CodexJSON) -> Bool? {
        if answer.object("account") != nil { return true }
        return answer.flag("requiresOpenaiAuth").map { !$0 }
    }

    private static func buckets(_ answer: CodexJSON) -> [CodexJSON] {
        let all = answer.object("rateLimitsByLimitId")
        let named = all?.fields.keys.sorted().compactMap { all?.object($0) } ?? []
        return named.isEmpty ? [answer.object("rateLimits")].compactMap { $0 } : named
    }

    private static func model(_ one: CodexJSON) -> MakerModel? {
        guard let id = one.text("model") ?? one.text("id") else { return nil }
        let efforts = one.list("supportedReasoningEfforts").compactMap { effort in effort.text("reasoningEffort").map { MakerModel.Effort(id: $0, name: CodexWords.effort($0), what: effort.text("description")) } }
        return MakerModel(id: id, name: one.text("displayName") ?? id, what: one.text("description").flatMap { $0.isEmpty ? nil : $0 }, isDefault: one.flag("isDefault") == true,
                          efforts: efforts, usualEffort: one.text("defaultReasoningEffort"), takesPictures: one.fields["inputModalities"] == nil || one.texts("inputModalities").contains("image"))
    }

    // MARK: Messages

    func send(_ message: MakerMessage) async -> Bool {
        sent += 1
        let before = sending, number = sent
        let task = Task {
            _ = await before?.value
            return await self.deliver(message, number)
        }
        sending = task
        return await task.value
    }

    private func deliver(_ message: MakerMessage, _ number: Int) async -> Bool {
        while phase == .opening { await withCheckedContinuation { untilOpen.append($0) } }
        // Given to a turn that's being stopped, it would be lost with it.
        while talk.isWorking, isStopping, phase == .open { await withCheckedContinuation { untilFree.append($0) } }
        if phase == .signedOut { tell([.signInNeeded]) }
        guard phase == .open, let thread = talk.thread else { return false }
        if let done = await command(message.text, thread, number) { return done }
        var input = input(message)
        // Codex says when it gets to it, by this name.
        let name = UUID().uuidString
        if talk.isWorking {
            guard let turn = talk.begun ?? talk.turn else { return false }
            talk.sent(name, input)
            if case .result = await call("turn/steer", ["threadId": thread, "input": input, "expectedTurnId": turn, "clientUserMessageId": name]) { return true }
            talk.refused(name)
            // Over just now: it's a message of its own. Still at work (a review, making room): it waits.
            guard !talk.isWorking, phase == .open else { return false }
        }
        dropPlanQuestion()
        input = talk.takeMissed() + input
        talk.sent(name, input)
        var params: [String: Any] = ["threadId": thread, "input": input, "clientUserMessageId": name].merging(settings) { $1 }
        params["approvalsReviewer"] = "user"
        return await begin("turn/start", params, number, name)
    }

    /// Asks for a turn. What goes wrong with it is said as its end.
    private func begin(_ method: String, _ params: [String: Any], _ number: Int, _ name: String? = nil) async -> Bool {
        current = number
        let before = talk.turns
        let answer = await call(method, params, patience: 60) { answer in
            // It can be over before it's answered.
            guard self.talk.turns == before || self.talk.isWorking else { return }
            self.tell(self.talk.began(turn: answer.object("turn")?.text("id"), answered: true))
        }
        switch answer {
        case .result: break
        case .failed(let words):
            current = nil
            if let name { talk.refused(name) }
            tell([.ended(.failed(CodexWords.unwrapped(words)))])
        case .silent: if !talk.isWorking { tell([.ended(.failed("Codex didn't answer."))]) }
        // It can end so soon that only the turn's beginning was heard.
        case .gone: return talk.turns > before
        }
        return true
    }

    /// Model, effort and mode, as each message carries them.
    private var settings: [String: Any] {
        var out: [String: Any] = ["approvalPolicy": mode.approval, "sandboxPolicy": mode.policy(folders: start.folders)]
        if let model { out["model"] = model }
        if let effort { out["effort"] = effort }
        // Left out, Codex would stay in the mode it was in.
        if canPlan, let model { out["collaborationMode"] = ["mode": mode.plans ? "plan" : "default", "settings": ["model": model, "reasoning_effort": effort ?? NSNull(), "developer_instructions": NSNull()] as [String: Any]] as [String: Any] }
        return out
    }

    private func input(_ message: MakerMessage) -> [[String: Any]] {
        let sees = models.first { $0.id == model }?.takesPictures ?? true
        let pictures = sees ? message.files.filter { ["png", "jpg", "jpeg", "gif", "webp"].contains(($0 as NSString).pathExtension.lowercased()) } : []
        let others = message.files.filter { !pictures.contains($0) }
        var text = message.text, out: [[String: Any]] = []
        // A skill of the person's, by the name it has in the list: Codex wants "$name", and where it is.
        if text.hasPrefix("/"), let name = text.dropFirst().split(whereSeparator: \.isWhitespace).first.map(String.init), let path = skills[name] {
            text = "$" + text.dropFirst()
            out.append(["type": "skill", "name": name, "path": path])
        }
        if !others.isEmpty { text += (text.isEmpty ? "" : "\n\n") + (others.count == 1 ? "The file that goes with this: " : "The files that go with this:\n") + others.joined(separator: "\n") }
        if !text.isEmpty { out.insert(["type": "text", "text": text], at: 0) }
        return out + pictures.map { ["type": "localImage", "path": $0] }
    }

    /// The commands Codex has a request for. nil when it's an ordinary message.
    private func command(_ text: String, _ thread: String, _ number: Int) async -> Bool? {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard words.hasPrefix("/") else { return nil }
        let name = words.prefix { !$0.isWhitespace }, rest = words.dropFirst(name.count).trimmingCharacters(in: .whitespacesAndNewlines)
        switch name {
        case "/compact":
            guard !talk.isWorking else { return false }
            return await begin("thread/compact/start", ["threadId": thread], number)
        case "/review" where !start.onlyLooks:
            guard !talk.isWorking else { return false }
            dropPlanQuestion()
            // It takes no settings with it, so they go first.
            _ = await call("thread/settings/update", ["threadId": thread].merging(settings) { $1 }, patience: 10)
            return await begin("review/start", ["threadId": thread, "target": rest.isEmpty ? ["type": "uncommittedChanges"] : ["type": "custom", "instructions": rest]], number)
        case "/stop" where !start.onlyLooks:
            let answer = await call("thread/backgroundTerminals/clean", ["threadId": thread], patience: 10)
            let said = if case .result = answer { "Stopped every command it left running." } else { "This version of Codex can't stop them from here." }
            tell([.item(ChatItem(id: "stop-\(UUID().uuidString)", date: Date(), body: .command(name: "/stop", output: said)))] + (talk.isWorking ? [] : [.ended(.done)]))
            return true
        default: return nil
        }
    }

    func interrupt() {
        stopped = sent
        stopTurn()
    }

    private func stopTurn() {
        for (thread, turn) in talk.underWay { process.send(["id": nextCall(), "method": "turn/interrupt", "params": ["threadId": thread, "turnId": turn]]) }
    }

    /// Codex tells by what name to end a command only in its own list: one the person allowed starts without it.
    private func end(_ commands: Set<String>, of thread: String) async {
        guard case .result(let answer) = await call("thread/backgroundTerminals/list", ["threadId": thread]) else { return }
        for one in answer.list("data") where commands.contains(one.text("itemId") ?? "") {
            process.send(["id": nextCall(), "method": "thread/backgroundTerminals/terminate", "params": ["threadId": thread, "processId": one.text("processId") ?? ""]])
        }
    }

    // MARK: Choices

    func set(model: String, effort: String?) {
        self.model = model
        // Without one named, the new model's own: the last one's stays otherwise, and the new one may not have it.
        self.effort = effort ?? models.first { $0.id == model }?.usualEffort
        tellModels()
    }

    func set(mode: String) {
        // Before it's open, what it can do isn't known yet.
        let all = modes.isEmpty ? CodexMode.all(onlyLooks: start.onlyLooks, canPlan: true) : modes
        guard let chosen = all.first(where: { $0.mode.id == mode }) else { return }
        self.mode = chosen
        guard !modes.isEmpty else { return }
        tell([.modes(modes.map(\.mode), current: chosen.mode.id)])
    }

    // MARK: Questions

    func answer(_ question: String, _ answer: MakerAnswer) async {
        if question == planQuestion { await carryOut(answer); return }
        let (reply, events) = talk.answer(question, answer)
        if let reply { process.send(["id": reply.request, "result": reply.result]) }
        tell(events)
    }

    private func asked(_ method: String, request: Any, _ params: CodexJSON) {
        guard let events = talk.asked(method, request: request, params) else {
            // Said no to, rather than left waiting.
            process.send(["id": request, "error": ["code": -32601, "message": "Lanes doesn't know \(method)."]])
            return
        }
        guard case .asks(let question)? = events.first else { return }
        // It may only look. Codex asks all the same before it uses a connection's tool that changes things.
        if start.onlyLooks, question.kind != .choice {
            if let reply = talk.answer(question.id, .cancel).reply { process.send(["id": reply.request, "result": reply.result]) }
            return
        }
        tell(events)
        guard let patience = talk.waiting.last?.patience else { return }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(1, patience) * 1_000_000_000))
            await self?.goOn(without: question.id)
        }
    }

    /// Codex said it can go on without this answer after a while.
    private func goOn(without question: String) {
        guard talk.waiting.contains(where: { $0.question.id == question }) else { return }
        let (reply, events) = talk.answer(question, .cancel)
        if let reply { process.send(["id": reply.request, "result": reply.result]) }
        tell(events)
    }

    /// Codex leaves it there after a plan. The person decides what comes next, as they do with Claude's.
    private static let afterPlan: [MakerQuestion.Option] = [
        .init(id: CodexMode.edits.mode.id, name: "Yes, and accept edits", what: CodexMode.edits.mode.what, kind: .allowAlways),
        .init(id: CodexMode.ask.mode.id, name: "Yes, and ask first", what: CodexMode.ask.mode.what, kind: .allowOnce),
        .init(id: "no", name: "Not yet", what: "Say what should change", kind: .rejectOnce),
    ]

    private func askAboutPlan() {
        let id = "codex-plan-\(UUID().uuidString)"
        planQuestion = id
        tell([.asks(MakerQuestion(id: id, kind: .choice, title: "Carry out this plan?", parts: [.init(id: "plan", text: "Carry out this plan?", options: Self.afterPlan)]))])
    }

    private func dropPlanQuestion() {
        guard let question = planQuestion else { return }
        planQuestion = nil
        tell([.settled(question: question)])
    }

    private func carryOut(_ answer: MakerAnswer) async {
        let said: String? = switch answer { case .option(let id): id; case .parts(let parts): parts["plan"]?.first; case .cancel: nil }
        let picked = Self.afterPlan.first { $0.id == said || $0.name == said }?.id
        dropPlanQuestion()
        guard let picked, modes.contains(where: { $0.mode.id == picked }) else { return }
        set(mode: picked)
        let words = "Carry out the plan."
        tell([.item(ChatItem(id: "said-\(UUID().uuidString)", date: Date(), body: .user(text: words, images: [])))])
        _ = await send(MakerMessage(words))
    }

    // MARK: The program

    private func nextCall() -> Int { lastCall += 1; return lastCall }

    func call(_ method: String, _ params: [String: Any]? = nil, patience: TimeInterval = 30, first: ((CodexJSON) -> Void)? = nil) async -> Answer {
        guard phase != .over else { return .gone }
        let id = nextCall()
        let timer = Task {
            try await Task.sleep(nanoseconds: UInt64(patience * 1_000_000_000))
            settle(id, .silent)
        }
        defer { timer.cancel() }
        return await withCheckedContinuation { answered in
            calls[id] = Call(answered: answered, first: first)
            process.send(["id": id, "method": method].merging(params.map { ["params": $0] } ?? [:]) { $1 })
        }
    }

    private func settle(_ id: Int, _ answer: Answer) {
        guard let call = calls.removeValue(forKey: id) else { return }
        if case .result(let result) = answer { call.first?(result) }
        call.answered.resume(returning: answer)
    }

    private func take(_ line: Data) {
        guard phase != .over, let message = CodexJSON(line: line) else { return }
        let params = message.object("params") ?? CodexJSON([:]), id = message.fields["id"].flatMap { $0 is NSNull ? nil : $0 }
        if let method = message.text("method") {
            if let id { return asked(method, request: id, params) }
            let events = talk.heard(method, params)
            tell(events)
            for (thread, commands) in talk.takeStrays() { Task { await end(commands, of: thread) } }
            if method == "turn/started" {
                // One that Codex begins by itself counts too.
                if talk.isWorking, current == nil { sent += 1; current = sent }
                if isStopping { stopTurn() }
            }
            if events.contains(where: { if case .ended = $0 { true } else { false } }) {
                current = nil
                wake()
            }
            if talk.planned, planQuestion == nil, mode.plans, events.contains(.ended(.done)) { askAboutPlan() }
        } else if let id = (id as? NSNumber)?.intValue {
            settle(id, message.object("error").map { .failed($0.text("message") ?? "It didn't say why.") } ?? .result(message.object("result") ?? CodexJSON([:])))
        }
    }

    private func tell(_ events: [MakerEvent]) {
        guard phase != .over else { return }
        for event in events { feed.yield(event) }
    }

    private func wake() {
        let waiting = untilOpen + untilFree
        (untilOpen, untilFree) = ([], [])
        waiting.forEach { $0.resume() }
    }

    func close() async {
        closing = true
        await process.close()
        gone(nil)
    }

    /// Closes it because of a problem, which it says.
    private func end(_ words: String) async {
        gone(words)
        await process.close()
    }

    /// Why it ended, for `check` and `past`.
    private(set) var problem: String?

    private func gone(_ words: String?) {
        guard phase != .over else { return }
        // One from before there was an app-server, or with another way to start it.
        let isOld = lastCall <= 1 && ["unrecognized subcommand", "unexpected argument"].contains { process.problem.contains($0) }
        let said = process.problem.split(whereSeparator: \.isNewline).last.map { CodexWords.short(ChatTranscript.plain(String($0)), 300) }
        problem = closing ? nil : isOld ? "This Codex is too old for Lanes. Update it with \(Maker.codex.installCommand)" : words ?? "Codex stopped" + (process.exitCode.map { $0 == 0 ? "" : " (\($0))" } ?? "") + (said.map { ": \($0)" } ?? ".")
        dropPlanQuestion()
        tell(talk.gone(closing ? .interrupted : .failed("Codex stopped in the middle of its work.")) + [.closed(problem: problem)])
        phase = .over
        feed.finish()
        wake()
        let left = calls
        calls = [:]
        left.values.forEach { $0.answered.resume(returning: .gone) }
    }
}

/// Lets one Codex start at a time. Its database is made, or brought up to date after an update, as it starts, and
/// others that start at that moment fail over it. It takes a tenth of a second, and some more on
/// a Mac that's very busy; one that hangs isn't waited for long.
private actor CodexDoor {
    static let shared = CodexDoor()
    private var inside: Int?, last = 0
    private var waiting: [(number: Int, go: CheckedContinuation<Void, Never>)] = []

    func enter() async -> Int {
        last += 1
        let number = last
        if inside == nil { inside = number } else { await withCheckedContinuation { waiting.append((number, $0)) } }
        Task {
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            leave(number)
        }
        return number
    }

    func leave(_ number: Int) {
        guard inside == number else { return }
        inside = waiting.first?.number
        if !waiting.isEmpty { waiting.removeFirst().go.resume() }
    }
}
