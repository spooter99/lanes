import Foundation

/// Turns what `codex app-server` says into what Lanes shows. No program and no clock of its own, so tests
/// can feed it what a real one said.
struct CodexTranslator {
    let folder: String
    private(set) var thread: String?
    /// The turn under way, as what it says about it is named.
    private(set) var turn: String?
    /// The same turn, as Codex wants it named to add to it or stop it: only a review has two names. Nil until it
    /// has really begun, since Codex refuses both before.
    private(set) var begun: String?
    private(set) var isWorking = false
    /// How many turns there were.
    private(set) var turns = 0
    /// What waits for the person.
    private(set) var waiting: [CodexQuestion] = []
    /// The last turn ended with a plan nobody has carried out.
    private(set) var planned = false
    /// It answers with the person's OpenAI account, not with a provider of their own.
    var needsAccount = true

    /// Turns that were stopped, and the commands of theirs that go on without them, by conversation: Codex leaves
    /// those running, and one that was about to run starts all the same.
    private var stoppedTurns: Set<String> = [], strays: [String: Set<String>] = [:]

    private var steps: [String: Step] = [:]
    private var helpers: [String: Helper] = [:]
    /// The words of a review, which can come a second time as a reply.
    private var review: String?
    /// The reply it's writing, as far as it came. Codex says no more about one that's cut off.
    private var reply: (id: String, words: String)?
    /// What it was given and hasn't got to yet, and what it never will: stopped before, Codex forgets it.
    private var unread: [(id: String, input: [[String: Any]])] = [], missed: [[String: Any]] = []
    private var summarised = false
    private var thoughts: [String: String] = [:]
    private var doing: String?
    private var windows: [String: Bucket] = [:]
    /// What was said last of these: Codex says them again with every step.
    private var toldLimits: [MakerLimit] = [], toldContext: MakerEvent?

    /// A step under way: what's needed to say more about it later.
    private struct Step {
        var item: CodexJSON
        var turn: String
        var began: Date?
        /// What it printed: the start, and the end of what came after.
        var head = "", tail = "", printed = 0, told = 0

        /// The item with what it printed so far.
        func withOutput(_ item: CodexJSON) -> CodexJSON {
            guard printed > 0 else { return item }
            let left = printed - head.utf8.count - tail.utf8.count
            return CodexJSON(item.fields.merging(["aggregatedOutput": left > 0 ? head + "\n…\n" + tail : head + tail]) { $1 })
        }
    }

    /// An agent Codex sent off, and what it has done so far.
    private struct Helper {
        var step: (id: String, call: ToolCall, date: Date?)?
        /// Its steps by name: one can end after the turn it was in.
        var steps: Set<String> = [], tokens: Int?, began: Date?, ended: Date?, answer = "", state = ToolCall.State.running
        /// Its turn, and its commands that run: what to stop when the person says stop.
        var turn: String?, commands: Set<String> = []
        /// The file changes it's at, in case it asks about them.
        var changes: [String: CodexJSON] = [:]
    }

    /// One of the plan's meters: its limits, and why one was reached.
    private struct Bucket {
        var name: String?
        var windows: [String: (used: Double, minutes: Int?, resets: Date?)] = [:]
        var reached: String?
    }

    private static let mostPrinted = 256_000

    init(folder: String) { self.folder = folder }

    // MARK: The conversation

    /// A conversation was started or carried on.
    mutating func opened(_ answer: CodexJSON) -> [MakerEvent] {
        guard let told = answer.object("thread"), let id = told.text("id") else { return [] }
        thread = id
        return [.started(conversation: id)] + (told.text("name").flatMap { $0.isEmpty ? nil : [.title($0)] } ?? [])
    }

