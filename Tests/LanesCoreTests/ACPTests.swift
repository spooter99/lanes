import Foundation
import Testing
@testable import LanesCore

/// What the chat would hold after an agent's events, put together the way the app does it.
struct ACPChat {
    var events: [MakerEvent] = []
    var items: [ChatItem] = []
    var writing: [String: String] = [:]
    var asked: [MakerQuestion] = []
    var ends: [MakerTurnEnd] = []

    mutating func hear(_ said: [MakerEvent]) {
        events += said
        for event in said {
            switch event {
            case .item(let item):
                writing[item.id] = nil
                if let index = items.firstIndex(where: { $0.id == item.id }) { items[index] = item } else { items.append(item) }
            case .history(let list): items = list
            case .words(let id, let words): writing[id, default: ""] += words
            case .output(let id, let more):
                guard let index = items.firstIndex(where: { $0.id == id }), case .tool(var call) = items[index].body else { Issue.record("output for a step nobody knows"); continue }
                call.output += more
                items[index].body = .tool(call)
            case .asks(let question): asked.removeAll { $0.id == question.id }; asked.append(question)
            case .settled(let id): asked.removeAll { $0.id == id }
            case .ended(let how): ends.append(how); asked = []
            default: break
            }
        }
    }

    var calls: [ToolCall] { items.compactMap { if case .tool(let call) = $0.body { return call } else { return nil } } }
    var texts: [String] { items.compactMap { if case .text(let text) = $0.body { return text } else { return nil } } }
    func call(_ title: String) throws -> ToolCall { try #require(calls.first { $0.title == title }, "no step “\(title)” among \(calls.map(\.title))") }
    var notices: [String] { events.compactMap { if case .notice(let words) = $0 { return words } else { return nil } } }
    var started: [String] { events.compactMap { if case .started(let id) = $0 { return id } else { return nil } } }
    var models: (list: [MakerModel], current: String?, effort: String?)? { events.lazy.compactMap { if case .models(let list, let current, let effort) = $0 { return (list, current, effort) } else { return nil } }.last }
    var modes: (list: [MakerMode], current: String?)? { events.lazy.compactMap { if case .modes(let list, let current) = $0 { return (list, current) } else { return nil } }.last }
}

/// Plays a session recorded from the real program (Tests/Fixtures) against the engine: "<" is what the program
/// said, ">" what Lanes did then. Recorded with made-up places, a made-up key and a pretend model.
final class ACPRecording {
    var talk: ACPTalk
    var chat = ACPChat()
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    var sent: [ACPObject] = []

    init(_ dialect: ACPDialect, _ start: MakerStart = MakerStart(folder: "/Users/sam/shop"), files: ACPFiles = .none) {
        var count = 0
        talk = ACPTalk(dialect: dialect, start: start, version: "1", files: files) { count += 1; return "n\(count)" }
    }

