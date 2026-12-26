import Foundation
import Testing
@testable import LanesCore

@Suite("Codex: what it says, in Lanes' words") struct CodexTests {
    /// Plays a recording to the translator. `answers`: what the person says to each question, in turn.
    private func play(_ recording: String, answers: [MakerAnswer] = [], into talk: inout CodexTranslator) -> (said: Said, replies: [[String: Any]]) {
        var events: [MakerEvent] = [], replies: [[String: Any]] = [], left = answers[...]
        for line in recording.split(separator: "\n") {
            let message = CodexJSON(line: Data(line.utf8))!, params = message.object("params") ?? CodexJSON([:])
            guard let method = message.text("method") else {
                let answer = message.object("result")!
                events += talk.opened(answer)
                let before = talk.history(answer.object("thread")!.list("turns"))
                if !before.isEmpty { events.append(.history(before)) }
                continue
            }
            guard let request = message.fields["id"] else { events += talk.heard(method, params); continue }
            let asked = talk.asked(method, request: request, params) ?? []
            events += asked
            guard case .asks(let question)? = asked.first, let answer = left.popFirst() else { continue }
            let (reply, after) = talk.answer(question.id, answer)
            if let reply { replies.append(reply.result) }
            events += after
        }
        return (Said(heard: events), replies)
    }

    private func play(_ recording: String, _ answers: MakerAnswer...) -> (said: Said, replies: [[String: Any]]) {
        var talk = CodexTranslator(folder: "/project")
        return play(recording, answers: answers, into: &talk)
    }

    private func same(_ a: Any?, _ b: [String: Any]) -> Bool { (a as? [String: Any]).map { NSDictionary(dictionary: $0).isEqual(to: b) } ?? false }

    @Test func workShowsAsItGoes() {
        let (said, _) = play(CodexRecordings.work)
        #expect(said.heard.first == .started(conversation: "id-1") && said.heard[1] == .began)
        let doing = said.heard.compactMap { if case .doing(let what) = $0 { return what ?? "-" } else { return nil } }
        #expect(doing == ["Thinking", "Looking around", "-"])
        #expect(said.items.map(\.id) == ["id-2/reas_1_1", "id-2/exec-id-4", "id-2/exec-id-5", "id-2/exec-id-6", "id-2/mess_4_1"] && said.items.allSatisfy { $0.maker == .codex })
        #expect(said.items[0].body == .thinking(seconds: 1))
        #expect(said.calls.map(\.kind) == [.read, .search, .command] && said.calls[0].path == "/project/notes.txt" && said.calls[1].chip == "total")
        // The last command failed after the turn was over: its end still counts.
        #expect(said.calls[2].state == .failed && said.calls[2].output == "more\nExit code 3" && said.calls[2].chip == "sh -c 'echo some; sleep 1; echo more; exit 3'")
        #expect(said.heard.contains(.output(id: "id-2/exec-id-6", "more\n")) && said.heard.contains(.words(id: "id-2/mess_4_1", "**all** ")))
        #expect(said.texts == ["That's **all** there is."])
        // The same figures after every step are said once.
        #expect(said.heard.filter { $0 == .context(used: 9120, size: 353_400) }.count == 1)
        let limits = said.heard.compactMap { if case .limits(let limits) = $0 { return limits } else { return nil } }
        #expect(limits.count == 1 && limits[0].map(\.name) == ["Last 5 hours", "This week"] && limits[0].map(\.usedPercent) == [41, 12] && limits[0][0].resetsAt == Date(timeIntervalSince1970: 1_798_233_306))
        #expect(said.heard.filter { $0 == .ended(.done) }.count == 1)
    }

    @Test func fileChangesAreRealDiffs() {
        let (said, replies) = play(CodexRecordings.edit, .option("acceptForSession"))
        #expect(said.todos == [[TodoItem(id: "1", text: "Change the cart", state: .doing), TodoItem(id: "2", text: "Run the tests")]])
        let question = said.questions[0]
        #expect(question.kind == .change && question.title == "Change 4 files?" && question.changes.map(\.path) == ["/project/docs/notes.txt", "/project/old.txt", "/project/src/cart.ts", "/project/src/new.ts"])
        #expect(same(replies.first, ["decision": "acceptForSession"]) && said.heard.contains(.settled(question: question.id)))
        #expect(said.calls.map(\.title) == ["Moved notes.txt", "Deleted old.txt", "Edited cart.ts", "Created new.ts"] && said.calls.allSatisfy { $0.state == .done })
        #expect(said.calls.map(\.verb) == ["Move", "Delete", "Edit", "Write"] && said.calls[0].words == "from notes.txt" && said.calls[3].kind == .write)
        #expect(Set(said.items.map(\.id)).count == 5)
        let changes = said.calls.compactMap(\.change)
        #expect(changes[0].lines == [.init(.removed, "one", 1), .init(.added, "uno", 1), .init(.same, "two", 2)])
        #expect(changes[1].lines == [.init(.removed, "gone soon", 1)])
        #expect(changes[2].added == 2 && changes[2].removed == 1 && changes[2].lines.first == .init(.same, "export function total(lines) {", 3) && changes[2].lines.last == .init(.same, "}", 6))
        #expect(changes[3].isNew && changes[3].lines == [.init(.added, "export const a = 1", 1), .init(.added, "export const b = 2", 2)])
    }

