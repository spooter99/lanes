import Foundation

/// Turns what an ACP agent says into Lanes' own events. It talks to nobody and reads nothing but what it's
/// given, so tests feed it lines recorded from the real programs.
struct ACPTranslator {
    let dialect: ACPDialect
    let folder: String
    let onlyLooks: Bool
    /// Tools the person lets it use without asking, by their server.
    private let allowed: [String: Set<String>]
    private let steps: ACPSteps
    private let newId: () -> String

    /// The agent's id for the conversation.
    private(set) var conversation = ""
    /// What the ids of its items begin with. In a conversation that carries on, the ids of before are unknown
    /// here, and some models count theirs from the start again.
    private var place = ""
    /// The agent works on something: a message, or by itself after something in the background ended.
    private(set) var working = false
    /// It began by itself, so no answer to a message ends it.
    private(set) var byItself = false
    /// Questions that wait for the person, oldest first.
    private(set) var asked: [ACPAsked] = []
    /// Answers to give the agent, for the link to send.
    var replies: [ACPObject] = []
    /// It takes pictures in a message.
    var takesPictures = false
    /// What the person said last: some agents call the conversation that until they have a better name.
    var lastMessage = ""

    // What it's telling.
    private var writing: (id: String, message: String?, text: String, thinks: Bool, began: Date)?
    private var usedIds: Set<String> = []
    private var known: [String: ACPStep] = [:]
    private var order: [String] = []
    private var lastActivity = Date()
    /// A replay of an older conversation, until it's whole.
    private var history: [ChatItem]?
    /// What's replayed says when it was.
    private var historyIsDated = false
    private var doing: String?
    /// An error it told on the way: as if it were a reply, or when nobody asked for anything.
    var trouble: String?
    private var stopping = false, saidNo = false

    // Its helpers: the session each works in, and the step that started it.
    private var helpers: [String: String] = [:]
    private var helpersWords: [String: String] = [:]
    private var helpersDone: Set<String> = []

    // What it's set to.
    private(set) var options: [ACPObject] = []
    private(set) var catalogue: ACPObject = [:]
    private(set) var mode: String?
    /// The mode it was opened in, when that's one only opening sets. It's there still under another it's in.
    private(set) var openedIn: String?
    private var modesOffered: [ACPObject] = []
    private var usualModel: String?
    private var commands: [MakerCommand]?
    private var context = (used: 0, size: 0)
    private var toldModels: MakerEvent?, toldModes: MakerEvent?
    /// The list of things to do it told last, where lists have names.
    private var list: String?

    init(dialect: ACPDialect, folder: String, onlyLooks: Bool = false, tools: [MakerTools] = [], files: ACPFiles = .none, newId: @escaping () -> String = { UUID().uuidString }) {
        (self.dialect, self.folder, self.onlyLooks, self.newId) = (dialect, folder, onlyLooks, newId)
        allowed = Dictionary(tools.map { ($0.name, Set($0.allowed)) }) { $1 }
        steps = ACPSteps(dialect: dialect, folder: folder, files: files)
    }

    var name: String { dialect.maker.name }

    // MARK: Opening

    /// What it says about itself before a conversation: some name their models there.
    mutating func introduced(_ result: ACPObject) {
        takesPictures = result.object("agentCapabilities")?.object("promptCapabilities")?.flag("image") ?? false
        if let state = result.object("_meta")?.object("modelState") { catalogue = state }
        usualModel = catalogue.text("currentModelId")
    }

    /// The answer to opening, carrying on or changing something: the choices it has now.
    mutating func set(_ result: ACPObject) -> [MakerEvent] {
        if result["configOptions"] is [Any] { options = result.objects("configOptions") }
        if let models = result.object("models") { catalogue = models }
        if let modes = result.object("modes") {
            modesOffered = modes.objects("availableModes")
            mode = modes.text("currentModeId") ?? mode
        }
        return choices()
    }

    mutating func opened(_ id: String, again: Bool = false) {
        guard id != conversation else { return }
        (conversation, place) = (id, again ? id + "/" + newId() : id)
    }

    /// Opening sets some of its modes, and otherwise a new conversation is in the usual one. One opened again can
    /// still be in the mode it was left in, without a word about it: then it's not known.
    mutating func opens(in mode: String?, again: Bool = false) {
        guard dialect.modesAreKnown else { return }
        openedIn = mode.flatMap { dialect.openingModes[$0] == nil ? nil : $0 }
        self.mode = again ? nil : openedIn ?? dialect.modes.first?.id
    }