    /// What was said before, oldest first.
    func history(_ turns: [CodexJSON]) -> [ChatItem] {
        turns.flatMap { turn -> [ChatItem] in
            let id = turn.text("id") ?? "", began = turn.date("startedAt"), items = turn.list("items")
            var out = items.flatMap { item in
                CodexSteps.items(item, id: Self.id(id, item), date: item.text("type") == "agentMessage" ? turn.date("completedAt") ?? began : began, folder: folder, over: true)
            }
            switch turn.text("status") {
            case "interrupted": out.append(ChatItem(id: id + "/end", date: turn.date("completedAt") ?? began, body: .note(.interrupted), maker: .codex))
            case "failed": out.append(ChatItem(id: id + "/end", date: turn.date("completedAt") ?? began, body: .note(.error(turn.object("error").map(CodexWords.problem) ?? "It stopped.")), maker: .codex))
            default: break
            }
            return out
        }
    }

    /// Codex names some things alike from one turn to the next, and the turn's own name stays when a
    /// conversation is carried on.
    private static func id(_ turn: String, _ item: CodexJSON) -> String { "\(turn)/\(item.text("id") ?? item.text("type") ?? "")" }

    /// It took a message. The answer to the request is what names the turn: a review says it began with another id.
    mutating func began(turn id: String?, answered: Bool = false) -> [MakerEvent] {
        if let id, answered || turn == nil { turn = id }
        guard !isWorking else { return [] }
        (isWorking, planned, summarised, review) = (true, false, false, nil)
        turns += 1
        return [.began]
    }

    /// A message on its way, by the name Codex gives back when it gets to it.
    mutating func sent(_ id: String, _ input: [[String: Any]]) { unread.append((id, input)) }

    /// Codex didn't take it.
    mutating func refused(_ id: String) { unread.removeAll { $0.id == id } }

    /// What it never got to, for the next message to bring along.
    mutating func takeMissed() -> [[String: Any]] {
        defer { missed = [] }
        return missed
    }

    // MARK: What it says

    mutating func heard(_ method: String, _ params: CodexJSON, now: Date = Date()) -> [MakerEvent] {
        if let other = params.text("threadId"), let thread, other != thread { return helped(other, method, params, now) }
        switch method {
        case "turn/started":
            begun = params.object("turn")?.text("id")
            return began(turn: begun)
        case "turn/completed": return ended(params.object("turn") ?? params, now)
        case "item/started", "item/completed":
            guard let item = params.object("item") else { return [] }
            return self.item(item, turn: params.text("turnId") ?? turn ?? "", over: method == "item/completed", at: params.dateMs("startedAtMs") ?? params.dateMs("completedAtMs") ?? now)
        case "item/agentMessage/delta":
            guard let words = params.text("delta"), !words.isEmpty, let item = params.text("itemId") else { return [] }
            let id = "\(params.text("turnId") ?? turn ?? "")/\(item)"
            if reply?.id == id { reply?.words += words } else { reply = (id, words) }
            return say(nil) + [.words(id: id, words)]
        case "item/plan/delta": return say("Writing a plan")
        case "item/reasoning/summaryPartAdded":
            thoughts[params.text("itemId") ?? ""] = ""
            return []
        case "item/reasoning/summaryTextDelta": return thought(params)
        case "item/commandExecution/outputDelta": return printed(params)
        case "item/fileChange/patchUpdated": return changed(params)
        case "item/mcpToolCall/progress": return say(params.text("message").map { CodexWords.short($0) })
        case "turn/plan/updated":
            return [.todos(params.list("plan").enumerated().map { index, step in
                let state: TodoItem.State = switch step.text("status") { case "completed": .done; case "inProgress": .doing; default: .waiting }
                return TodoItem(id: "\(index + 1)", text: step.text("step") ?? "", state: state)
            })]
        case "thread/tokenUsage/updated":
            guard let use = params.object("tokenUsage"), let used = use.object("last")?.whole("totalTokens") else { return [] }
            let now = MakerEvent.context(used: used, size: use.whole("modelContextWindow"))
            guard now != toldContext else { return [] }
            toldContext = now
            return [now]
        case "thread/compacted":
            // Older versions say it only this way.
            guard !summarised else { return [] }
            summarised = true
            return [.item(ChatItem(id: "\(params.text("turnId") ?? turn ?? "")/compacted", date: now, body: .note(.summarised), maker: .codex))]
        case "thread/name/updated": return params.text("threadName").map { $0.isEmpty ? [] : [.title($0)] } ?? []
        case "account/rateLimits/updated": return params.object("rateLimits").map { limits([$0]) } ?? []
        case "account/updated": return needsAccount && params.fields["authMode"] is NSNull ? [.signInNeeded] : []
        case "error":
            // One it can't get over ends the turn, which says it.
            guard params.flag("willRetry") == true else { return [] }
            return say(CodexWords.trying(params.object("error")?.text("message") ?? ""))
        case "warning", "guardianWarning":
            let words = params.text("message") ?? ""
            return CodexWords.isWorthSaying(words) ? [.notice(words)] : []
        case "configWarning":
            let words = [params.text("summary"), params.text("details")].compactMap { $0 }.joined(separator: " ")
            return CodexWords.isWorthSaying(words) ? [.notice("Codex's own settings: " + words)] : []
        case "model/rerouted":
            guard let to = params.text("toModel"), let from = params.text("fromModel") else { return [] }
            return [.notice("OpenAI answers with \(to) this time, in place of \(from).")]
        case "mcpServer/startupStatus/updated":
            guard params.text("status") == "failed", let name = params.text("name") else { return [] }
            if params.text("failureReason") == "reauthenticationRequired" { return [.notice("Codex's connection “\(name)” needs you to sign in again.")] }
            return [.notice("Codex's connection “\(name)” didn't start" + (params.text("error").map { ": " + CodexWords.short($0, 200) } ?? "."))]
        case "serverRequest/resolved": return settle { "\($0.request)" == "\(params.fields["requestId"] ?? "")" }
        default: return []
        }
    }