    @Test func aCommandThatWantsMoreIsAskedAbout() {
        let (said, replies) = play(CodexRecordings.asks, .option("decline"))
        let question = said.questions[0]
        #expect(question.kind == .command && question.title == "Run this command?" && question.detail == "touch ../outside.txt && echo made" && question.reason == "May I make a file outside the project?" && question.folder == "/project")
        // Codex names only the "no" that stops it; the plain one works as well.
        #expect(question.options.map(\.kind) == [.allowOnce, .allowAlways, .rejectOnce, .other] && question.options[1].name == "Always allow “touch ../outside.txt”")
        #expect(same(replies.first, ["decision": "decline"]))
        #expect(said.calls[0].state == .failed && said.calls[0].output == "It wasn't allowed to run.")
        let (_, always) = play(CodexRecordings.asks, .option("acceptAlways"))
        #expect(same(always.first, ["decision": ["acceptWithExecpolicyAmendment": ["execpolicy_amendment": ["touch", "../outside.txt"]]]]))
        // Dismissed, or an answer that was never there: no.
        #expect(same(play(CodexRecordings.asks, .cancel).replies.first, ["decision": "decline"]) && same(play(CodexRecordings.asks, .option("whatever")).replies.first, ["decision": "decline"]))
    }

    @Test func questionsAndPlans() {
        let (said, replies) = play(CodexRecordings.plan, .parts(["colour": ["Blue", "but a dark one"]]))
        let question = said.questions[0]
        #expect(question.title == "Codex has a question" && question.parts == [.init(id: "colour", title: "Colour", text: "Which colour?", options: [.init(id: "Red (Recommended)", name: "Red (Recommended)", what: "Warm", kind: .other), .init(id: "Blue", name: "Blue", what: "Cool", kind: .other)], takesWords: true)])
        #expect(same(replies.first, ["answers": ["colour": ["answers": ["Blue", "user_note: but a dark one"]]]]))
        let record = said.calls.first { $0.kind == .question }
        #expect(record?.questions == [.init(text: "Which colour?", options: ["Red (Recommended)", "Blue"], answer: "Blue, but a dark one")])
        let plan = said.calls.first { $0.kind == .plan }
        #expect(plan?.detail == "# Fix the total\n\n1. Round once\n2. Add a test" && plan?.state == .done && said.texts.last == "I looked around.")
        #expect(said.heard.contains(.doing("Writing a plan")))
    }

    @Test func agentsAreHelpersAndKeepTheirTalkToThemselves() {
        let (said, _) = play(CodexRecordings.agents)
        #expect(said.calls.map(\.kind) == [.helper, .helper] && said.calls.map(\.title) == ["Agent: read cart", "Agent: check refunds"])
        #expect(said.calls.allSatisfy { $0.state == .done && $0.output == "Each line is rounded once." && $0.spent?.steps == 1 && $0.spent!.seconds! >= 1 })
        #expect(said.texts == ["Both agree."] && said.heard.filter { $0 == .began }.count == 1 && said.heard.filter { $0 == .ended(.done) }.count == 1)
        #expect(said.heard.contains(.doing("Waiting for its agents")))

        let (older, _) = play(CodexRecordings.olderAgents)
        #expect(older.calls.map(\.kind) == [.helper] && older.calls[0].detail == "helper one: hello, read the cart code" && older.calls[0].output == "Hello there. **Ready** when you are." && older.calls[0].state == .done)
        #expect(older.texts.count == 1)
    }

    @Test func troubleInPlainWords() {
        let (said, _) = play(CodexRecordings.trouble), ends = said.heard.compactMap { if case .ended(let how) = $0 { return how } else { return nil } }
        guard ends.count == 3, case .limit(let words, let resets) = ends[0] else { Issue.record("\(ends)"); return }
        #expect(words.hasPrefix("You've reached your Codex limit.") && !words.contains("chatgpt.com") && resets == Date(timeIntervalSince1970: 1_798_231_723))
        #expect(ends[1] == .failed("Something in the request is not right"))
        #expect(ends[2] == .failed("The sign-in wasn't accepted: Incorrect API key provided") && said.heard.contains(.doing("Reconnecting (3 of 5)")))
    }