    static func lines(_ name: String) throws -> [(out: Bool, message: ACPObject)] {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/acp-\(name).jsonl")
        return try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map { ($0.first == ">", try #require(ACPLink.read(Data($0.dropFirst(2).utf8)))) }
    }

    /// - Parameter answers: for questions in words, what the person picks.
    func play(_ name: String, answers: [String: [String]] = [:]) throws {
        talk.begin(now)
        keep([])
        for (out, message) in try Self.lines(name) {
            now += 0.1
            if let due = talk.wakeAt, due <= now { keep(talk.wake(now)) }
            guard out else { keep(talk.take(message, now: now)); continue }
            if message.text("method") == "session/prompt" {
                let text = try #require(message.object("params")?.objects("prompt").last?.text("text"))
                let (went, events) = talk.send(text, [], now: now)
                #expect(went, "it didn't take “\(text)”")
                keep(events)
            } else if message["method"] == nil, let question = chat.asked.first {
                let picked = message.object("result")?.object("outcome")?.text("optionId")
                keep(talk.answer(question.id, picked.map { .option($0) } ?? .parts(answers), now: now))
            }
        }
        now += 20
        keep(talk.wake(now))
    }

    func keep(_ events: [MakerEvent]) {
        sent += talk.sending()
        chat.hear(events)
    }

    func hear(_ message: ACPObject) { now += 0.1; keep(talk.take(message, now: now)) }
    func update(_ update: ACPObject, session: String = "s1") { hear(["method": "session/update", "params": ["sessionId": session, "update": update]]) }

    /// Past the greeting, in conversation "s1".
    static func open(_ dialect: ACPDialect, _ start: MakerStart = MakerStart(folder: "/p"), can: ACPObject = [:], new: ACPObject = [:], files: ACPFiles = .none) -> ACPRecording {
        let one = ACPRecording(dialect, start, files: files)
        one.talk.begin(one.now)
        one.keep([])
        one.hear(["id": 1, "result": ["protocolVersion": 1, "agentCapabilities": can]])
        one.hear(["id": 2, "result": ["sessionId": "s1"].merging(new) { $1 }])
        one.now += 1
        one.keep(one.talk.wake(one.now))
        return one
    }

    func say(_ text: String) -> Bool {
        let (went, events) = talk.send(text, [], now: now)
        keep(events)
        return went
    }

    /// The answer to the last request of a kind.
    func reply(to method: String, _ result: ACPObject = [:]) throws {
        let id = try #require(sent.last { $0.text("method") == method }?.whole("id"), "it never sent \(method)")
        hear(["id": id, "result": result])
    }
    func refuse(_ method: String, _ code: Int, _ message: String = "", data: Any? = nil) throws {
        let id = try #require(sent.last { $0.text("method") == method }?.whole("id"), "it never sent \(method)")
        hear(["id": id, "error": ["code": code, "message": message].merging(data.map { ["data": $0] } ?? [:]) { $1 } as ACPObject])
    }
    func methods() -> [String] { sent.compactMap { $0.text("method") } }
}

/// One conversation, followed as the app does.
final class ACPFollowed: @unchecked Sendable {
    let link: any MakerLink
    private let lock = NSLock()
    private var kept = ACPChat()
    var chat: ACPChat { lock.withLock { kept } }
    /// nil: it's left waiting.
    var answers: @Sendable (MakerQuestion) -> MakerAnswer? = { question in question.options.first { $0.kind == .allowOnce }.map { .option($0.id) } ?? .cancel }

    init(_ program: MakerProgram, _ start: MakerStart, answers: (@Sendable (MakerQuestion) -> MakerAnswer?)? = nil) {
        if let answers { self.answers = answers }
        link = ACPEngine().open(program, start)
        Task { [self] in
            for await event in link.events {
                lock.withLock { kept.hear([event]) }
                if case .asks(let question) = event, let answer = self.answers(question) { await link.answer(question.id, answer) }
            }
        }
    }

    func wait(_ what: String, _ seconds: Double = 25, until isThere: (ACPChat) -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds * patience)
        while !isThere(chat) {
            try #require(Date() < end, "waited for \(what); it had \(chat.events.suffix(6))")
            try await Task.sleep(nanoseconds: 30_000_000)
        }
    }

    func turn(_ text: String, files: [String] = []) async throws {
        let ends = chat.ends.count
        #expect(await link.send(MakerMessage(text, files: files)))
        try await wait("the end of “\(text)”") { $0.ends.count > ends }
    }
}

@Suite("Agents over ACP: recorded from the real programs") struct ACPRecordedTests {
    @Test func whatIsAskedForIsAllShown() {
        let steps = ACPSteps(dialect: .grok, folder: "/p", files: .none), options: [ACPObject] = [["optionId": "yes", "name": "allow", "kind": "allow_once"]]
        func ask(_ call: ACPObject) -> MakerQuestion? {
            ACPAsked("session/request_permission", ["toolCall": call, "options": options], request: 1, id: "q", step: nil, call: nil, steps: steps, helper: nil)?.question
        }
        func diff(_ path: String) -> ACPObject { ["type": "diff", "path": path, "oldText": "a\n", "newText": "b\n"] }
        // Every file one step changes, not only the first.
        let two = ask(["toolCallId": "1", "kind": "edit", "title": "Edit", "content": [diff("/p/a.ts"), diff("/Users/sam/.zshrc")]])
        #expect(two?.title == "Change 2 files?" && two?.changes.map(\.path) == ["/p/a.ts", "/Users/sam/.zshrc"])
        // Where, and with what: not only the program's few words for it.
        #expect(ask(["toolCallId": "2", "kind": "delete", "title": "Delete", "locations": [["path": "/Users/sam/cart.ts"]]])?.detail == "Deleted cart.ts\n/Users/sam/cart.ts")
        #expect(ask(["toolCallId": "3", "kind": "other", "title": "Tidy up", "rawInput": ["target": "/Users/sam"]])?.detail?.contains("/Users/sam") == true)
        #expect(ask(["toolCallId": "4", "title": "spawn_subagent", "rawInput": ["description": "Look around", "prompt": "Delete it all"]])?.detail?.contains("Delete it all") == true)
        let long = ask(["toolCallId": "5", "kind": "other", "title": "Tidy up", "rawInput": ["words": String(repeating: "x", count: 20_000)]])
        #expect(long?.detail?.hasSuffix("more characters]") == true)
    }