    mutating func replays(dated: Bool = false) { (history, historyIsDated) = ([], dated) }

    /// The replay is over: what was said before, as one.
    mutating func replayed(_ now: Date) -> [MakerEvent] {
        _ = flush(now)
        for key in order { _ = close(key, .done) }
        defer { history = nil; (known, order) = ([:], []) }
        return history.flatMap { $0.isEmpty ? nil : [.history($0)] } ?? []
    }

    // MARK: Turns

    mutating func began(byItself: Bool = false, _ now: Date) -> [MakerEvent] {
        lastActivity = now
        if working { if !byItself { self.byItself = false }; return [] }
        // Until now, what came late about the last turn's steps had its place.
        order.removeAll { known[$0]?.isOver == true }
        known = known.filter { !$0.value.isOver }
        (working, self.byItself, trouble, stopping, saidNo) = (true, byItself, nil, false, false)
        return [.began]
    }

    /// The person stopped it: nothing waits for an answer any more.
    mutating func stops() -> [MakerEvent] {
        stopping = working
        return gaveUp { _ in true }
    }

    mutating func ended(_ result: ACPObject, _ now: Date) -> [MakerEvent] {
        if let total = result.object("_meta")?.whole("totalTokens") { context.used = total > 0 ? total : context.used }
        let how: MakerTurnEnd
        switch result.text("stopReason") {
        case _ where stopping: how = .interrupted
        case "cancelled": how = saidNo ? (onlyLooks ? .failed("\(name) wanted to do more than look, so it stopped.") : .done) : .interrupted
        case "refusal": how = .failed("\(name) won't help with this one.")
        case "max_tokens": how = .failed("\(name) reached the most it can say at once. Ask it to go on.")
        case "max_turn_requests": how = .failed("\(name) stopped after a lot of steps in a row. Ask it to go on.")
        case _ where trouble.map(ACPProblem.isSignedOut) == true: return signedOut(now)
        default: how = trouble.map { ACPProblem.end($0, maker: dialect.maker, now: now) } ?? .done
        }
        return end(how, now)
    }

    mutating func ended(error: ACPObject, _ now: Date) -> [MakerEvent] {
        if stopping || error.whole("code") == -32800 { return end(.interrupted, now) }
        return ACPProblem.isSignedOut(error) ? signedOut(now) : end(ACPProblem.end(error, maker: dialect.maker, now: now), now)
    }

    private mutating func signedOut(_ now: Date) -> [MakerEvent] { end(.failed("\(dialect.maker.program) needs you to sign in again."), now) + [.signInNeeded] }

    /// - Parameter forGood: the program is gone, with all it left in the background.
    mutating func end(_ how: MakerTurnEnd, _ now: Date, forGood: Bool = false) -> [MakerEvent] {
        var out = flush(now)
        for key in order where forGood || known[key]?.goesOn != true {
            out += close(key, how == .done || (dialect.helpersEndWithTurn && how != .interrupted) ? .done : .failed)
            known[key]?.isOver = true
        }
        // What a helper asks waits on: it can work on without a turn.
        let atWork = forGood ? [] : Set(helpers.keys)
        out += gaveUp { !($0.asker.map(atWork.contains) ?? false) }
        out += say(nil) + told()
        guard working else { return out }
        (working, byItself, stopping, saidNo, trouble) = (false, false, false, false, nil)
        return out + [.ended(how)] + asked.map { .asks($0.question) }
    }

    /// Something waits for the person, or a step is under way.
    var isAtSomething: Bool { !asked.isEmpty || known.values.contains { !$0.isOver && !$0.goesOn && $0.told?.state == .running && $0.told?.kind != .helper } }
    var hasLeftSomething: Bool { known.values.contains { $0.goesOn && $0.told?.state == .running } }

    // MARK: What it says

    /// A notification, or a question of the agent's. A question it can't put to the person gets an answer in `replies`.
    mutating func take(_ message: ACPObject, now: Date = Date()) -> [MakerEvent] {
        guard let method = message.text("method") else { return [] }
        let params = message.object("params") ?? [:], request = message["id"]
        if let request, !(request is NSNull) { return asks(method, params, request, now) }
        if method == "session/update", let update = params.object("update") {
            let session = params.text("sessionId") ?? conversation
            return self.update(update, from: session, now) + (session == conversation ? used(params.object("_meta")?.whole("totalTokens")) : [])
        }
        return dialect.own(&self, method, params, now) ?? []
    }

