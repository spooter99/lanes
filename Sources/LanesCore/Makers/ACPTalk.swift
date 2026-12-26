import Foundation

/// A conversation with an ACP agent, from its first greeting to its end: what to send, in which order, and what
/// its answers mean. Like the translator it only takes messages in and gives messages and events out;
/// `ACPLink` moves them.
struct ACPTalk {
    enum Phase: Equatable { case opening, settling, ready, signedOut, over }
    private enum Asked { case hello, signIn, new, resume, load, prompt, model, effort, mode, reopen, close }
    private enum Change: Equatable { case model(String), effort(String), mode(String) }

    let start: MakerStart
    private let version: String
    private(set) var phase = Phase.opening
    private(set) var translator: ACPTranslator
    /// Messages for the agent, in order.
    private var outgoing: [ACPObject] = []
    /// When to be asked again though nothing came: it waits, but not for ever.
    var wakeAt: Date? { [openBy, settleAt, changeBy, stopBy, quietAt].compactMap { $0 }.min() }
    /// It has this long to open a conversation.
    private var openBy: Date?
    /// A question about a new folder has come by then, if there is one.
    private var settleAt: Date?
    /// It has this long to make a change.
    private var changeBy: Date?
    /// It was told to stop, and has this long to do it.
    private var stopBy: Date?
    /// Where it doesn't say when something it began by itself is over: quiet until then, it is.
    private var quietAt: Date?

    private var requests: [Int: Asked] = [:]
    private var lastRequest = 0
    private var abilities: ACPObject = [:]
    private var defaultSignIn: String?
    private var triedSignIn = false
    private var carriesOn = false
    private var hasSpoken = false
    private var prompts: Set<Int> = []
    /// Changes to make one after another: the choices depend on each other.
    private var changes: [Change] = []
    /// The request that makes the one under way.
    private var changing: Int?
    /// The mode it's being set to.
    private var nextMode: String?
    /// What the person wants it set to, also when its conversation is opened once more.
    private var wanted: (model: String?, effort: String?, mode: String?)
    /// A message that waits: for a change to be made, or until the person has said whether the folder is trusted.
    private var held: [ACPObject]?
    private var startsAgain = false

    private var dialect: ACPDialect { translator.dialect }

    init(dialect: ACPDialect, start: MakerStart, version: String, files: ACPFiles = .none, newId: @escaping () -> String = { UUID().uuidString }) {
        (self.start, self.version) = (start, version)
        translator = ACPTranslator(dialect: dialect, folder: start.folder, onlyLooks: start.onlyLooks, tools: start.tools, files: files, newId: newId)
        // One that may only look has no use for another mode.
        wanted = (start.model, start.effort, start.onlyLooks ? nil : start.mode)
        translator.opens(in: wanted.mode)
    }

    /// A turn is under way, or about to be.
    var isWorking: Bool { isBusy || held != nil }
    private var isBusy: Bool { translator.working || !prompts.isEmpty }
    private var isChanging: Bool { changing != nil || !changes.isEmpty }
    var takesPictures: Bool { translator.takesPictures }

    mutating func sending() -> [ACPObject] {
        defer { outgoing = [] }
        outgoing += translator.replies
        translator.replies = []
        return outgoing
    }

    @discardableResult private mutating func request(_ method: String, _ params: ACPObject, _ asked: Asked) -> Int {
        // Answers that wait go first: the order matters after a stop.
        outgoing += translator.replies
        translator.replies = []
        lastRequest += 1
        requests[lastRequest] = asked
        if asked == .prompt { prompts.insert(lastRequest) }
        outgoing.append(["jsonrpc": "2.0", "id": lastRequest, "method": method, "params": params])
        return lastRequest
    }

    /// Asks for a change. One that's never answered is given up, so nothing waits for it for ever.
    private mutating func ask(_ method: String, _ params: ACPObject, _ asked: Asked, _ now: Date) {
        changing = request(method, params, asked)
        changeBy = now.addingTimeInterval([.close, .reopen].contains(asked) ? 60 : 20)
    }

    // MARK: Opening