    /// Only when it changes.
    private mutating func say(_ what: String?) -> [MakerEvent] {
        guard doing != what else { return [] }
        doing = what
        return [.doing(what)]
    }

    private mutating func thought(_ params: CodexJSON) -> [MakerEvent] {
        let id = params.text("itemId") ?? "", sofar = thoughts[id] ?? ""
        // Its heading comes first; the rest isn't shown.
        guard sofar.utf8.count < 400 else { return [] }
        thoughts[id] = sofar + (params.text("delta") ?? "")
        return CodexWords.heading(thoughts[id]!).map { say($0) } ?? []
    }

    // MARK: Steps

    private mutating func item(_ item: CodexJSON, turn: String, over: Bool, at date: Date) -> [MakerEvent] {
        let id = Self.id(turn, item), known = steps[id], type = item.text("type")
        // It lost the connection halfway through a reply and went on with something else.
        if !over, !["agentMessage", "reasoning", "userMessage", "hookPrompt"].contains(type) { reply = nil }
        switch type {
        // The chat has the person's words already. Older versions don't say which of them it is: then it's the oldest.
        case "userMessage":
            if !over, !unread.isEmpty { unread.remove(at: item.text("clientId").map { id in unread.firstIndex { $0.id == id } ?? 0 } ?? 0) }
            return []
        case "hookPrompt", "functionCallOutput", "sleep": return []
        case "reasoning":
            guard over else {
                steps[id] = Step(item: item, turn: turn, began: date)
                return say("Thinking")
            }
            steps[id] = nil
            thoughts[item.text("id") ?? ""] = nil
            let seconds = known?.began.map { Int(date.timeIntervalSince($0).rounded()) } ?? 0
            return say(nil) + [.item(ChatItem(id: id, date: known?.began ?? date, body: .thinking(seconds: max(1, seconds)), maker: .codex))]
        case "agentMessage":
            guard over else { return say(nil) }
            reply = nil
            // A review's words come twice: at its end, and as a reply.
            if let review, review == item.text("text") { return [] }
            // The person stopped it, which the turn's end says.
            if item.text("id") == "review_rollout_assistant", item.text("text")?.hasPrefix("Review was interrupted.") == true { return [] }
            return CodexSteps.items(item, id: id, date: date, folder: folder).map { .item($0) }
        case "plan":
            guard over else { return say("Writing a plan") }
            planned = true
            return say(nil) + CodexSteps.items(item, id: id, date: date, folder: folder).map { .item($0) }
        case "enteredReviewMode": return over ? [] : say("Reviewing \(item.text("review") ?? "the changes")")
        case "exitedReviewMode":
            // Without words it's either stopped, or says so in the reply that follows.
            guard over, let words = item.text("review"), !words.isEmpty, review != words, words != "Reviewer failed to output a response." else { return [] }
            review = words
            return say(nil) + [.item(ChatItem(id: id, date: date, body: .text(words), maker: .codex))]
        case "contextCompaction":
            guard over else { return say("Making room in the conversation") }
            summarised = true
            return say(nil) + CodexSteps.items(item, id: id, date: date, folder: folder).map { .item($0) }
        case "collabAgentToolCall": return helper(item, id: id, over: over, at: date)
        case "subAgentActivity": return helperActivity(item, id: id, at: date)
        default:
            if !over, type == "commandExecution", stoppedTurns.contains(turn) { stray([item.text("id") ?? ""], in: thread) }
            let began = known?.began ?? date
            if over { steps[id] = nil } else { steps[id] = Step(item: item, turn: turn, began: began) }
            var full = item
            // Some versions leave out what it printed at the end.
            if over, item.text("type") == "commandExecution", (item.text("aggregatedOutput") ?? "").isEmpty, let known { full = known.withOutput(item) }
            // A step can end while the next is under way already; only a tool that said how far it is has that to take back.
            return (over && item.text("type") != "mcpToolCall" ? [] : say(nil)) + CodexSteps.items(full, id: id, date: began, folder: folder).map { .item($0) }
        }
    }