    private mutating func update(_ update: ACPObject, from session: String, _ now: Date) -> [MakerEvent] {
        let kind = update.text("sessionUpdate") ?? ""
        guard session == conversation else { return helper(session, kind, update, now) }
        var out: [MakerEvent] = []
        // It goes on by itself, when something it left in the background is done.
        if !working, history == nil, ["agent_message_chunk", "agent_thought_chunk", "tool_call"].contains(kind) { out += began(byItself: true, now) }
        switch kind {
        case "agent_message_chunk", "agent_thought_chunk":
            guard let block = update.object("content") else { return out }
            if let words = ACPSteps.text(block) { return out + write(words, id: update.text("messageId"), thinks: kind == "agent_thought_chunk", now) }
            return block.text("type") == "image" ? out + picture(block, now) : out
        case "user_message_chunk":
            guard history != nil, let block = update.object("content") else { return out }
            _ = flush(now)
            replayed(user: block, now)
        case "tool_call", "tool_call_update":
            guard let id = update.text("toolCallId") else { return out }
            out += flush(now) + step(id, update, now)
        case "plan": out.append(.todos(ACPSteps.todos(update.objects("entries"))))
        case "plan_update":
            guard let plan = update.object("plan") else { return out }
            if plan.text("type") == "items" { list = plan.text("planId"); out.append(.todos(ACPSteps.todos(plan.objects("entries")))) } else if let words = plan.text("content")?.nonEmpty {
                var call = ToolCall(kind: .plan, title: "\(name)'s plan", detail: words)
                call.state = .done
                call.path = plan.text("path")
                out += flush(now) + put(ChatItem(id: "\(conversation)/plan-\(plan.text("planId") ?? "")", date: now, body: .tool(call), maker: dialect.maker))
            }
        case "plan_removed" where update.text("planId") == list: out.append(.todos([]))
        case "available_commands_update":
            let list = update.objects("availableCommands").compactMap { command -> MakerCommand? in
                guard let name = command.text("name")?.nonEmpty, !dialect.hiddenCommands.contains(name) else { return nil }
                return MakerCommand(name: name, what: command.text("description") ?? "", hint: command.object("input")?.text("hint"))
            }
            if list != commands { commands = list; out.append(.commands(list)) }
        case "config_option_update": out += set(update)
        case "current_mode_update":
            // The usual one is how it was opened: one that never asks still doesn't after a plan.
            if let told = update.text("currentModeId") { mode = told == dialect.modes.first?.id ? openedIn ?? told : told }
            out += choices()
        case "session_info_update":
            let title = (update.text("title") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            // The person's own words cut short aren't a name for it.
            if !title.isEmpty, !Self.oneLine(lastMessage.prefix(600)).hasPrefix(Self.oneLine(title.prefix(60)).trimmingCharacters(in: CharacterSet(charactersIn: ".… "))) { out.append(.title(title)) }
        case "usage_update": out += used(update.whole("used"), of: update.whole("size"))
        case "notice":
            out.append(.notice([update.text("title"), update.text("description")].compactMap { $0?.nonEmpty }.joined(separator: ". ")))
        case "compaction_update": out += compaction(update.text("status"), id: update.text("compactionId"), problem: update.text("error"), now)
        case "subagent_update":
            guard let child = update.text("sessionId") else { return out }
            let state = update.object("state"), isIdle = state?.text("state") == "idle"
            // It's named again after it's done, and can get more work.
            if helpers[child] == nil, isIdle || helpersDone.contains(child) && state?.text("state") != "running" { return out }
            out += helperBegan(child, for: update.text("title") ?? update.text("description") ?? "A side task", sort: nil, now)
            if isIdle { out += helperEnded(child, answer: nil, failed: ["error", "cancelled"].contains(state?.text("stopReason")), spent: nil, now) }
        default: break
        }
        return out
    }

    private static func oneLine(_ text: Substring) -> String { text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }

    // MARK: Words and thoughts

    private mutating func write(_ words: String, id: String?, thinks: Bool, _ now: Date) -> [MakerEvent] {
        // An error that comes as a reply.
        if !thinks, let opening = dialect.errorOpening, words.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix(opening) {
            trouble = words
            return flush(now)
        }
        var out: [MakerEvent] = []
        if let open = writing, open.thinks != thinks || (id != nil && open.message != id) { out += flush(now) }
        // Words between two steps are one part of the chat, and those after them another.
        if writing == nil { writing = (newItem(id.map { $0 + (thinks ? "-thinking" : "") }), id, "", thinks, thinks ? lastActivity : now) }
        lastActivity = now
        let begins = writing!.text.isEmpty, words = begins ? String(words.drop(while: \.isWhitespace)) : words
        guard !words.isEmpty else { return out }
        writing!.text += words
        if thinks { return out + say(Self.headline(writing!.text) ?? (begins ? "Thinking" : doing ?? "Thinking")) }
        return out + (begins ? say(nil) : []) + (history == nil ? [.words(id: writing!.id, words)] : [])
    }

    /// An id for a new item: the agent's own, when nothing had it before.
    private mutating func newItem(_ own: String?) -> String {
        let first = place + "/" + (own ?? newId()), id = usedIds.contains(first) ? first + "+" + newId() : first
        usedIds.insert(id)
        return id
    }

    /// "**Looking at the tests**" on a line of its own says what a thought is about.
    /// Only the end is looked at: a long thought comes in thousands of pieces.
    static func headline(_ thought: String) -> String? {
        let end = thought.suffix(200)
        return end.split(separator: "\n").dropFirst(end.startIndex == thought.startIndex ? 0 : 1)
            .last { $0.hasPrefix("**") && $0.hasSuffix("**") && $0.count > 4 && $0.count < 80 }.map { String($0.dropFirst(2).dropLast(2)) }
    }

    private mutating func say(_ what: String?) -> [MakerEvent] {
        guard doing != what, history == nil else { return [] }
        doing = what
        return [.doing(what)]
    }

    /// What it was writing is whole.
    private mutating func flush(_ now: Date) -> [MakerEvent] {
        guard let done = writing else { return [] }
        writing = nil
        let text = done.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return [] }
        let seconds = Int(now.timeIntervalSince(done.began).rounded())
        let item = ChatItem(id: done.id, date: history == nil ? done.began : nil, body: done.thinks ? .thinking(seconds: history == nil ? max(1, seconds) : nil) : .text(text), maker: dialect.maker)
        return (done.thinks ? say(nil) : []) + put(item)
    }