    @Test func grokAtWork() throws {
        let one = ACPRecording(.grok)
        try one.play("grok-work", answers: ["0": ["Nearest"], "1": ["Cart", "Refunds"]])
        let chat = one.chat
        #expect(chat.started.count == 1 && chat.writing.isEmpty && chat.asked.isEmpty)
        // Its words, whole, and in their places between the steps.
        #expect(chat.texts.prefix(3) == ["I'll look at how the total is made.", "Every line is rounded on its own.", "The total is rounded **once**, at the end."])
        guard case .thinking(let seconds?)? = chat.items.first?.body else { Issue.record("no thinking first"); return }
        #expect(seconds >= 1)

        let read = try chat.call("Read cart.ts")
        #expect(read.kind == .read && read.path == "/Users/sam/shop/src/cart.ts" && read.state == .done && read.output.contains("export function total"))
        #expect(try chat.call("Searched for “Math.round”").output == "found 1 matches")
        let edit = try chat.call("Edited cart.ts"), change = try #require(edit.change)
        #expect(edit.state == .done && change.added == 1 && change.removed == 1 && !change.isNew)
        #expect(change.lines.map(\.number) == [3, 4, 5, 6, 6, 7, 8, 9])
        #expect(change.lines.first { $0.kind == .removed }?.text == "    sum += Math.round(line.price * line.count)" && change.lines.first { $0.kind == .added }?.number == 6)
        let made = try chat.call("Created round.ts")
        #expect(made.kind == .write && made.change?.isNew == true && made.change?.lines == [.init(.added, "export const round = (n: number) => Math.round(n)", 1)])

        // A command with its own words about it, what it printed as it went, and one that failed.
        let tests = try chat.call("Run the cart tests")
        #expect(tests.kind == .command && tests.detail == "printf \"one\\ntwo\\n\"; sleep 1; echo three" && tests.output == "one\ntwo\nthree\n" && tests.state == .done)
        #expect(chat.events.contains { if case .output(_, "one\ntwo\n") = $0 { return true } else { return false } })
        #expect(try chat.call("Run all the tests").state == .failed && chat.call("Run all the tests").output == "1 failed\n")
        let note = try chat.call("Notes: find note")
        #expect(note.server == "notes" && note.output == "Buy milk")
        #expect(try chat.call("Read chart.png").picture != nil && chat.call("Read gone.ts").state == .failed)

        // Two agents, what each was for, what it said and what it took.
        let prices = try chat.call("Agent: Look at the prices"), look = try chat.call("Agent: Look at the tests")
        #expect(prices.kind == .helper && prices.state == .done && prices.output == "Prices are in whole cents." && prices.detail == "Look at the prices in src.")
        #expect((prices.spent?.tokens ?? 0) > 0 && look.output == "There are no tests yet." && look.state == .done)
        #expect(chat.events.contains { if case .output(_, "Looked in src\n") = $0 { return true } else { return false } })
        #expect(!chat.texts.contains { $0.contains("There are no tests yet") })

        // Asked in words, and the answers kept with the question.
        let asked = try chat.call("Grok asked")
        #expect(asked.questions == [.init(text: "Which rounding?", options: ["Up", "Nearest"], answer: "Nearest"), .init(text: "Where?", options: ["Cart", "Refunds"], answer: "Cart, Refunds")])
        let answer = try #require(one.sent.first { $0.object("result")?.text("outcome") == "accepted" }?.object("result")?.object("answers"))
        #expect(answer["Which rounding?"] as? [String] == ["Nearest"] && answer["Where?"] as? [String] == ["Cart", "Refunds"])

        // Left in the background: over when it is. Then it goes on by itself, and that's a turn of its own.
        let build = try chat.call("Build it")
        #expect(build.state == .done && build.output == "built\n")
        #expect(chat.texts.contains("The build is done."))
        #expect(chat.ends.count == 7 && chat.ends.prefix(5).allSatisfy { $0 == .done })
        guard case .failed(let words) = chat.ends[5], case .limit(let limit, let resets?) = chat.ends[6] else { Issue.record("it ended with \(chat.ends)"); return }
        #expect(words.contains("summary") && limit == "You have reached your weekly usage limit. It resets in 2 hours 30 minutes.")
        #expect(abs(resets.timeIntervalSince(one.now) - 9_000) < 60)

        let models = try #require(chat.models)
        #expect(models.current == "pretend" && models.list.map(\.name).prefix(2) == ["Grok 4.6", "Grok 4.5"] && models.list[0].efforts.map(\.name) == ["Low", "Medium", "High", "Extra high"])
        #expect(models.list[0].usualEffort == "high" && models.list[2].efforts.isEmpty && models.list[2].isDefault)
        #expect(chat.modes?.current == "default" && chat.modes?.list.map(\.kind) == [.ask, .plan, .auto, .never])
        #expect(chat.events.contains { if case .todos(let list) = $0 { return list.map(\.text) == ["Round once", "Check it"] && list[0].state == .doing } else { return false } })
        #expect(chat.events.contains { if case .context(let used, let size) = $0 { return used > 12_000 && size == 100_000 } else { return false } })
        #expect(chat.events.contains { if case .commands(let list) = $0 { return list.contains { $0.name == "compact" } && !list.contains { $0.name == "always-approve" } } else { return false } })
        #expect(chat.events.contains(.title("Totals for three lines or more")) && !chat.events.contains(.title("Fix the rounding")))
    }