    /// What a command prints, as it comes. One that prints without end is told in pieces: its start and its latest.
    private mutating func printed(_ params: CodexJSON) -> [MakerEvent] {
        let id = "\(params.text("turnId") ?? turn ?? "")/\(params.text("itemId") ?? "")"
        // Taken out while it grows: with a second holder, every piece would copy all there is.
        guard let new = params.text("delta"), !new.isEmpty, var step = steps.removeValue(forKey: id) else { return [] }
        defer { steps[id] = step }
        step.printed += new.utf8.count
        if step.head.utf8.count < 24_000 { step.head += new } else {
            step.tail += new
            if step.tail.utf8.count > 24_000 { step.tail = String(step.tail.suffix(8_000)) }
        }
        guard step.printed > Self.mostPrinted else { return [.output(id: id, ChatTranscript.plain(new))] }
        guard step.printed - step.told > Self.mostPrinted else { return [] }
        step.told = step.printed
        return CodexSteps.items(step.withOutput(step.item), id: id, date: step.began, folder: folder).map { .item($0) }
    }

    private mutating func changed(_ params: CodexJSON) -> [MakerEvent] {
        let turn = params.text("turnId") ?? self.turn ?? "", id = "\(turn)/\(params.text("itemId") ?? "")"
        guard var step = steps[id], let changes = params.fields["changes"] else { return [] }
        step.item = CodexJSON(step.item.fields.merging(["changes": changes]) { $1 })
        steps[id] = step
        return CodexSteps.items(step.item, id: id, date: step.began, folder: folder).map { .item($0) }
    }

    /// The turns under way, by conversation. Stopping one leaves the agents it sent off at work.
    var underWay: [(thread: String, turn: String)] {
        guard let thread, let begun else { return [] }
        return [(thread, begun)] + helpers.filter { $0.value.state == .running }.sorted { $0.key < $1.key }.compactMap { id, helper in helper.turn.map { (id, $0) } }
    }

    private mutating func stray(_ commands: some Sequence<String>, in thread: String?) {
        guard let thread else { return }
        strays[thread, default: []].formUnion(commands)
    }

    /// Commands to end, by conversation: the person stopped what they're for. (What an earlier message left running,
    /// like a server, isn't in here: that's for /stop.)
    mutating func takeStrays() -> [String: Set<String>] {
        defer { strays = [:] }
        return strays.filter { !$0.value.isEmpty }
    }