    private mutating func put(_ item: ChatItem) -> [MakerEvent] {
        guard history != nil else { return [.item(item)] }
        var item = item
        if !historyIsDated { item.date = nil }
        if let index = history!.firstIndex(where: { $0.id == item.id }) { history![index] = item } else { history!.append(item) }
        return []
    }

    private mutating func replayed(user block: ACPObject, _ now: Date) {
        let words = ACPSteps.text(block) ?? "", picture = block.text("type") == "image" ? block.text("data").flatMap { Data(base64Encoded: $0) }.flatMap(SeenPicture.small) : nil
        // One message comes in pieces.
        if let last = history?.last, case .user(let before, let images) = last.body {
            history![history!.count - 1].body = .user(text: before + words, images: images + (picture.map { [$0] } ?? []))
        } else if !words.isEmpty || picture != nil {
            history!.append(ChatItem(id: "\(conversation)/\(newId())", date: historyIsDated ? now : nil, body: .user(text: words, images: picture.map { [$0] } ?? [])))
        }
    }

    private mutating func picture(_ block: ACPObject, _ now: Date) -> [MakerEvent] {
        guard let data = block.text("data").flatMap({ Data(base64Encoded: $0) }).flatMap(SeenPicture.small) else { return [] }
        var call = ToolCall(kind: .other, title: "Made a picture", detail: "")
        (call.words, call.state, call.picture) = ("Made a picture", .done, data)
        return flush(now) + put(ChatItem(id: "\(conversation)/\(newId())", date: now, body: .tool(call), maker: dialect.maker))
    }

    mutating func compaction(_ status: String?, id: String?, problem: String?, _ now: Date) -> [MakerEvent] {
        switch status {
        case "in_progress": return say("Making room in the conversation")
        case "completed": return flush(now) + say(nil) + put(ChatItem(id: "\(conversation)/room-\(id ?? newId())", date: now, body: .note(.summarised)))
        default: return say(nil) + (problem.map { [.notice("\(name) couldn't make room in the conversation: \($0)")] } ?? [])
        }
    }