    static func hello(_ dialect: ACPDialect, version: String, onlyLooks: Bool = false) -> ACPObject {
        // Only what Lanes really does: agents read and write files and run commands themselves.
        var can: ACPObject = ["fs": ["readTextFile": false, "writeTextFile": false], "terminal": false, "plan": ACPObject(), "elicitation": ["form": ACPObject()],
                              "session": ["notices": ACPObject(), "compaction": ACPObject()], "subagents": ACPObject()]
        if !dialect.abilities.isEmpty, !onlyLooks { can["_meta"] = dialect.abilities }
        return ["protocolVersion": 1, "clientCapabilities": can, "clientInfo": ["name": "lanes", "title": "Lanes", "version": version]]
    }

    mutating func begin(_ now: Date) {
        openBy = now.addingTimeInterval(90)
        request("initialize", Self.hello(dialect, version: version, onlyLooks: start.onlyLooks), .hello)
    }

    private func place(_ more: ACPObject = [:]) -> ACPObject {
        var params: ACPObject = ["cwd": start.folder, "mcpServers": start.tools.map { tool in
            ["name": tool.name, "command": tool.command, "args": tool.arguments, "env": tool.environment.sorted { $0.key < $1.key }.map { ["name": $0.key, "value": $0.value] }] as ACPObject
        }]
        var instructions = start.instructions
        if !start.folders.isEmpty {
            if abilities.object("sessionCapabilities")?["additionalDirectories"] is ACPObject { params["additionalDirectories"] = start.folders } else {
                instructions = [instructions, "You may also work in these folders:\n" + start.folders.joined(separator: "\n")].compactMap { $0 }.joined(separator: "\n\n")
            }
        }
        let meta = dialect.opening(nextMode ?? translator.openedIn, instructions, start.onlyLooks)
        if !meta.isEmpty { params["_meta"] = meta }
        return params.merging(more) { $1 }
    }

    private mutating func open() {
        let own = abilities.object("sessionCapabilities")
        if let conversation = start.conversation?.nonEmpty, !startsAgain {
            if own?["resume"] is ACPObject {
                // What it says of the conversation before its answer counts too: its commands come then.
                translator.opened(conversation, again: true)
                request("session/resume", place(["sessionId": conversation]), .resume)
                return
            }
            if abilities.flag("loadSession") { return load(conversation) }
        }
        carriesOn = false
        request("session/new", place(), .new)
    }

    private mutating func load(_ conversation: String) {
        translator.opened(conversation)
        translator.replays()
        request("session/load", place(["sessionId": conversation]), .load)
    }

    /// The conversation is there. What the person chose is set before anything is said.
    private mutating func opened(_ id: String, _ result: ACPObject, _ now: Date) -> [MakerEvent] {
        translator.opened(id)
        translator.opens(in: nextMode ?? translator.openedIn, again: carriesOn)
        let out = translator.set(result)
        (phase, openBy, nextMode, changes) = (.settling, nil, nil, [])
        if let model = wanted.model, model != translator.model, translator.models.contains(where: { $0.id == model }) { changes.append(.model(model)) }
        if let effort = wanted.effort { changes.append(.effort(effort)) }
        // Where it's not known, it's said: a plan it was left in would go on under "Ask first".
        if let mode = wanted.mode ?? (dialect.modesAreKnown ? dialect.modes.first?.id : nil), mode != translator.currentMode, translator.modes.contains(where: { $0.id == mode }) { changes.append(.mode(mode)) }
        // Its question about a new folder comes a moment after the conversation.
        settleAt = now.addingTimeInterval(dialect.asksForTrust && !carriesOn && !start.onlyLooks ? 0.15 : 0)
        return out + change(now)
    }