    @Test func connectionsAskInTheirOwnWays() {
        let (said, replies) = play(CodexRecordings.connections, .option("always"), .option("accept"), .parts(["amount": ["2,5"], "notify": ["false"]]), .option("accept"), .option("accept"), .option("session"))
        #expect(said.questions.map(\.title) == ["Use “refund” from shop?", "Use “form” from shop?", "shop has a question", "Use “page” from shop?", "shop asks you to open a page", "Give Codex more access?"])
        #expect(same(replies[0], ["action": "accept", "content": [String: Any](), "_meta": ["persist": "always"]]))
        #expect(same(replies[2], ["action": "accept", "content": ["amount": 2.5, "notify": false], "_meta": NSNull()]))
        #expect(said.questions[2].parts.map(\.id) == ["amount", "notify", "why"] && said.questions[2].parts[1].text == "You can leave this empty." && said.questions[2].parts[2].options.map(\.id) == ["late", "broken"])
        #expect(same(replies[4], ["action": "accept", "content": NSNull(), "_meta": NSNull()]) && said.questions[4].detail == "https://shop.example.com/sign-in")
        #expect(replies[5]["scope"] as? String == "session" && same(replies[5]["permissions"], ["network": ["enabled": true], "fileSystem": ["read": NSNull(), "write": ["/private/tmp/elsewhere"], "entries": [["path": ["type": "path", "path": "/private/tmp/elsewhere"], "access": "write"]]]]))
        #expect(said.calls.filter { $0.server != nil }.allSatisfy { $0.server == "shop" && $0.title.hasPrefix("Shop: ") })
    }

    @Test func whatWasSaidBeforeComesBack() {
        let (said, _) = play(CodexRecordings.room)
        let history = said.history
        #expect(history.first?.body == .user(text: "Look around", images: []) && history.first?.maker == nil && history.first?.date != nil)
        #expect(history.contains { $0.body == .text("That's **all** there is.") } && Set(history.map(\.id)).count == history.count)
        #expect(said.items.contains { $0.body == .note(.summarised) })
        // A review says its words twice.
        #expect(said.texts.count == 1)
    }

    @Test func theWebAndPictures() {
        let (said, _) = play(CodexRecordings.looks)
        #expect(said.calls.map(\.title) == ["Searched the web for “swift 6.4 release notes”", "Read swift.org", "Read swift.org", "Looked at chart.png"])
        #expect(said.calls[0].detail == "swift 6.4 release notes\nswift concurrency changes" && said.calls[2].words == "for “6.4”" && said.calls[3].path == "/project/chart.png")
        let dot = "iVBORw0KGgoAAAANSUhEUgAAAAgAAAAICAIAAABLbSncAAAAEUlEQVR4nGM4EWWDFTEMLQkAU8ZXgRefrSAAAAAASUVORK5CYII="
        let made = CodexSteps.items(CodexJSON(["type": "imageGeneration", "id": "x", "status": "completed", "revisedPrompt": "A tidy chart", "result": dot]), id: "x", date: nil, folder: "/")
        guard case .tool(let call)? = made.first?.body else { Issue.record("nothing"); return }
        #expect(call.title == "Made a picture" && call.picture != nil && call.detail == "A tidy chart")
    }

    // MARK: Odd things

    private func opened() -> CodexTranslator {
        var talk = CodexTranslator(folder: "/p")
        _ = talk.opened(CodexJSON(["thread": ["id": "t"]]))
        _ = talk.began(turn: "1", answered: true)
        return talk
    }

    private func started(_ item: [String: Any]) -> CodexJSON { CodexJSON(["threadId": "t", "turnId": "1", "item": item]) }

    @Test func whatItDoesNotKnowIsLeftAlone() {
        var talk = opened()
        #expect(talk.heard("something/new", CodexJSON(["threadId": "t"])).isEmpty && talk.heard("item/started", CodexJSON(["threadId": "t"])).isEmpty)
        #expect(talk.heard("item/completed", started(["type": "somethingNew", "id": "n"])).allSatisfy { $0 == .doing(nil) })
        #expect(talk.heard("item/commandExecution/outputDelta", CodexJSON(["itemId": "nobody", "delta": "x"])).isEmpty)
        #expect(talk.asked("item/tool/call", request: 4, CodexJSON([:])) == nil && talk.asked("attestation/generate", request: 5, CodexJSON([:])) == nil)
        #expect(talk.answer("nobody", .cancel).reply == nil)
    }

    @Test func aCommandThatPrintsWithoutEndStaysSmall() {
        var talk = opened(), told = 0, items = 0
        _ = talk.heard("item/started", started(["type": "commandExecution", "id": "c", "command": "yes", "status": "inProgress"]))
        let piece = String(repeating: "all work and no play\n", count: 400)
        for _ in 0..<6_000 {
            for event in talk.heard("item/commandExecution/outputDelta", CodexJSON(["threadId": "t", "turnId": "1", "itemId": "c", "delta": piece])) {
                switch event {
                case .output(_, let text): told += text.utf8.count
                case .item(let item): if case .tool(let call) = item.body { told += call.output.utf8.count; items += 1 }
                default: break
                }
            }
        }
        // 50 MB of it: the start, and now and then the latest.
        #expect(told < 6_000_000 && items > 100 && items < 250)
        let end = talk.heard("turn/completed", CodexJSON(["threadId": "t", "turn": ["id": "1", "status": "interrupted"]]))
        guard case .item(let last)? = end.first, case .tool(let call) = last.body else { Issue.record("\(end)"); return }
        #expect(call.state == .failed && call.output.count < 30_000 && call.output.contains("characters left out"))
        #expect(end.last == .ended(.interrupted))
    }