    /// Nothing more will come of these.
    private mutating func drop(_ which: (Step) -> Bool) -> [MakerEvent] {
        let gone = steps.filter { which($0.value) }.sorted { $0.key < $1.key }
        for (id, _) in gone { steps[id] = nil }
        return gone.flatMap { id, step in CodexSteps.items(step.withOutput(step.item), id: id, date: step.began, folder: folder, over: true).map { .item($0) } }
    }

    /// The reply it was writing when it was cut off: the person has read it, so it stays.
    private mutating func cutOff(_ now: Date) -> [MakerEvent] {
        guard let (id, words) = reply else { return [] }
        reply = nil
        return CodexSteps.items(CodexJSON(["type": "agentMessage", "text": words]), id: id, date: now, folder: folder).map { .item($0) }
    }

    // MARK: The turn's end

    private mutating func ended(_ turn: CodexJSON, _ now: Date) -> [MakerEvent] {
        let id = turn.text("id") ?? self.turn ?? "", stopped = turn.text("status") != "completed"
        var out = settle { [thread] in $0.thread == nil || $0.thread == thread }
        if turn.text("status") == "interrupted" {
            stoppedTurns.insert(id)
            stray(steps.values.filter { $0.turn == id && $0.item.text("type") == "commandExecution" }.compactMap { $0.item.text("id") }, in: thread)
            missed += unread.flatMap(\.input)
        }
        // A command it left running goes on, and says so itself when it's done.
        out += drop { $0.item.text("type") != "commandExecution" || (stopped && $0.turn == id) }
        if stopped { out += cutOff(now) }
        (self.turn, begun, isWorking, doing, thoughts, reply, unread) = (nil, nil, false, nil, [:], nil, [])
        switch turn.text("status") {
        case "interrupted":
            planned = false
            out.append(.ended(.interrupted))
        case "failed":
            planned = false
            let error = turn.object("error") ?? CodexJSON([:])
            if error.text("codexErrorInfo") == "usageLimitExceeded" {
                // The one that's full; with several, the one that lasts longest.
                let full = windows.values.flatMap { $0.windows.values }.filter { $0.used >= 100 }.compactMap(\.resets).max()
                out.append(.ended(.limit(CodexWords.limit(windows.values.compactMap(\.reached).first, resets: full, now: now), resetsAt: full)))
            } else {
                if needsAccount, CodexWords.needsSignIn(error) { out.append(.signInNeeded) }
                out.append(.ended(.failed(CodexWords.problem(error))))
            }
        default: out.append(.ended(.done))
        }
        // An agent it sent off can still wait for an answer, though a turn's end does away with every question.
        return out + waiting.map { .asks($0.question) }
    }

    /// The program is gone. What it had under way goes no further.
    mutating func gone(_ how: MakerTurnEnd) -> [MakerEvent] {
        var out = settle { _ in true } + drop { _ in true } + cutOff(Date())
        for (id, var helper) in helpers where helper.state == .running {
            helper.state = .failed
            helpers[id] = helper
            out += tell(helper, now: Date())
        }
        if isWorking { out.append(.ended(how)) }
        (turn, begun, isWorking, doing) = (nil, nil, false, nil)
        return out
    }

    // MARK: Limits