    /// It waits before it tries again.
    mutating func waits(_ why: String) -> [MakerEvent] { say(why) }

    // MARK: Steps

    private mutating func step(_ id: String, _ update: ACPObject, _ now: Date) -> [MakerEvent] {
        // Some models give each call of theirs the same id: one that begins after another with its id is over is a new one.
        let begins = update.text("sessionUpdate") == "tool_call", before = known[id]
        if let before, before.isOver, !begins, !["completed", "failed"].contains(update.text("status") ?? before.status) { return [] }
        if before == nil, !begins, usedIds.contains(place + "/" + id) { return [] }
        var step = before.flatMap { begins && ($0.isOver || $0.isDone) ? nil : $0 } ?? ACPStep(item: newItem(id), began: now)
        if before == nil { order.append(id) }
        step.take(update, dialect)
        lastActivity = now
        if step.status == "completed" {
            // Something in the background is done when it is, not when it has started.
            let isHelper = step.name.flatMap { dialect.tools[$0]?.name } == "Agent"
            if (step.rawOutput as? ACPObject)?.text("type") == "BackgroundTaskStarted" || isHelper && (step.input.flag("run_in_background") || step.input.flag("background")) { (step.goesOn, step.isOver) = (true, false) }
            if isHelper, dialect.helpersEndWithTurn, working { step.status = "in_progress" }
        }
        known[id] = step
        // It's past what it had to wait for.
        let past = begins ? say(nil) : [], told = tell(id)
        guard dialect.todosInTool, !told.isEmpty, step.told == nil || history == nil, let call = known[id]?.told, call.kind == .todos else { return past + told }
        return past + told + [.todos(ACPSteps.todos((step.input["steps"] as? [Any] ?? step.input["todos"] as? [Any] ?? []).compactMap { $0 as? ACPObject }))]
    }

    /// Tells the chat what's new about a step: only more output when that's all.
    private mutating func tell(_ key: String) -> [MakerEvent] {
        guard var step = known[key] else { return [] }
        let made = steps.call(step), before = step.told
        var call = made.call
        call.toolId = key
        // What it took is said once, with its end, and the step's own end knows less.
        if let spent = before?.spent, spent.tokens != nil { call.spent = spent }
        if call.kind == .helper { call.agent = before?.agent ?? call.agent }
        if let helper = helpers.first(where: { $0.value == key })?.key, call.kind == .helper {
            // While it works, what it's on; then its answer.
            if call.state == .running { call.output = before?.output ?? "" } else if call.output.isEmpty { call.output = helpersWords[helper] ?? "" }
        }
        guard call != before else { return [] }
        step.told = call
        known[key] = step
        var same = before
        same?.output = call.output
        if let before, same == call, call.state == .running, call.output.hasPrefix(before.output), history == nil {
            return [.output(id: step.item, String(call.output.dropFirst(before.output.count)))]
        }
        var out = put(ChatItem(id: step.item, date: step.began, body: .tool(call), maker: dialect.maker))
        for change in made.others {
            var other = ToolWords.call(change.isNew ? "Write" : "Edit", ["file_path": change.path])
            (other.change, other.state, other.began) = (change, call.state, step.began)
            out += put(ChatItem(id: step.item + "/" + change.path, date: step.began, body: .tool(other), maker: dialect.maker))
        }
        return out
    }

    /// One that never said how it ended.
    private mutating func close(_ key: String, _ state: ToolCall.State) -> [MakerEvent] {
        guard var step = known[key], var call = step.told, call.state == .running else { return [] }
        call.state = state
        (step.told, step.status, step.goesOn) = (call, state == .done ? "completed" : "failed", false)
        known[key] = step
        return put(ChatItem(id: step.item, date: step.began, body: .tool(call), maker: dialect.maker))
    }

    /// Something left in the background is over.
    mutating func finished(_ id: String, output: String?, failed: Bool) -> [MakerEvent] {
        guard known[id] != nil else { return [] }
        known[id]!.goesOn = false
        known[id]!.status = failed ? "failed" : "completed"
        known[id]!.rawOutput = nil
        if let output { known[id]!.content = [["type": "content", "content": ["type": "text", "text": output]]] }
        defer { if !working { known[id] = nil; order.removeAll { $0 == id } } }
        return tell(id)
    }