    @Test func aProgramThatEndsLeavesNothingOpen() {
        var talk = opened()
        _ = talk.heard("item/started", started(["type": "commandExecution", "id": "c", "command": "sleep 9", "status": "inProgress"]))
        _ = talk.heard("item/completed", started(["type": "subAgentActivity", "id": "h", "kind": "started", "agentThreadId": "t2", "agentPath": "/root/look_here"]))
        let asked = talk.asked("item/commandExecution/requestApproval", request: 7, CodexJSON(["threadId": "t", "turnId": "1", "itemId": "c", "command": "sleep 9"]))
        guard case .asks(let question)? = asked?.first else { Issue.record("no question"); return }
        // An older version doesn't say what can be answered.
        #expect(question.options.map(\.id) == ["accept", "acceptForSession", "decline", "cancel"])
        let end = Said(heard: talk.gone(.failed("Gone.")))
        #expect(end.heard.first == .settled(question: question.id) && end.heard.last == .ended(.failed("Gone.")) && end.calls.map(\.state) == [.failed, .failed])
        #expect(!talk.isWorking && talk.waiting.isEmpty && talk.gone(.failed("Gone.")).isEmpty)
    }

    /// Codex says no more about a reply that's cut off: what the person read of it stays.
    @Test func aReplyThatsCutOffKeepsItsWords() {
        func talking() -> CodexTranslator {
            var talk = opened()
            _ = talk.heard("item/started", started(["type": "agentMessage", "id": "m", "text": ""]))
            for words in ["Half ", "of it"] { _ = talk.heard("item/agentMessage/delta", CodexJSON(["threadId": "t", "turnId": "1", "itemId": "m", "delta": words])) }
            return talk
        }
        func end(_ status: String) -> CodexJSON { CodexJSON(["threadId": "t", "turn": ["id": "1", "status": status]]) }
        for status in ["interrupted", "failed"] {
            var talk = talking()
            let said = Said(heard: talk.heard("turn/completed", end(status)))
            #expect(said.items.map(\.id) == ["1/m"] && said.texts == ["Half of it"])
            guard case .ended = said.heard.last else { Issue.record("no end"); return }
        }
        var talk = talking()
        #expect(Said(heard: talk.gone(.failed("Gone."))).texts == ["Half of it"])
        // It lost the connection and began again: the reply that came whole is the only one.
        talk = talking()
        _ = talk.heard("item/agentMessage/delta", CodexJSON(["threadId": "t", "turnId": "1", "itemId": "n", "delta": "All"]))
        #expect(Said(heard: talk.heard("item/completed", started(["type": "agentMessage", "id": "n", "text": "All of it"]))).texts == ["All of it"])
        #expect(Said(heard: talk.heard("turn/completed", end("interrupted"))).texts.isEmpty)
        // Or it went on with something else.
        talk = talking()
        _ = talk.heard("item/started", started(["type": "commandExecution", "id": "c", "command": "ls", "status": "inProgress"]))
        #expect(Said(heard: talk.heard("turn/completed", end("interrupted"))).texts.isEmpty)
    }

    /// A file change can be told while it's written, and its files come one by one.
    @Test func aChangeThatGrowsLeavesNoStepBehind() {
        var talk = opened(), heard: [MakerEvent] = []
        func files(_ names: [String]) -> [[String: Any]] { names.map { ["path": "/p/" + $0, "kind": ["type": "add"], "diff": "x\n"] } }
        heard += talk.heard("item/started", started(["type": "fileChange", "id": "f", "status": "inProgress", "changes": files(["b"])]))
        heard += talk.heard("item/fileChange/patchUpdated", CodexJSON(["threadId": "t", "turnId": "1", "itemId": "f", "changes": files(["a", "b"])]))
        heard += talk.heard("item/completed", started(["type": "fileChange", "id": "f", "status": "completed", "changes": files(["a", "b"])]))
        let calls = Said(heard: heard).calls
        #expect(calls.map(\.title) == ["Created a", "Created b"] && calls.allSatisfy { $0.state == .done })
    }