    /// Makes the next change, one at a time.
    private mutating func change(_ now: Date) -> [MakerEvent] {
        guard changing == nil else { return [] }
        var later: [Change] = []
        defer { changes = later + changes }
        while !changes.isEmpty {
            let next = changes.removeFirst(), session = translator.conversation
            switch next {
            case .model(let id):
                guard id != translator.model else { continue }
                if let option = translator.modelOption?.text("id") { ask("session/set_config_option", ["sessionId": session, "configId": option, "value": id], .model, now) } else { ask("session/set_model", ["sessionId": session, "modelId": id], .model, now) }
                return []
            case .effort(let id):
                guard id != translator.effort, let option = translator.effortOption, ACPTranslator.values(option).contains(where: { $0.text("value") == id }) else { continue }
                ask("session/set_config_option", ["sessionId": session, "configId": option.text("id") ?? "", "value": id], .effort, now)
                return []
            case .mode(let id):
                if id == translator.openedIn, id == translator.currentMode { continue }
                if takesOpening(id) {
                    // Not under a turn: it's made as soon as that's over.
                    if isBusy { later.append(next); continue }
                    nextMode = id
                    ask("session/close", ["sessionId": session], .close, now)
                    return translator.hasLeftSomething ? [.notice("\(translator.name) stopped what it had going in the background, because its mode changed.")] : []
                }
                nextMode = id
                // Back to how it was opened has the usual mode's name.
                let named = id == translator.openedIn ? dialect.modes.first?.id ?? id : id
                if let option = translator.modeOption?.text("id") { ask("session/set_config_option", ["sessionId": session, "configId": option, "value": named], .mode, now) } else { ask("session/set_mode", ["sessionId": session, "modeId": named], .mode, now) }
                return []
            }
        }
        return []
    }

    /// Some modes only come with opening it, so it's closed and opened again, where it was. What counts is how it
    /// was opened: such a mode is still there under another it's in for the moment.
    private func takesOpening(_ mode: String) -> Bool { mode != translator.openedIn && (dialect.openingModes[mode] != nil || translator.openedIn != nil) }

    /// It didn't answer when it was asked for a change.
    private mutating func stalled(_ now: Date) -> [MakerEvent] {
        guard let asked = changing.flatMap({ requests[$0] }), ![.close, .reopen].contains(asked) else { return over(problem: "\(dialect.maker.program) didn't answer.", now) }
        (changing, changeBy) = (nil, nil)
        if asked == .mode { nextMode = nil }
        return [.notice("\(translator.name) didn't answer when it was asked to switch to \(Self.what(asked)).")] + translator.sayChoices()
    }

    private static func what(_ asked: Asked) -> String { asked == .model ? "that model" : asked == .effort ? "that effort" : "that mode" }

    /// What can go on now: the next change, the start, and then the message that waited for them.
    private mutating func goOn(_ now: Date) -> [MakerEvent] {
        var out: [MakerEvent] = []
        if phase == .settling || phase == .ready && !isBusy { out += change(now) }
        if let at = settleAt, at <= now { settleAt = nil }
        if phase == .settling, !isChanging, settleAt == nil {
            phase = .ready
            out += [.started(conversation: translator.conversation)] + translator.sayChoices()
            if startsAgain, start.conversation != nil, !hasSpoken, !trusted { out.append(.notice("\(translator.name) couldn't find its part of this conversation, so it starts afresh.")) }
        }
        if phase == .ready, let held, !isChanging, !asksForTrust { self.held = nil; out += prompt(held, now) }
        return out
    }

    /// It was opened a second time only so the project's instructions count.
    private var trusted = false
    private var asksForTrust: Bool { translator.asked.contains { if case .trust = $0.kind { return true } else { return false } } }

    // MARK: What comes in

    mutating func take(_ message: ACPObject, now: Date) -> [MakerEvent] {
        guard phase != .over else { return [] }
        var out: [MakerEvent]
        if message["method"] == nil {
            guard let id = message.whole("id"), let asked = requests.removeValue(forKey: id) else { return [] }
            out = answered(asked, id: id, message.object("result") ?? [:], message.object("error"), now)
        } else if message.text("method") == "$/cancel_request" {
            let gone = message.object("params")?["requestId"]
            out = translator.gaveUp { "\($0.request)" == "\(gone ?? "")" }
        } else {
            out = translator.take(message, now: now)
            // Asked at the start of a conversation. In one that carries on, it was then.
            if carriesOn, let trust = translator.asked.first(where: { if case .trust = $0.kind { return true } else { return false } }) {
                out.removeAll { $0 == .asks(trust.question) }
                _ = translator.answer(trust.question.id, .cancel, now)
            }
        }
        quietAt = translator.byItself && !dialect.tellsItsEnds && !translator.isAtSomething ? now.addingTimeInterval(4) : nil
        if !isBusy { stopBy = nil }
        return out + goOn(now)
    }