    // MARK: Helpers

    mutating func helperBegan(_ child: String, for task: String, sort: String?, _ now: Date) -> [MakerEvent] {
        guard helpers[child] == nil else { return [] }
        // The step that asked for it, when there is one: the agents don't say which.
        let taken = Set(helpers.values)
        let key = order.first { known[$0]?.told?.kind == .helper && !taken.contains($0) && known[$0]?.told?.state == .running && known[$0]?.told?.words == task }
            ?? order.first { known[$0]?.told?.kind == .helper && !taken.contains($0) && known[$0]?.told?.state == .running }
        guard let key else {
            let own = "agent-" + child
            helpers[child] = own
            order.append(own)
            var step = ACPStep(item: newItem(own), began: now)
            step.goesOn = true
            var call = ToolWords.call("Agent", ["description": task])
            (call.agent, call.began, call.toolId) = (sort, now, own)
            step.told = call
            known[own] = step
            return put(ChatItem(id: step.item, date: now, body: .tool(call), maker: dialect.maker))
        }
        helpers[child] = key
        guard let sort, var call = known[key]?.told else { return [] }
        call.agent = sort
        known[key]!.told = call
        return put(ChatItem(id: known[key]!.item, date: known[key]!.began, body: .tool(call), maker: dialect.maker))
    }

    /// What a helper does shows as a line of its step's output, the latest last.
    private mutating func helper(_ child: String, _ kind: String, _ update: ACPObject, _ now: Date) -> [MakerEvent] {
        guard let key = helpers[child], let step = known[key] else { return [] }
        switch kind {
        case "agent_message_chunk":
            helpersWords[child, default: ""] += update.object("content").flatMap(ACPSteps.text) ?? ""
            return []
        case "tool_call":
            helpersWords[child] = nil
            var own = ACPStep(item: "", began: now)
            own.take(update, dialect)
            let line = steps.call(own).call.title + "\n"
            known[key]!.told?.output += line
            return history == nil ? [.output(id: step.item, line)] : []
        default: return []
        }
    }

    mutating func helperEnded(_ child: String, answer: String?, failed: Bool, spent: Spent?, _ now: Date) -> [MakerEvent] {
        guard let key = helpers[child], let step = known[key], var call = step.told else { return [] }
        (call.state, call.output) = (failed ? .failed : .done, answer ?? helpersWords[child] ?? "")
        call.spent = spent ?? call.spent
        (helpers[child], helpersWords[child]) = (nil, nil)
        helpersDone.insert(child)
        known[key]!.told = call
        known[key]!.goesOn = false
        known[key]!.status = failed ? "failed" : "completed"
        // Nobody waits for an answer to what it asked any more.
        return put(ChatItem(id: step.item, date: step.began, body: .tool(call), maker: dialect.maker)) + gaveUp { $0.asker == child }
    }

    // MARK: Questions

    private mutating func asks(_ method: String, _ params: ACPObject, _ request: Any, _ now: Date) -> [MakerEvent] {
        let session = params.object("toolCall").flatMap(dialect.asker) ?? params.text("sessionId") ?? conversation, helper = session == conversation ? nil : session
        let id = params.object("toolCall")?.text("toolCallId") ?? params.text("toolCallId")
        var out = helper == nil ? flush(now) : []
        if helper == nil, let id, let call = params.object("toolCall") { out += step(id, call, now) }
        guard let question = ACPAsked(method, params, request: request, id: newId(), step: helper == nil ? id : nil, call: helper == nil ? id.flatMap { known[$0]?.told } : nil, others: helper == nil ? id.flatMap { known[$0] }.map { steps.call($0).others } ?? [] : [], steps: steps,
                                      helper: helper.flatMap { helpers[$0] }.flatMap { known[$0]?.told?.words }, asker: helper) else {
            replies.append(["jsonrpc": "2.0", "id": request, "error": ["code": -32601, "message": "Method not found: \(method)"] as ACPObject])
            return out
        }
        // It was on its way when the person stopped it.
        if stopping {
            replies.append(question.reply(question.dismissed))
            return out
        }
        if case .plan(let words) = question.kind, let id, known[id] != nil, let words {
            known[id]!.input["plan"] = words
            out += tell(id)
        }
        // It may only look: no is the answer to anything else, and nobody needs to be asked.
        if onlyLooks, question.isPermission {
            saidNo = true
            if let id { known[id]?.refused = "It may only look here." }
            replies.append(question.reply(question.refused))
            return out + (id.map { tell($0) } ?? [])
        }
        // One of Lanes' own tools that the person lets it use: the protocol leaves the answer to Lanes then.
        if let used = (id.flatMap { known[$0] } ?? ACPAsked.step(params, steps)).flatMap(steps.used), allowed[used.server]?.contains(used.tool) == true, let yes = question.allowed {
            replies.append(question.reply(yes))
            return out
        }
        asked.append(question)
        return out + [.asks(question.question)]
    }