    /// The words come from the real one. The person stopped it, so nothing failed.
    @Test func aStoppedReviewSaysNoMore() {
        var talk = opened(), heard: [MakerEvent] = []
        heard += talk.heard("item/completed", started(["type": "exitedReviewMode", "id": "x", "review": "Reviewer failed to output a response."]))
        heard += talk.heard("item/completed", started(["type": "agentMessage", "id": "review_rollout_assistant", "text": "Review was interrupted. Please re-run /review and wait for it to complete."]))
        #expect(Said(heard: heard).texts.isEmpty)
        // One that found nothing to say by itself does say so.
        heard = talk.heard("item/completed", started(["type": "agentMessage", "id": "review_rollout_assistant", "text": "Reviewer failed to output a response."]))
        #expect(Said(heard: heard).texts == ["Reviewer failed to output a response."])
    }

    /// Codex can finish while an agent of its own still waits for a yes.
    @Test func anAgentsQuestionOutlivesTheTurn() {
        var talk = opened()
        _ = talk.asked("item/commandExecution/requestApproval", request: 1, CodexJSON(["threadId": "t", "turnId": "1", "itemId": "c", "command": "ls"]))
        guard case .asks(let question)? = talk.asked("item/commandExecution/requestApproval", request: 2, CodexJSON(["threadId": "helper", "command": "npm test"]))?.first else { Issue.record("no question"); return }
        #expect(talk.heard("turn/completed", CodexJSON(["threadId": "t", "turn": ["id": "1", "status": "completed"]])) == [.settled(question: "codex-1"), .ended(.done), .asks(question)])
        #expect(talk.answer(question.id, .option("accept")).reply != nil)
    }

    /// Codex leaves the commands of a stopped turn running, and starts one that was about to run all the same (both
    /// seen with the real one). What an earlier message left running, like a server, isn't this one's.
    @Test func aStoppedTurnsCommandsAreToEnd() {
        func start(_ thread: String, _ turn: String, _ id: String) -> CodexJSON { CodexJSON(["threadId": thread, "turnId": turn, "item": ["type": "commandExecution", "id": id, "command": "npm start", "processId": NSNull(), "status": "inProgress"]]) }
        func end(_ thread: String, _ turn: String, _ status: String) -> CodexJSON { CodexJSON(["threadId": thread, "turn": ["id": turn, "status": status]]) }
        var talk = opened()
        _ = talk.heard("item/started", start("t", "1", "server"))
        _ = talk.heard("turn/completed", end("t", "1", "completed"))
        #expect(talk.takeStrays().isEmpty)
        _ = talk.began(turn: "2", answered: true)
        _ = talk.heard("item/started", start("t", "2", "tests"))
        _ = talk.heard("item/started", start("t", "2", "over"))
        _ = talk.heard("item/completed", start("t", "2", "over"))
        _ = talk.heard("item/started", start("helper", "8", "its own"))
        _ = talk.heard("turn/completed", end("t", "2", "interrupted"))
        #expect(talk.takeStrays() == ["t": ["tests"]] && talk.takeStrays().isEmpty)
        _ = talk.heard("turn/completed", end("helper", "8", "interrupted"))
        _ = talk.heard("item/started", start("helper", "8", "late"))
        _ = talk.heard("item/started", start("t", "2", "late as well"))
        #expect(talk.takeStrays() == ["t": ["late as well"], "helper": ["its own", "late"]])
    }

    /// A review has two names: its items and its end carry the one from the answer, and it stops only by the one it began with.
    @Test func aReviewIsStoppedByTheNameItBeganWith() {
        for answerFirst in [true, false] {
            var talk = CodexTranslator(folder: "/p")
            _ = talk.opened(CodexJSON(["thread": ["id": "t"]]))
            if answerFirst { _ = talk.began(turn: "answer", answered: true) }
            #expect(talk.underWay.isEmpty)
            _ = talk.heard("turn/started", CodexJSON(["threadId": "t", "turn": ["id": "begun"]]))
            if !answerFirst { _ = talk.began(turn: "answer", answered: true) }
            _ = talk.heard("item/started", CodexJSON(["threadId": "t", "turnId": "answer", "item": ["type": "commandExecution", "id": "c", "command": "git diff", "status": "inProgress"]]))
            #expect(talk.underWay.map(\.turn) == ["begun"])
            _ = talk.heard("turn/completed", CodexJSON(["threadId": "t", "turn": ["id": "answer", "status": "interrupted"]]))
            #expect(talk.takeStrays() == ["t": ["c"]] && talk.underWay.isEmpty)
        }
    }

    /// Stopped before it got to a message, Codex forgets it: it isn't in the conversation it keeps.
    @Test func aMessageItNeverGotToGoesWithTheNext() {
        let words = { (text: String) -> [[String: Any]] in [["type": "text", "text": text]] }
        func read(_ client: Any) -> CodexJSON { started(["type": "userMessage", "id": "u", "clientId": client, "content": []]) }
        func end(_ status: String) -> CodexJSON { CodexJSON(["threadId": "t", "turn": ["id": "1", "status": status]]) }
        var talk = opened()
        talk.sent("a", words("first"))
        talk.sent("b", words("second"))
        talk.sent("c", words("third"))
        _ = talk.heard("item/started", read("a"))
        _ = talk.heard("turn/completed", end("interrupted"))
        #expect(talk.takeMissed().map { $0["text"] as? String } == ["second", "third"] && talk.takeMissed().isEmpty)
        // One that doesn't say which it read: the oldest.
        talk.sent("d", words("fourth"))
        _ = talk.heard("item/started", read(NSNull()))
        _ = talk.heard("turn/completed", end("interrupted"))
        #expect(talk.takeMissed().isEmpty)
        // Refused, or done with: nothing is said twice.
        talk.sent("e", words("fifth"))
        talk.refused("e")
        talk.sent("f", words("sixth"))
        _ = talk.heard("turn/completed", end("completed"))
        #expect(talk.takeMissed().isEmpty)
    }