    private mutating func answered(_ asked: Asked, id: Int, _ result: ACPObject, _ error: ACPObject?, _ now: Date) -> [MakerEvent] {
        switch asked {
        case .hello:
            if let error { return fail(error, now) }
            abilities = result.object("agentCapabilities") ?? [:]
            defaultSignIn = result.object("_meta")?.text("defaultAuthMethodId")
            translator.introduced(result)
            carriesOn = start.conversation?.nonEmpty != nil
            open()
            return []
        case .signIn:
            guard error == nil else { return signedOut() }
            open()
            return []
        case .new, .resume, .load:
            if let error {
                if ACPProblem.isSignedOut(error) {
                    if asked == .load { _ = translator.replayed(now) }
                    guard !triedSignIn, let known = defaultSignIn, dialect.quietSignIns.contains(known) else { return signedOut() }
                    triedSignIn = true
                    request("authenticate", ["methodId": known], .signIn)
                    return []
                }
                switch asked {
                case .new: return fail(error, now)
                case .resume where abilities.flag("loadSession"): load(start.conversation ?? "")
                default:
                    _ = translator.replayed(now)
                    startsAgain = true
                    open()
                }
                return []
            }
            let before = asked == .load ? translator.replayed(now) : []
            return before + opened(result.text("sessionId") ?? start.conversation ?? "", result, now)
        case .prompt:
            prompts.remove(id)
            // A message that joined the turn took its place: the turn ends with the last of them.
            guard prompts.isEmpty else { return [] }
            return error.map { translator.ended(error: $0, now) } ?? translator.ended(result, now)
        case .model, .effort, .mode:
            // One that was given up: only what it says it's set to counts.
            guard id == changing else { return translator.set(result) }
            (changing, changeBy) = (nil, nil)
            defer { if asked == .mode { nextMode = nil } }
            if let error { return [.notice("\(translator.name) couldn't switch to \(Self.what(asked)): \(ACPProblem.plain(error.text("message") ?? "it didn't say why"))")] + translator.sayChoices() }
            return translator.set(result) + (asked == .mode ? translator.set(mode: nextMode) : [])
        case .close:
            ask("session/resume", place(["sessionId": translator.conversation]), .reopen, now)
            return []
        case .reopen:
            (changing, changeBy) = (nil, nil)
            if let error {
                // Nothing was said in it yet, so there was nothing to open again.
                guard !hasSpoken, !carriesOn else { return fail(error, now) }
                openAfresh(now)
                return []
            }
            // Now it's in none of those, so another can be set the usual way.
            translator.opens(in: nextMode, again: true)
            if let nextMode { changes.insert(.mode(nextMode), at: 0) }
            nextMode = nil
            return translator.set(result)
        }
    }

    /// Another conversation in place of this one, where nothing was said yet.
    private mutating func openAfresh(_ now: Date) {
        (startsAgain, trusted, phase, openBy) = (true, true, .opening, now.addingTimeInterval(90))
        open()
    }

    private mutating func signedOut() -> [MakerEvent] {
        waitsForNothing()
        phase = .signedOut
        return [.signInNeeded]
    }

    private mutating func waitsForNothing() { (openBy, settleAt, changeBy, stopBy, quietAt) = (nil, nil, nil, nil, nil) }

    /// It answered, but can't be talked to.
    private mutating func fail(_ error: ACPObject, _ now: Date) -> [MakerEvent] {
        if ACPProblem.isSignedOut(error) { return signedOut() }
        let words = ACPProblem.plain((error["data"] as? ACPObject)?.text("message") ?? error.text("message") ?? "")
        return over(problem: "\(dialect.maker.program) couldn't start a conversation." + (words.isEmpty ? "" : " It says: \(words)"), now)
    }

    // MARK: What the person does

    /// A message for it. False when it has to wait for the turn's end.
    mutating func send(_ text: String, _ blocks: [ACPObject], now: Date) -> (went: Bool, events: [MakerEvent]) {
        guard phase == .ready, held == nil else { return (false, []) }
        if isBusy { guard dialect.steers, !prompts.isEmpty, stopBy == nil else { return (false, []) } }
        translator.lastMessage = text
        let content = blocks + (text.isEmpty ? [] : [["type": "text", "text": text]])
        // A change that's being made comes first, and whether the project's own instructions count.
        if !isBusy, isChanging || asksForTrust { held = content; return (true, []) }
        return (true, prompt(content, now))
    }

    private mutating func prompt(_ content: [ACPObject], _ now: Date) -> [MakerEvent] {
        hasSpoken = true
        request("session/prompt", ["sessionId": translator.conversation, "prompt": content], .prompt)
        return translator.began(now)
    }

    mutating func interrupt(_ now: Date) -> [MakerEvent] {
        if held != nil {
            held = nil
            return translator.stops() + [.ended(.interrupted)]
        }
        guard translator.working, stopBy == nil else { return [] }
        stopBy = now.addingTimeInterval(10)
        outgoing.append(["jsonrpc": "2.0", "method": "session/cancel", "params": ["sessionId": translator.conversation]])
        return translator.stops()
    }

    mutating func answer(_ question: String, _ answer: MakerAnswer, now: Date) -> [MakerEvent] {
        guard let (asked, result, events) = translator.answer(question, answer, now) else { return [] }
        // The instructions count from the next conversation on. This one is empty yet, so it becomes that.
        if case .trust = asked.kind, result.text("outcome") == "trust", !hasSpoken {
            outgoing += translator.replies
            translator.replies = []
            openAfresh(now)
            return events
        }
        return events + goOn(now)
    }

    mutating func set(model: String, effort: String?, now: Date) -> [MakerEvent] {
        (wanted.model, wanted.effort) = (model, effort)
        changes.removeAll { if case .mode = $0 { return false } else { return true } }
        changes += [.model(model)] + (effort.map { [.effort($0)] } ?? [])
        return phase == .ready ? change(now) : []
    }

    mutating func set(mode: String, now: Date) -> [MakerEvent] {
        guard translator.modes.contains(where: { $0.id == mode }) else { return [] }
        wanted.mode = mode
        changes.removeAll { if case .mode = $0 { return true } else { return false } }
        changes.append(.mode(mode))
        guard phase == .ready else { return [] }
        return change(now) + (isBusy && takesOpening(mode) ? [.notice("\(translator.name) changes to that when this turn is over.")] : [])
    }

    // MARK: Time and ends

    /// The time it asked to be woken at has come.
    mutating func wake(_ now: Date) -> [MakerEvent] {
        guard let due = wakeAt, due <= now else { return [] }
        if let openBy, openBy <= now { return over(problem: "\(dialect.maker.program) didn't answer.", now) }
        var out: [MakerEvent] = []
        if let by = changeBy, by <= now { out += stalled(now) }
        // It didn't stop when it was told to: the chat goes on without it.
        if let by = stopBy, by <= now { (stopBy, prompts) = (nil, []); out += translator.end(.interrupted, now) }
        if let at = quietAt, at <= now {
            quietAt = nil
            if translator.byItself { out += translator.ended(["stopReason": "end_turn"], now) }
        }
        return out + goOn(now)
    }

    /// The program is gone, or it's no use.
    mutating func over(problem: String?, _ now: Date) -> [MakerEvent] {
        guard phase != .over else { return [] }
        let stopped = stopBy != nil
        waitsForNothing()
        (phase, prompts) = (.over, [])
        let ends = translator.end(problem.flatMap { stopped ? nil : .failed($0) } ?? .interrupted, now, forGood: true) + (held != nil ? [.ended(.interrupted)] : [])
        held = nil
        return ends + [.closed(problem: problem)]
    }
}