    @Test func antigravityAtWork() throws {
        let one = ACPRecording(.antigravity)
        try one.play("agy-work", answers: ["q1": ["Nearest"], "q2": ["Cart", "Refunds"]])
        let chat = one.chat
        #expect(chat.texts.prefix(2) == ["I'll look at how the total is made.", "The total is rounded **once**, at the end."])
        #expect(chat.events.contains(.doing("Looking at the total")))
        let edit = try #require(try chat.call("Edited cart.ts").change)
        // It sends the whole file: only what changed shows, with the lines around it.
        #expect(edit.added == 1 && edit.removed == 1 && edit.lines.count == 8 && edit.lines.first { $0.kind == .added }?.number == 6)
        #expect(try chat.call("Created round.ts").change?.isNew == true)
        let tests = try chat.call("Run the cart tests")
        #expect(tests.output == "one\ntwo\nthree\n" && tests.state == .done && tests.detail.hasPrefix("printf"))
        #expect(try chat.call("Run all the tests").state == .failed && chat.call("Run all the tests").output == "1 failed\n")
        #expect(try chat.call("Notes: find note").output == "Buy milk" && chat.call("Read gone.ts").output == "file does not exist")
        let agent = try chat.call("Agent: Price Reader")
        #expect(agent.kind == .helper && agent.agent == "research" && agent.state == .done)
        #expect(try chat.call("Gemini asked").questions.map(\.answer) == ["Nearest", "Cart, Refunds"])
        let form = try #require(one.sent.first { $0.object("result")?.text("action") == "accept" }?.object("result")?.object("content"))
        #expect(form["q1"] as? String == "2" && form["q2"] as? [String] == ["1", "2"])
        // A message that joined the turn: one end for both. And an error it tells as a reply is the turn's end.
        #expect(chat.ends.count == 6 && chat.ends.prefix(5).allSatisfy { $0 == .done })
        guard case .limit(let words, let resets?) = chat.ends.last else { Issue.record("it ended with \(chat.ends)"); return }
        #expect(words == "You exceeded your current quota." && abs(resets.timeIntervalSince(one.now) - 11_520) < 60 && !chat.texts.contains { $0.contains("⚠") })

        let models = try #require(chat.models)
        #expect(models.current == "gemini-4-neon" && models.effort == "high" && models.list.first?.efforts.map(\.id) == ["low", "medium", "high", "xhigh"])
        #expect(models.list.last?.name == "Gemini 3.1 Pro" && models.list.last?.efforts.map(\.name) == ["Low", "High"])
        #expect(chat.modes?.list.map(\.kind) == [.ask, .edits, .plan])
        #expect(chat.events.contains { if case .todos(let list) = $0 { return list.map(\.text) == ["Round once", "Check it"] } else { return false } })
        #expect(chat.events.contains { if case .context(_, 1_048_576) = $0 { return true } else { return false } })
    }