    /// Words as the real one ends with, most of them without a kind.
    @Test func whatTheConnectionAndTheServersSayIsPlain() {
        func said(_ message: String, _ info: Any = "other") -> String { CodexWords.problem(CodexJSON(["message": message, "codexErrorInfo": info])) }
        let away = "Codex couldn't reach OpenAI. Check the connection, then try again."
        #expect(said("stream disconnected before completion: error sending request for url (http://127.0.0.1:1/v1/responses)") == away)
        #expect(said("stream disconnected before completion: stream closed before response.completed") == "Codex lost its connection to OpenAI. Check the connection, then try again.")
        #expect(said("stream disconnected before completion: Rate limit reached for this model. Try again in 11s.") == "Rate limit reached for this model. Try again in 11s.")
        #expect(said("unexpected status 503 Service Unavailable: Overloaded, url: http://127.0.0.1/v1/responses") == "OpenAI's servers didn't answer (503). Try again in a moment.")
        let many = "OpenAI is getting too many requests from you just now. Try again in a moment."
        #expect(said("exceeded retry limit, last status: 429 Too Many Requests", ["responseTooManyFailedAttempts": ["httpStatusCode": 429]]) == many && said("exceeded retry limit, last status: 429 Too Many Requests") == many)
        #expect(said("unexpected status 403 Forbidden: Project does not have access to model, url: http://127.0.0.1/v1/responses") == "OpenAI said no (403): Project does not have access to model")
        #expect(said("unexpected status 401 Unauthorized: Incorrect API key provided, url: http://127.0.0.1/v1/responses") == "The sign-in wasn't accepted: Incorrect API key provided")
    }

    @Test func aRefusedSignInAsksForANewOneOnlyFromOpenAI() {
        let end = CodexJSON(["threadId": "t", "turn": ["id": "1", "status": "failed", "error": ["message": "unexpected status 401 Unauthorized: No.", "codexErrorInfo": "other"]]])
        var talk = opened()
        #expect(talk.heard("turn/completed", end).first == .signInNeeded)
        talk = opened()
        talk.needsAccount = false
        #expect(talk.heard("account/updated", CodexJSON(["authMode": NSNull()])).isEmpty)
        #expect(talk.heard("turn/completed", end) == [.ended(.failed("The sign-in wasn't accepted: No."))])
    }

    /// Sums with numbers like these would end Lanes (found by feeding it mangled recordings).
    @Test func numbersOutOfAllProportion() {
        var talk = opened()
        #expect(talk.heard("account/rateLimits/updated", CodexJSON(["rateLimits": ["primary": ["usedPercent": 5, "windowDurationMins": Int.max, "resetsAt": 1e300]]])) == [.limits([MakerLimit(id: "codex.primary", name: "Now", usedPercent: 5)])])
        _ = talk.heard("item/started", CodexJSON(["threadId": "t", "turnId": "1", "startedAtMs": -1e300, "item": ["type": "reasoning", "id": "r"]]))
        _ = talk.heard("item/completed", CodexJSON(["threadId": "t", "turnId": "1", "completedAtMs": 1e300, "item": ["type": "reasoning", "id": "r"]]))
        _ = talk.asked("item/tool/requestUserInput", request: 1, CodexJSON(["threadId": "t", "autoResolutionMs": 1e14, "questions": [["id": "q", "question": "Which?"]]]))
        #expect(talk.waiting.first?.patience == 86_400)
    }

    /// JSON has no such numbers, and writing one would end Lanes.
    @Test func aNumberHasToBeOne() {
        let form = CodexJSON(["threadId": "t", "serverName": "shop", "mode": "form", "message": "How much?", "requestedSchema": ["type": "object", "properties": ["amount": ["type": "number", "title": "Amount"]]]])
        for odd in ["nan", "inf", "-infinity", "1e999"] {
            var talk = opened()
            guard case .asks(let question)? = talk.asked("mcpServer/elicitation/request", request: 1, form)?.first else { Issue.record("no question"); return }
            let (reply, events) = talk.answer(question.id, .parts(["amount": [odd]]))
            guard reply == nil, case .asks(let again)? = events.first else { Issue.record("took \(odd)"); return }
            #expect(again.reason == "“Amount” has to be a number.")
        }
    }