    /// The person's answer, on its way to the agent. nil for a question that no longer waits.
    mutating func answer(_ id: String, _ answer: MakerAnswer, _ now: Date) -> (asked: ACPAsked, result: ACPObject, events: [MakerEvent])? {
        guard let index = asked.firstIndex(where: { $0.question.id == id }) else { return nil }
        let waiting = asked.remove(at: index), result = waiting.result(answer)
        replies.append(waiting.reply(result))
        lastActivity = now
        var out: [MakerEvent] = [.settled(question: id)]
        if case .plan = waiting.kind, result.text("outcome") != "approved", let step = waiting.step, known[step] != nil {
            // It takes a plan sent back as a step well done; in the chat it's one that wasn't agreed.
            known[step]!.refused = ""
            out += tell(step)
        } else if waiting.saysNo(answer) {
            saidNo = saidNo || waiting.isPermission
            if waiting.isPermission, let step = waiting.step, known[step] != nil { known[step]!.refused = "You said no."; out += tell(step) }
        } else if case .parts(let parts) = answer, let step = waiting.step, var call = known[step]?.told, call.kind == .question {
            for (index, part) in waiting.question.parts.enumerated() where call.questions.indices.contains(index) { call.questions[index].answer = parts[part.id]?.joined(separator: ", ").nonEmpty }
            known[step]!.told = call
            out += put(ChatItem(id: known[step]!.item, date: known[step]!.began, body: .tool(call), maker: dialect.maker))
        }
        return (waiting, result, out)
    }

    /// Questions that no longer wait for the person. The agent gets its answer all the same: nothing hangs on one.
    mutating func gaveUp(where matches: (ACPAsked) -> Bool) -> [MakerEvent] {
        let gone = asked.filter(matches)
        asked.removeAll(where: matches)
        return gone.map { waiting in
            replies.append(waiting.reply(waiting.dismissed))
            return .settled(question: waiting.question.id)
        }
    }

    // MARK: Models, modes and room

    private func option(_ category: String) -> ACPObject? { options.first { $0.text("category") == category && $0.text("type") ?? "select" == "select" } ?? options.first { $0.text("id") == category } }
    var modelOption: ACPObject? { option("model") }
    var effortOption: ACPObject? { option("thought_level") }
    var modeOption: ACPObject? { option("mode") }

    /// The values of a choice, in or out of groups.
    static func values(_ option: ACPObject?) -> [ACPObject] {
        (option?.objects("options") ?? []).flatMap { $0["options"] is [Any] ? $0.objects("options") : [$0] }
    }

    var model: String? { modelOption?.text("currentValue") ?? catalogue.text("currentModelId") }

    var models: [MakerModel] {
        let offered = catalogue.objects("availableModels"), current = model
        let listed = Self.values(modelOption).nonEmpty ?? offered.map { ["value": $0["modelId"] ?? "", "name": $0["name"] ?? "", "description": $0["description"] ?? ""] }
        return listed.compactMap { entry in
            guard let id = entry.text("value")?.nonEmpty else { return nil }
            let more = offered.first { $0.text("modelId") == id }, meta = more?.object("_meta")
            var efforts = (meta?.objects("reasoningEfforts") ?? []).compactMap { ACPEffort.read($0.text(["value", "id"]), $0.text("label"), $0.text("description")) }
            // "gemini-4-neon-high" is the high effort of "gemini-4-neon".
            if efforts.isEmpty { efforts = offered.compactMap { $0.text("modelId") }.filter { $0.hasPrefix(id + "-") }.compactMap { ACPEffort.known(String($0.dropFirst(id.count + 1))) } }
            if efforts.isEmpty, id == current { efforts = Self.values(effortOption).compactMap { ACPEffort.read($0.text("value"), $0.text("name"), $0.text("description")) } }
            return MakerModel(id: id, name: entry.text("name") ?? id, what: (entry.text("description") ?? more?.text("description"))?.nonEmpty, isDefault: id == usualModel,
                              efforts: ACPEffort.sorted(efforts), usualEffort: meta?.objects("reasoningEfforts").first { $0.flag("default") }?.text(["value", "id"]), takesPictures: takesPictures)
        }
    }