    /// What it knew stays: an update can leave things out.
    mutating func limits(_ told: [CodexJSON]) -> [MakerEvent] {
        for one in told {
            let id = one.text("limitId") ?? "codex"
            var bucket = windows[id] ?? Bucket()
            bucket.name = one.text("limitName") ?? bucket.name
            bucket.reached = one.text("rateLimitReachedType") ?? bucket.reached
            for key in ["primary", "secondary"] {
                guard let window = one.object(key), let used = window.number("usedPercent") else { continue }
                bucket.windows[key] = (used, window.whole("windowDurationMins"), window.date("resetsAt"))
                if used < 100 { bucket.reached = one.text("rateLimitReachedType") }
            }
            windows[id] = bucket
        }
        let all = windows.sorted { ($0.key == "codex" ? "" : $0.key) < ($1.key == "codex" ? "" : $1.key) }.flatMap { id, bucket in
            bucket.windows.sorted { ($0.value.minutes ?? 0, $0.key) < ($1.value.minutes ?? 0, $1.key) }.map { key, window in
                let name = CodexWords.window(minutes: window.minutes)
                return MakerLimit(id: "\(id).\(key)", name: id == "codex" ? name : "\(bucket.name ?? id): \(name.prefix(1).lowercased() + name.dropFirst())", usedPercent: window.used, resetsAt: window.resets)
            }
        }
        // The time of a reset can come a moment apart.
        let same = all.count == toldLimits.count && zip(all, toldLimits).allSatisfy { new, old in
            new.name == old.name && new.usedPercent == old.usedPercent && abs((new.resetsAt ?? .distantPast).timeIntervalSince(old.resetsAt ?? .distantPast)) < 120
        }
        guard !same else { return [] }
        toldLimits = all
        return [.limits(all)]
    }

    // MARK: Questions

    /// nil when Lanes doesn't know the request.
    mutating func asked(_ method: String, request: Any, _ params: CodexJSON) -> [MakerEvent]? {
        let item = params.text("itemId") ?? "", helper = params.text("threadId").flatMap { $0 == thread ? nil : $0 }
        let about = helper == nil ? steps["\(params.text("turnId") ?? turn ?? "")/\(item)"]?.item : helpers[helper!]?.changes[item]
        guard let question = CodexQuestion.read(method, request: request, params, changes: about.map { CodexSteps.fileChanges($0, folder: folder) } ?? [], asker: helper == nil ? "Codex" : "An agent") else { return nil }
        waiting.append(question)
        return [.asks(question.question)]
    }

    /// The person answered: what goes back to Codex, or the question once more with what's missing.
    mutating func answer(_ id: String, _ answer: MakerAnswer, now: Date = Date()) -> (reply: (request: Any, result: [String: Any])?, events: [MakerEvent]) {
        guard let index = waiting.firstIndex(where: { $0.question.id == id }) else { return (nil, [.settled(question: id)]) }
        switch waiting[index].reply(to: answer) {
        case .again(let words): return (nil, [.asks(waiting[index].ask(again: words))])
        case .result(let result):
            let asked = waiting.remove(at: index)
            var events: [MakerEvent] = [.settled(question: id)]
            if let call = asked.record(answer) { events.append(.item(ChatItem(id: "\(turn ?? "")/\(asked.item ?? id)/\(id)", date: now, body: .tool(call), maker: .codex))) }
            return ((asked.request, result), events)
        }
    }

    private mutating func settle(_ which: (CodexQuestion) -> Bool) -> [MakerEvent] {
        let done = waiting.filter(which)
        waiting.removeAll(where: which)
        return done.map { .settled(question: $0.question.id) }
    }

    // MARK: Agents it sends off

    /// Older models' agents: one item to send it off, others to wait for it and to end it.
    private mutating func helper(_ item: CodexJSON, id: String, over: Bool, at date: Date) -> [MakerEvent] {
        let others = item.texts("receiverThreadIds"), states = item.object("agentsStates")
        var out: [MakerEvent] = []
        switch item.text("tool") {
        case "spawnAgent":
            var call = CodexSteps.helper(name: nil, prompt: item.text("prompt"))
            call.began = date
            if let thread = others.first {
                var helper = helpers[thread] ?? Helper()
                helper.step = (id, call, steps[id]?.began ?? date)
                helpers[thread] = helper
                steps[id] = nil
                return tell(helper, now: date)
            }
            if item.text("status") == "failed" { call.state = .failed }
            if over { steps[id] = nil } else { steps[id] = Step(item: item, turn: turn ?? "", began: date) }
            out = [.item(ChatItem(id: id, date: date, body: .tool(call), maker: .codex))]
        case "wait": out = say(over ? nil : "Waiting for its agents")
        case "sendInput" where over:
            var call = CodexSteps.step(.other, "Wrote to an agent", item.text("prompt") ?? "")
            call.state = item.text("status") == "failed" ? .failed : .done
            out = [.item(ChatItem(id: id, date: date, body: .tool(call), maker: .codex))]
        default: break
        }
        // What they came to, when it says.
        for other in others {
            guard var helper = helpers[other], let state = states?.object(other) else { continue }
            if let said = state.text("message"), !said.isEmpty { helper.answer = said }
            switch state.text("status") {
            case "completed", "shutdown": helper.state = .done
            case "errored", "notFound", "interrupted": helper.state = .failed
            default: continue
            }
            helper.ended = helper.ended ?? date
            helpers[other] = helper
            out += tell(helper, now: date)
        }
        return out
    }