    @Test func anAgentsQuestionSaysWhoAsks() {
        var talk = opened()
        guard case .asks(let question)? = talk.asked("item/commandExecution/requestApproval", request: "r1", CodexJSON(["threadId": "t2", "command": "/bin/bash -lc \"echo \\\"hi\\\"\"", "networkApprovalContext": NSNull()]))?.first else { Issue.record("no question"); return }
        #expect(question.title == "An agent wants to run a command. Allow it?" && question.detail == "echo \"hi\"" && question.id == "codex-r1")
        #expect(talk.heard("serverRequest/resolved", CodexJSON(["threadId": "t2", "requestId": "r1"])) == [.settled(question: "codex-r1")])
        _ = talk.heard("item/started", CodexJSON(["threadId": "t2", "turnId": "9", "item": ["type": "fileChange", "id": "f", "status": "inProgress", "changes": [["path": "/p/new.txt", "kind": ["type": "add"], "diff": "hi\n"]]] as [String: Any]]))
        guard case .asks(let change)? = talk.asked("item/fileChange/requestApproval", request: 3, CodexJSON(["threadId": "t2", "turnId": "9", "itemId": "f"]))?.first else { Issue.record("no question"); return }
        #expect(change.title == "An agent wants to change files. Allow it?" && change.changes == [FileChange(path: "/p/new.txt", isNew: true, lines: [.init(.added, "hi", 1)])])
        guard case .asks(let online)? = talk.asked("item/commandExecution/requestApproval", request: 2, CodexJSON(["threadId": "t", "networkApprovalContext": ["host": "registry.npmjs.org", "protocol": "https"],
            "availableDecisions": ["accept", "acceptForSession", ["applyNetworkPolicyAmendment": ["network_policy_amendment": ["host": "registry.npmjs.org", "action": "allow"]]], "cancel"]]))?.first else { Issue.record("no question"); return }
        #expect(online.kind == .access && online.title == "Connect to registry.npmjs.org?" && online.detail == "https://registry.npmjs.org" && online.options.map(\.name) == ["Allow", "Allow for this session", "Always allow registry.npmjs.org", "Don't allow", "Don't allow, and stop"])
    }

    @Test func whatIsAskedForIsAllShown() {
        var talk = opened()
        func ask(_ method: String, _ params: [String: Any]) -> MakerQuestion? {
            guard case .asks(let question)? = talk.asked(method, request: Int.random(in: 100..<1_000_000), CodexJSON(params.merging(["threadId": "t"]) { $1 }))?.first else { return nil }
            return question
        }
        // Its own words can be long: what it would get comes before them.
        let more = ask("item/commandExecution/requestApproval", ["command": "ls", "reason": "a\nb\nc\nd\ne\nf", "additionalPermissions": ["network": ["enabled": true], "fileSystem": ["write": ["/"]]]])
        #expect(more?.reason?.hasPrefix("It also needs to go online, and to write in /.\n") == true)
        #expect(ask("item/fileChange/requestApproval", ["itemId": "f", "grantRoot": "/Users", "reason": "a\nb"])?.reason?.hasPrefix("It wants to write anywhere in /Users") == true)
        // A shell from anywhere but the Mac's usual places is a program like any other.
        #expect(ask("item/commandExecution/requestApproval", ["command": "/tmp/x/zsh -lc 'ls'"])?.detail == "/tmp/x/zsh -lc 'ls'")
        #expect(["/bin/zsh -lc 'ls'", "bash -c ls", "/opt/homebrew/bin/bash -lc \"ls\""].allSatisfy { ask("item/commandExecution/requestApproval", ["command": $0])?.detail == "ls" })
        // Something Lanes has no words for isn't given.
        let access = ask("item/permissions/requestApproval", ["permissions": ["network": ["enabled": true], "camera": ["enabled": true]] as [String: Any]])
        #expect(access?.detail == "Go online")
        let given = talk.answer(access?.id ?? "", .option("session")).reply?.result["permissions"] as? [String: Any]
        #expect(given.map { Array($0.keys) } == ["network"])
    }