    var effort: String? {
        effortOption?.text("currentValue") ?? catalogue.objects("availableModels").first { $0.text("modelId") == model }?.object("_meta")?.text("reasoningEffort")
    }

    /// The modes it has, in Lanes' words where they're known.
    var modes: [MakerMode] {
        if dialect.modesAreKnown { return dialect.modes }
        let offered = Self.values(modeOption).nonEmpty?.map { (id: $0.text("value"), $0.text("name"), $0.text("description")) } ?? modesOffered.map { (id: $0.text("id"), $0.text("name"), $0.text("description")) }
        return offered.compactMap { id, name, what in
            guard let id else { return nil }
            return dialect.modes.first { $0.id == id } ?? MakerMode(id: id, name: name ?? id, what: what ?? "", kind: Self.kind(ofMode: id))
        }
    }

    private static func kind(ofMode id: String) -> MakerMode.Kind {
        let id = id.lowercased()
        let kinds: [(String, MakerMode.Kind)] = [("plan", .plan), ("edit", .edits), ("auto", .auto), ("yolo", .never), ("bypass", .never), ("ask", .ask), ("default", .ask)]
        return kinds.first { id.contains($0.0) }?.1 ?? .other
    }

    var currentMode: String? { modeOption?.text("currentValue") ?? mode }

    /// A mode that only opening a conversation sets.
    mutating func set(mode: String?) -> [MakerEvent] { self.mode = mode ?? self.mode; return choices() }

    private mutating func choices() -> [MakerEvent] {
        if usualModel == nil { usualModel = model }
        let models = MakerEvent.models(self.models, current: model, effort: effort), modes = MakerEvent.modes(self.modes, current: currentMode)
        defer { (toldModels, toldModes) = (models, modes) }
        return (models == toldModels ? [] : [models]) + (modes == toldModes ? [] : [modes])
    }

    /// Says again what's chosen, after a change that didn't work.
    mutating func sayChoices() -> [MakerEvent] { (toldModels, toldModes) = (nil, nil); return choices() }

    private mutating func used(_ tokens: Int?, of size: Int? = nil) -> [MakerEvent] {
        guard history == nil, let tokens, tokens > 0 else { return [] }
        let before = context
        context = (tokens, size ?? catalogue.objects("availableModels").first { $0.text("modelId") == model }?.object("_meta")?.whole("totalContextTokens") ?? context.size)
        return before == context ? [] : told()
    }

    private func told() -> [MakerEvent] { context.used > 0 ? [.context(used: context.used, size: context.size > 0 ? context.size : nil)] : [] }
}

private extension Array {
    var nonEmpty: Self? { isEmpty ? nil : self }
}

/// How hard a model can think, named the same for every maker.
enum ACPEffort {
    private static let order = ["none", "minimal", "low", "medium", "high", "xhigh", "max"]
    private static let names = ["none": "None", "minimal": "Minimal", "low": "Low", "medium": "Medium", "high": "High", "xhigh": "Extra high", "max": "Max"]

    static func known(_ id: String) -> MakerModel.Effort? { names[id].map { .init(id: id, name: $0) } }
    static func read(_ id: String?, _ name: String?, _ what: String?) -> MakerModel.Effort? {
        guard let id else { return nil }
        return .init(id: id, name: names[id] ?? name ?? id, what: what)
    }
    /// Least first; ones Lanes doesn't know stay where they were, at the end.
    static func sorted(_ efforts: [MakerModel.Effort]) -> [MakerModel.Effort] {
        efforts.enumerated().sorted { (order.firstIndex(of: $0.element.id) ?? 99, $0.offset) < (order.firstIndex(of: $1.element.id) ?? 99, $1.offset) }.map(\.element)
    }
}