    /// Newer models' agents, which have names.
    private mutating func helperActivity(_ item: CodexJSON, id: String, at date: Date) -> [MakerEvent] {
        guard let other = item.text("agentThreadId") else { return [] }
        var helper = helpers[other] ?? Helper()
        switch item.text("kind") {
        case "started" where helper.step == nil:
            var call = CodexSteps.helper(name: item.text("agentPath"), prompt: nil)
            call.began = date
            helper.step = (id, call, date)
        case "interrupted": (helper.state, helper.ended) = (.failed, date)
        default: return []
        }
        helpers[other] = helper
        return tell(helper, now: date)
    }

    /// Something an agent does in its own conversation. Only what it comes to is shown.
    private mutating func helped(_ thread: String, _ method: String, _ params: CodexJSON, _ now: Date) -> [MakerEvent] {
        var helper = helpers[thread] ?? Helper()
        defer { helpers[thread] = helper }
        switch method {
        case "turn/started":
            let again = helper.ended != nil
            (helper.state, helper.ended, helper.turn) = (.running, nil, params.object("turn")?.text("id"))
            helper.began = helper.began ?? now
            return again ? tell(helper, now: now) : []
        case "item/started", "item/completed":
            guard let item = params.object("item"), let id = item.text("id") else { return [] }
            let over = method == "item/completed"
            if over || item.text("type") != "commandExecution" { helper.commands.remove(id) } else { helper.commands.insert(id) }
            if !over, item.text("type") == "commandExecution", let turn = params.text("turnId"), stoppedTurns.contains(turn) { stray([id], in: thread) }
            helper.changes[id] = over || item.text("type") != "fileChange" ? nil : item
            switch item.text("type") {
            case "agentMessage": if over { helper.answer = item.text("text") ?? helper.answer }
            case "userMessage", "reasoning", "plan", "contextCompaction", "hookPrompt": break
            default: helper.steps.insert(id)
            }
            return []
        case "thread/tokenUsage/updated":
            helper.tokens = params.object("tokenUsage")?.object("total")?.whole("totalTokens") ?? helper.tokens
            return []
        case "turn/completed":
            let status = params.object("turn")?.text("status")
            if status == "interrupted" {
                if let turn = params.object("turn")?.text("id") { stoppedTurns.insert(turn) }
                stray(helper.commands, in: thread)
            }
            helper.state = status == "completed" ? .done : .failed
            helper.ended = now
            if helper.state == .failed, helper.answer.isEmpty, let error = params.object("turn")?.object("error") { helper.answer = CodexWords.problem(error) }
            return settle { $0.thread == thread } + tell(helper, now: now)
        case "serverRequest/resolved": return settle { "\($0.request)" == "\(params.fields["requestId"] ?? "")" }
        default: return []
        }
    }

    private func tell(_ helper: Helper, now: Date) -> [MakerEvent] {
        guard let (id, step, date) = helper.step else { return [] }
        var call = step
        call.state = helper.state
        call.output = ChatTranscript.clip(helper.answer)
        if helper.state != .running { call.spent = Spent(seconds: helper.began.map { max(1, Int((helper.ended ?? now).timeIntervalSince($0).rounded())) }, tokens: helper.tokens, steps: helper.steps.count) }
        return [.item(ChatItem(id: id, date: date, body: .tool(call), maker: .codex))]
    }
}