    @Test func limitsHaveNames() {
        #expect([300, 60, 10_080, 1_440, 43_200, 15, 4_320, 299].map { CodexWords.window(minutes: $0) } == ["Last 5 hours", "Last hour", "This week", "Last 24 hours", "This month", "Last 15 minutes", "Last 3 days", "Last 5 hours"])
        var talk = opened()
        guard case .limits(let all)? = talk.limits([CodexJSON(["limitId": "spark", "limitName": "GPT Spark", "primary": ["usedPercent": 5, "windowDurationMins": 300]]), CodexJSON(["limitId": "codex", "primary": ["usedPercent": 100, "windowDurationMins": 10_080, "resetsAt": 50], "rateLimitReachedType": "workspace_member_credits_depleted"])]).first else { Issue.record("no limits"); return }
        #expect(all.map(\.name) == ["This week", "GPT Spark: last 5 hours"] && all.map(\.id) == ["codex.primary", "spark.primary"])
        // An update that leaves things out doesn't take them away; one that says the same says nothing.
        #expect(talk.limits([CodexJSON(["limitId": "codex", "primary": NSNull(), "secondary": NSNull()])]).isEmpty)
        let end = talk.heard("turn/completed", CodexJSON(["threadId": "t", "turn": ["id": "1", "status": "failed", "error": ["message": "x", "codexErrorInfo": "usageLimitExceeded"]]]), now: Date(timeIntervalSince1970: 100))
        #expect(end.last == .ended(.limit("Your workspace has used up its Codex credits.", resetsAt: Date(timeIntervalSince1970: 50))))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let british = Locale(identifier: "en_GB"), now = Date(timeIntervalSince1970: 1_798_200_000)
        #expect(CodexWords.resets(now.addingTimeInterval(3_600), now: now, calendar: calendar, locale: british) == "It resets at 13:00.")
        #expect(CodexWords.resets(now.addingTimeInterval(3 * 86_400), now: now, calendar: calendar, locale: british) == "It resets on Monday 28 December at 12:00.")
    }

    @Test func warningsWorthSaying() {
        var talk = opened()
        #expect(talk.heard("warning", CodexJSON(["message": "Heads up: Long threads and multiple compactions can cause the model to be less accurate."])).isEmpty)
        #expect(talk.heard("mcpServer/startupStatus/updated", CodexJSON(["name": "shop", "status": "failed", "error": "no such file"])) == [.notice("Codex's connection “shop” didn't start: no such file")])
        #expect(talk.heard("mcpServer/startupStatus/updated", CodexJSON(["name": "shop", "status": "ready"])).isEmpty)
        #expect(talk.heard("thread/name/updated", CodexJSON(["threadId": "t", "threadName": "Fix the cart"])) == [.title("Fix the cart")])
        let expired = talk.heard("turn/completed", CodexJSON(["threadId": "t", "turn": ["id": "1", "status": "failed", "error": ["message": "x", "codexErrorInfo": "unauthorized"]]]))
        #expect(expired == [.signInNeeded, .ended(.failed("Codex isn't signed in any more."))])
    }

    @Test func diffsThatAreHardToRead() {
        // Windows line ends, a line that looks like a heading, no new line at the end, and two hunks.
        let change = CodexDiff.change(path: "/p/a", kind: .update, diff: "@@ -1,2 +1,2 @@\r\n--- old\r\n+++ new\r\n same\r\n@@ -9 +9,2 @@ func x\n-a\n+b\n\\ No newline at end of file\n+@@ c\n\n\nMoved to: /p/b")
        #expect(change.lines == [.init(.removed, "-- old", 1), .init(.added, "++ new", 1), .init(.same, "same", 2), .init(.gap, ""), .init(.removed, "a", 9), .init(.added, "b", 9), .init(.added, "@@ c", 10)])
        #expect(CodexDiff.change(path: "/p/a", kind: .add, diff: "").lines.isEmpty && CodexDiff.change(path: "/p/a", kind: .add, diff: "one\n\ntwo").lines.map(\.text) == ["one", "", "two"])
        #expect(CodexDiff.change(path: "/p/a", kind: .add, diff: String(repeating: "x\n", count: 50_000)).lines.count == 2_000)
    }

    @Test func commandsWithoutTheirShell() {
        let plain = CodexSteps.plainCommand
        #expect(plain("/bin/zsh -lc 'npm test'") == "npm test" && plain("bash -lc ls") == "ls" && plain("npm test") == "npm test")
        #expect(plain(#"/bin/zsh -lc "sh -c 'exit 3' && echo \"\$HOME\"""#) == #"sh -c 'exit 3' && echo "$HOME""#)
        #expect(plain("/bin/zsh -lc 'it'\"'\"'s'") == "it's" && plain("/bin/zsh -lc 'a\nb'") == "a\nb")
        // More than one word after it isn't what Codex writes: it's left as it is.
        #expect(plain("/bin/zsh -lc echo hi") == "/bin/zsh -lc echo hi" && plain("/bin/zsh -lc 'open") == "/bin/zsh -lc 'open")
    }

    @Test func modesSayWhatTheyDo() {
        let modes = CodexMode.all(onlyLooks: false, canPlan: true) + CodexMode.all(onlyLooks: true, canPlan: true)
        #expect(modes.map(\.mode.kind) == [.ask, .edits, .plan, .never])
        #expect(modes.map { $0.policy()["type"] as? String } == ["readOnly", "workspaceWrite", "readOnly", "readOnly"] && modes.allSatisfy { $0.policy()["networkAccess"] as? Bool == false })
        #expect(modes[1].policy(folders: ["/other"])["writableRoots"] as? [String] == ["/other"])
        #expect(modes.map(\.approval) == ["on-request", "on-request", "on-request", "never"])
    }
}
