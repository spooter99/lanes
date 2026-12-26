import Foundation
import Testing
@testable import LanesCore

/// GitHub's Macs have three cores and start every test at once, so a program can take a while to get its turn.
let patience: Double = ProcessInfo.processInfo.environment["CI"] == nil ? 1 : 4

/// What a program says, kept as it comes.
actor CodexEar {
    private(set) var heard: [MakerEvent] = []
    private var read = 0
    private var over = false
    nonisolated let link: any MakerLink
    /// Its folder, which is there as long as this is.
    private let place: TempDir

    init(_ link: any MakerLink, in place: TempDir) {
        (self.link, self.place) = (link, place)
        Task {
            for await event in link.events { await self.hear(event) }
            await self.end()
        }
    }

    private func end() { over = true }

    private func hear(_ event: MakerEvent) { heard.append(event) }

    /// The next event that fits, from where the last one was found.
    @discardableResult
    func next(_ what: String, within seconds: Double = 30, where fits: @Sendable (MakerEvent) -> Bool) async throws -> MakerEvent {
        let end = Date().addingTimeInterval(seconds * patience)
        while Date() < end {
            while read < heard.count {
                read += 1
                if fits(heard[read - 1]) { return heard[read - 1] }
            }
            if over { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        throw Missing(what: what, last: heard.suffix(8).map { String("\($0)".prefix(300)) })
    }

    struct Missing: Error { let what: String, last: [String] }

    func ended() async throws -> MakerTurnEnd {
        guard case .ended(let how) = try await next("the turn's end", where: { if case .ended = $0 { return true } else { return false } }) else { throw Missing(what: "end", last: []) }
        return how
    }

    func asked() async throws -> MakerQuestion {
        guard case .asks(let question) = try await next("a question", where: { if case .asks = $0 { return true } else { return false } }) else { throw Missing(what: "question", last: []) }
        return question
    }

    func started() async throws -> String {
        guard case .started(let id) = try await next("the start", where: { if case .started = $0 { return true } else { return false } }) else { throw Missing(what: "start", last: []) }
        return id
    }

    /// Everything so far.
    var said: Said { Said(heard: heard) }
}

struct Said: Sendable {
    let heard: [MakerEvent]

    /// The conversation as the app keeps it: the latest of each item, in the order they came.
    var items: [ChatItem] {
        var out: [ChatItem] = [], places: [String: Int] = [:]
        for case .item(let item) in heard {
            if let place = places[item.id] { out[place] = item } else { places[item.id] = out.count; out.append(item) }
        }
        return out
    }

    var calls: [ToolCall] { items.compactMap { if case .tool(let call) = $0.body { return call } else { return nil } } }
    var texts: [String] { items.compactMap { if case .text(let text) = $0.body { return text } else { return nil } } }
    var history: [ChatItem] { heard.lazy.compactMap { if case .history(let items) = $0 { return items } else { return nil } }.first ?? [] }
    var questions: [MakerQuestion] { heard.compactMap { if case .asks(let question) = $0 { return question } else { return nil } } }
    var todos: [[TodoItem]] { heard.compactMap { if case .todos(let list) = $0 { return list } else { return nil } } }
}

/// The link with the demo's stand-in for Codex, which speaks the same protocol.
@Suite("Codex, with the demo's stand-in") struct CodexLinkTests {
    static let standIn = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../scripts/demo/codex").standardizedFileURL.path

    private func program(_ place: TempDir, _ extra: [String: String] = [:]) -> MakerProgram {
        MakerProgram(maker: .codex, path: Self.standIn, environment: ["PATH": "/usr/bin:/bin", "HOME": place.url.path, "CODEX_HOME": place.path("codex").path, "DEMO_CODEX_PACE": "0.02"].merging(extra) { $1 })
    }

    private func shop() -> TempDir {
        let place = TempDir("codex")
        place.write("shop/src/cart.ts", "import { round } from './money'\n\nexport function total(lines: Line[]) {\n  const sum = lines.reduce((a, l) => a + l.price * l.qty, 0)\n  return round(sum)\n}\n")
        return place
    }

    private func open(_ place: TempDir, _ extra: [String: String] = [:], conversation: String? = nil, mode: String? = nil, onlyLooks: Bool = false) -> CodexEar {
        CodexEar(CodexEngine().open(program(place, extra), MakerStart(folder: place.path("shop").path, conversation: conversation, mode: mode, onlyLooks: onlyLooks)), in: place)
    }

    @Test func aCheckWithoutAConversation() async throws {
        let place = shop()
        let check = await CodexEngine().check(program(place))
        #expect(check.signedIn == true && check.plan == "ChatGPT Plus" && check.problem == nil)
        #expect(check.models.map(\.name) == ["GPT Demo Sol", "GPT Demo Terra", "GPT Demo Luna"] && check.models[0].isDefault)
        #expect(check.models[0].efforts.map(\.name) == ["Low", "Medium", "High", "Extra high"] && check.models[0].usualEffort == "medium")
        #expect(check.limits.map(\.name) == ["Last 5 hours", "This week"] && check.limits[0].usedPercent == 34 && check.limits[0].resetsAt! > Date())
        #expect(check.modes.map(\.kind) == [.ask, .edits, .plan])
        let out = await CodexEngine().check(program(place, ["DEMO_CODEX_SIGNED_OUT": "1"]))
        #expect(out.signedIn == false && out.plan == nil && out.limits.isEmpty && !out.models.isEmpty)
        let missing = await CodexEngine().check(MakerProgram(maker: .codex, path: "/nowhere/codex", environment: [:]))
        #expect(missing.problem?.hasPrefix("Codex couldn't be started") == true)
        let old = place.write("old-codex", "#!/bin/sh\necho \"error: unrecognized subcommand 'app-server'\" >&2\nexit 2\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: old.path)
        #expect(await CodexEngine().check(MakerProgram(maker: .codex, path: old.path, environment: [:])).problem == "This Codex is too old for Lanes. Update it with npm install -g @openai/codex")
    }

    @Test func filesAreChangedOnlyAfterAYes() async throws {
        let place = shop(), before = place.read("shop/src/cart.ts"), ear = open(place)
        _ = try await ear.started()
        #expect(await ear.link.send(MakerMessage("Edit the cart")))
        try await ear.next("began") { $0 == .began }
        let question = try await ear.asked()
        #expect(question.kind == .change && question.title == "Change 2 files?" && question.changes.map { ($0.path as NSString).lastPathComponent } == ["cart.ts", "discount.ts"])
        #expect(question.changes[1].isNew && question.changes[0].added == 3 && question.changes[0].removed == 2)
        #expect(question.options.map(\.name) == ["Allow", "Allow for this session", "Don't allow", "Don't allow, and stop"])
        #expect(place.read("shop/src/cart.ts") == before)
        await ear.link.answer(question.id, .option("accept"))
        let test = try await ear.asked()
        await ear.link.answer(test.id, .option("accept"))
        let run = try await ear.asked()
        #expect(run.kind == .command && run.detail == "npm test" && run.title == "Run this command?")
        await ear.link.answer(run.id, .cancel)
        #expect(try await ear.ended() == .done)
        #expect(place.read("shop/src/discount.ts")?.contains("WELCOME10") == true && place.read("shop/src/cart.ts")?.contains("discounted") == true)
        let said = await ear.said, calls = said.calls
        #expect(calls.contains { $0.kind == .edit && $0.title == "Edited cart.ts" && $0.state == .done && $0.change?.added == 3 })
        #expect(calls.contains { $0.kind == .write && $0.title == "Created discount.ts" })
        #expect(calls.contains { $0.kind == .command && $0.state == .failed && $0.output == "It wasn't allowed to run." })
        #expect(said.todos.first?.first?.state == .doing && said.todos.last?.allSatisfy { $0.state == .done } == true)
        #expect(said.texts.last?.contains("I didn't run the tests.") == true)
        await ear.link.close()
        try await ear.next("closed") { $0 == .closed(problem: nil) }
        #expect(ear.link.pid == nil)
    }

    @Test func aMessageThatComesWhileItWorksJoinsIn() async throws {
        let place = shop(), ear = open(place, ["DEMO_CODEX_PACE": "0.1"], mode: "edits")
        _ = try await ear.started()
        // Two at once: whichever comes second waits for the first to have its turn, then joins it.
        async let first = ear.link.send(MakerMessage("Do it slowly"))
        async let second = ear.link.send(MakerMessage("Slowly, please"))
        let went = await [first, second]
        #expect(went == [true, true])
        #expect(try await ear.ended() == .done)
        let said = await ear.said
        #expect(said.texts.contains { $0.hasPrefix("Noted: ") } && said.heard.filter { $0 == .began }.count == 1)
        await ear.link.close()
    }

    @Test func stoppingIsQuickAndTheConversationGoesOn() async throws {
        let place = shop(), ear = open(place, ["DEMO_CODEX_PACE": "1"], mode: "edits")
        let id = try await ear.started()
        #expect(await ear.link.send(MakerMessage("Build it")))
        try await ear.next("output") { if case .output(_, let text) = $0 { return text.contains("bundling") } else { return false } }
        let asked = Date()
        await ear.link.interrupt()
        #expect(try await ear.ended() == .interrupted && Date().timeIntervalSince(asked) < 2)
        let stopped = await ear.said.calls.last
        #expect(stopped?.state == .failed && stopped?.output.contains("[1/8] bundling cart") == true)
        await ear.link.close()
        // Carried on with later: what was said comes back, and the same id.
        let again = open(place, conversation: id)
        #expect(try await again.started() == id)
        try await again.next("history") { if case .models = $0 { return true } else { return false } }
        let history = await again.said.history
        #expect(history.first?.body == .user(text: "Build it", images: []) && history.last?.body == .note(.interrupted))
        #expect(await again.link.send(MakerMessage("What's here?")))
        #expect(try await again.ended() == .done)
        await again.link.close()
    }

    /// Codex refuses a stop before the turn has begun, and stops a review only by the name it began with.
    @Test func aStopCountsWheneverItComes() async throws {
        let ear = open(shop(), ["DEMO_CODEX_PACE": "1"], mode: "edits")
        // Before it's even open.
        async let early = ear.link.send(MakerMessage("Build it"))
        while await !ear.said.heard.contains(where: { if case .modes = $0 { return true } else { return false } }) { try await Task.sleep(nanoseconds: 1_000_000) }
        await ear.link.interrupt()
        #expect(await early)
        #expect(try await ear.ended() == .interrupted)
        for (words, wait) in [("Build it", 0), ("Build it", 5), ("Build it", 20), ("Build it", 45), ("/review", 10), ("/review", 200), ("/compact", 0), ("/compact", 100)] as [(String, UInt64)] {
            async let went = ear.link.send(MakerMessage(words))
            try await Task.sleep(nanoseconds: 1_000_000 + wait * 1_000_000)
            await ear.link.interrupt()
            #expect(await went)
            #expect(try await ear.ended() == .interrupted, "\(words) after \(wait) ms")
        }
        // An old stop isn't for what comes later.
        await ear.link.interrupt()
        #expect(await ear.link.send(MakerMessage("Search the web")))
        #expect(try await ear.ended() == .done)
        await ear.link.close()
    }

    @Test func whatAStopCutsOffStays() async throws {
        let place = shop(), ear = open(place, ["DEMO_CODEX_PACE": "1"], mode: "edits")
        let id = try await ear.started()
        #expect(await ear.link.send(MakerMessage("Do it slowly")))
        try await ear.next("output") { if case .output = $0 { return true } else { return false } }
        #expect(await ear.link.send(MakerMessage("In blue")))
        await ear.link.interrupt()
        // The turn that's ending would lose this one: it waits for the end.
        async let next = ear.link.send(MakerMessage("What's here?"))
        #expect(try await ear.ended() == .interrupted)
        #expect(await next)
        try await ear.next("a reply") { if case .words(_, let text) = $0 { return text.contains("folder") } else { return false } }
        await ear.link.interrupt()
        #expect(try await ear.ended() == .interrupted)
        #expect(await ear.said.texts.last?.hasPrefix("I looked at the folder.") == true)
        await ear.link.close()
        // Codex never got to the second message, so it went with the third.
        let again = open(place, conversation: id)
        _ = try await again.started()
        #expect(await again.said.history.compactMap { if case .user(let text, _) = $0.body { return text } else { return nil } } == ["Do it slowly", "In blue\nWhat's here?"])
        await again.link.close()
    }

    /// A program of the test's own, to do what the stand-in doesn't.
    private func made(_ place: TempDir, _ code: String) throws -> MakerProgram {
        let file = place.write("made-codex", "#!/usr/bin/python3 -I\nimport json, os, sys, time\ndef out(m): print(json.dumps(m), flush=True)\n" + code)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        return MakerProgram(maker: .codex, path: file.path, environment: ["PLACE": place.url.path])
    }

    @Test func aTurnCanBeOverBeforeItsAnswered() async throws {
        let place = shop(), program = try made(place, """
        for line in sys.stdin:
            m = json.loads(line); i = m.get("id")
            if m.get("method") == "turn/start":
                out({"method": "turn/started", "params": {"threadId": "t", "turn": {"id": str(i)}}})
                out({"method": "turn/completed", "params": {"threadId": "t", "turn": {"id": str(i), "status": "completed"}}})
                out({"id": i, "result": {"turn": {"id": str(i)}}})
            elif i is not None: out({"id": i, "result": {"thread": {"id": "t"}}})
        """)
        let ear = CodexEar(CodexEngine().open(program, MakerStart(folder: place.path("shop").path)), in: place)
        _ = try await ear.started()
        for _ in 1...2 {
            #expect(await ear.link.send(MakerMessage("Hi")))
            #expect(try await ear.ended() == .done)
        }
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(await ear.said.heard.filter { $0 == .began }.count == 2)
        #expect(await ear.said.heard.last { $0 == .began || $0 == .ended(.done) } == .ended(.done))
        await ear.link.close()
    }

    /// In a new home, or after an update, the first Codex makes its database, and others that start meanwhile fail.
    @Test func theyStartOneAfterTheOther() async throws {
        let place = shop(), program = try made(place, """
        try: os.mkdir(os.environ["PLACE"] + "/busy")
        except FileExistsError: sys.exit("Error: failed to initialize sqlite state runtime")
        time.sleep(.1)
        for line in sys.stdin:
            m = json.loads(line)
            if m.get("method") == "initialize": os.rmdir(os.environ["PLACE"] + "/busy")
            if "id" in m: out({"id": m["id"], "result": {}})
        """)
        let problems = await withTaskGroup(of: String?.self) { group in
            for _ in 1...5 { group.addTask { await CodexEngine().check(program).problem } }
            return await group.reduce(into: []) { $0.append($1) }
        }
        #expect(problems == [nil, nil, nil, nil, nil])
    }

    /// A program that says why and ends at once: what it said is there.
    @Test func whatItSaidLastIsKnown() async throws {
        let place = shop(), program = try made(place, "sys.exit('noise\\n' * 200_000 + 'Error: no home')")
        for _ in 1...10 { #expect(await CodexEngine().check(program).problem == "Codex stopped (1): Error: no home") }
    }

    @Test func aConversationItNoLongerHasStartsAfresh() async throws {
        let ear = open(shop(), conversation: "gone")
        try await ear.next("why") { if case .notice(let words) = $0 { return words.contains("starts afresh") } else { return false } }
        #expect(try await ear.started() != "gone")
        await ear.link.close()
    }

    @Test func itAsksInWordsAndTakesPicksAndWords() async throws {
        let ear = open(shop())
        _ = try await ear.started()
        #expect(await ear.link.send(MakerMessage("Ask me first")))
        let question = try await ear.asked()
        #expect(question.kind == .choice && question.title == "Codex has 2 questions" && question.parts.map(\.id) == ["where", "many"] && question.parts[0].takesWords)
        await ear.link.answer(question.id, .parts(["where": ["At checkout"], "many": ["Only on Fridays"]]))
        #expect(try await ear.ended() == .done)
        #expect(await ear.said.texts.last == "Good. I'll go with: At checkout; Only on Fridays.")
        let record = await ear.said.calls.first { $0.kind == .question }
        #expect(record?.questions.map(\.answer) == ["At checkout", "Only on Fridays"] && record?.state == .done)
        await ear.link.close()
    }

    @Test func aPlanIsCarriedOutWhenThePersonSaysSo() async throws {
        let place = shop(), ear = open(place, mode: "plan")
        _ = try await ear.started()
        #expect(await ear.link.send(MakerMessage("Add discount codes")))
        #expect(try await ear.ended() == .done)
        #expect(await ear.said.calls.contains { $0.kind == .plan && $0.detail.hasPrefix("# Discount codes in the cart") })
        #expect(place.read("shop/src/discount.ts") == nil)
        let question = try await ear.asked()
        #expect(question.title == "Carry out this plan?" && question.parts[0].options.map(\.id) == ["edits", "ask", "no"])
        await ear.link.answer(question.id, .parts(["plan": ["edits"]]))
        try await ear.next("the mode") { if case .modes(_, let current) = $0 { return current == "edits" } else { return false } }
        try await ear.next("the words") { if case .item(let item) = $0 { return item.body == .user(text: "Carry out the plan.", images: []) } else { return false } }
        #expect(try await ear.ended() == .done)
        #expect(place.read("shop/src/discount.ts") != nil)
        await ear.link.close()
    }

    @Test func lookingOnlyNeitherChangesNorAsks() async throws {
        let place = shop(), before = place.read("shop/src/cart.ts"), ear = open(place, mode: "edits", onlyLooks: true)
        _ = try await ear.started()
        await ear.link.set(mode: "edits")
        #expect(await ear.link.send(MakerMessage("Edit the cart")))
        #expect(try await ear.ended() == .done)
        #expect(place.read("shop/src/cart.ts") == before && place.read("shop/src/discount.ts") == nil)
        #expect(await !ear.said.heard.contains { if case .asks = $0 { return true } else { return false } })
        #expect(await ear.said.heard.contains { if case .modes(let modes, "look") = $0 { return modes.map(\.kind) == [.never] } else { return false } })
        // Codex asks before a connection's tool that changes things, whatever it was told: the answer is no.
        #expect(await ear.link.send(MakerMessage("Refund the cent")))
        #expect(try await ear.ended() == .done)
        #expect(await ear.said.questions.isEmpty)
        #expect(await ear.said.calls.last?.state == .failed)
        await ear.link.close()
    }

    @Test func aLimitAndALostConnectionAreSaidPlainly() async throws {
        let ear = open(shop())
        _ = try await ear.started()
        #expect(await ear.link.send(MakerMessage("Reach the limit")))
        guard case .limit(let words, let resets) = try await ear.ended() else { Issue.record("not a limit"); return }
        #expect(words.hasPrefix("You've reached your Codex limit. It resets ") && resets! > Date())
        #expect(await ear.link.send(MakerMessage("Lose the connection")))
        try await ear.next("trying") { $0 == .doing("Reconnecting (2 of 5)") }
        #expect(try await ear.ended() == .failed("Codex couldn't reach OpenAI. Check the connection, then try again."))
        await ear.link.close()
    }

    @Test func itDiesInTheMiddle() async throws {
        let ear = open(shop())
        _ = try await ear.started()
        #expect(await ear.link.send(MakerMessage("Stop working")))
        #expect(try await ear.ended() == .failed("Codex stopped in the middle of its work."))
        guard case .closed(let problem) = try await ear.next("closed", where: { if case .closed = $0 { return true } else { return false } }) else { return }
        #expect(problem == "Codex stopped (101): thread 'main' panicked: the stand-in was told to stop")
        #expect(await ear.link.send(MakerMessage("Anyone?")) == false)
        // Nothing hangs on a program that's gone.
        await ear.link.interrupt()
        await ear.link.answer("x", .cancel)
        await ear.link.close()
    }

    @Test func signedOutItSaysSo() async throws {
        let ear = open(shop(), ["DEMO_CODEX_SIGNED_OUT": "1"])
        try await ear.next("sign in") { $0 == .signInNeeded }
        #expect(await ear.link.send(MakerMessage("Hi")) == false)
        #expect(await !ear.said.heard.contains { if case .started = $0 { return true } else { return false } })
        await ear.link.close()
    }

    @Test func itsAgentsAreHelpers() async throws {
        let ear = open(shop(), mode: "edits")
        _ = try await ear.started()
        #expect(await ear.link.send(MakerMessage("Use two agents")))
        #expect(try await ear.ended() == .done)
        let helpers = await ear.said.calls.filter { $0.kind == .helper }
        #expect(helpers.map(\.words) == ["read the cart code", "check how refunds round"] && helpers.allSatisfy { $0.state == .done && $0.spent?.steps == 1 })
        #expect(helpers[0].output == "The total is rounded once, at the end.")
        // What they say in their own conversations isn't said in this one.
        #expect(await ear.said.texts.count == 2)
        await ear.link.close()
    }

    @Test func commandsGoToTheRequestsBehindThem() async throws {
        let ear = open(shop(), mode: "edits")
        _ = try await ear.started()
        guard case .commands(let commands) = try await ear.next("commands", where: { if case .commands = $0 { return true } else { return false } }) else { return }
        #expect(commands.map(\.name) == ["/review", "/compact", "/stop", "/release-notes"])
        #expect(await ear.link.send(MakerMessage("/compact")))
        #expect(try await ear.ended() == .done)
        #expect(await ear.said.items.contains { $0.body == .note(.summarised) })
        #expect(await ear.link.send(MakerMessage("/review")))
        #expect(try await ear.ended() == .done)
        // The review's words come once, though Codex says them twice.
        #expect(await ear.said.texts.filter { $0.hasPrefix("The change holds up.") }.count == 1)
        #expect(await ear.link.send(MakerMessage("/stop")))
        #expect(try await ear.ended() == .done)
        await ear.link.close()
    }

    @Test func aModelIsChosenForWhatComesNext() async throws {
        let ear = open(shop())
        _ = try await ear.started()
        try await ear.next("models") { if case .models(let models, "gpt-demo-sol", "medium") = $0 { return models.count == 3 } else { return false } }
        await ear.link.set(model: "gpt-demo-luna", effort: nil)
        // The new model's own way of thinking, not the last one's.
        try await ear.next("the choice") { if case .models(_, "gpt-demo-luna", "low") = $0 { return true } else { return false } }
        await ear.link.close()
    }
}