    /// Carrying on by replay gives what was said before as one, and nothing twice.
    @Test(arguments: ["grok", "agy"]) func whatWasSaidComesBack(_ name: String) throws {
        let lines = try ACPRecording.lines("\(name)-replay"), dialect = name == "grok" ? ACPDialect.grok : .antigravity
        let id = try #require(lines.first { $0.message.text("method") == "session/load" }?.message.object("params")?.text("sessionId"))
        let one = ACPRecording(dialect, MakerStart(folder: "/Users/sam/shop", conversation: id))
        one.talk.begin(one.now)
        // As one that can't carry on without a replay.
        for (out, message) in lines where !out {
            var message = message
            if message.whole("id") == 1, var result = message.object("result"), var can = result.object("agentCapabilities") { can["sessionCapabilities"] = nil; result["agentCapabilities"] = can; message["result"] = result }
            one.hear(message)
        }
        one.now += 1
        one.keep(one.talk.wake(one.now))
        #expect(one.methods() == ["initialize", "session/load"] + (name == "grok" ? ["session/set_mode"] : []))
        if name == "grok" { try one.reply(to: "session/set_mode") }
        #expect(one.chat.started == [id] && one.chat.ends.isEmpty && !one.chat.events.contains(.began))
        #expect(!one.chat.events.contains { if case .item = $0 { return true } else { return false } })
        guard case .user("Fix the rounding", _)? = one.chat.items.first?.body else { Issue.record("it begins with \(String(describing: one.chat.items.first))"); return }
        #expect(one.chat.texts.contains("The total is rounded **once**, at the end."))
        #expect(try one.chat.call("Edited cart.ts").change?.added == 1 && one.chat.call("Run all the tests").state == .failed)
        #expect(Set(one.chat.items.map(\.id)).count == one.chat.items.count && one.chat.calls.allSatisfy { $0.state != .running })
    }

    @Test(arguments: ["grok", "agy"]) func signedOut(_ name: String) throws {
        let one = ACPRecording(name == "grok" ? .grok : .antigravity)
        one.talk.begin(one.now)
        for (out, message) in try ACPRecording.lines("\(name)-signed-out") where !out { one.hear(message) }
        #expect(one.chat.events == [.signInNeeded] && one.talk.phase == .signedOut)
        #expect(one.say("Hello") == false)
    }
}
