import Foundation
import Testing
@testable import LanesCore

@Suite("Agents over ACP: when things cross, stall or come late") struct ACPTroubleTests {
    private let resumes: ACPObject = ["loadSession": true, "sessionCapabilities": ["resume": ACPObject()]]
    private let options: [ACPObject] = [["optionId": "yes", "name": "Allow once", "kind": "allow_once"], ["optionId": "no", "name": "Deny", "kind": "reject_once"]]
    private let test: ACPObject = ["toolCallId": "t1", "title": "npm test", "kind": "execute", "status": "pending", "rawInput": ["command": "npm test", "description": "Run the tests"]]
    private func permission(_ id: Any, session: String = "s1") -> ACPObject {
        ["jsonrpc": "2.0", "id": id, "method": "session/request_permission", "params": ["sessionId": session, "toolCall": test, "options": options]]
    }
    private func words(_ text: String) -> ACPObject { ["sessionUpdate": "agent_message_chunk", "content": ["type": "text", "text": text]] }
    private func outcome(_ one: ACPRecording, _ id: Int) -> String? { one.sent.last { $0.whole("id") == id && $0["result"] != nil }?.object("result")?.object("outcome")?.text("outcome") }

    // MARK: Questions that cross with something else

    @Test func askedJustAfterAStopIsToldNoAtOnce() throws {
        let one = ACPRecording.open(.antigravity)
        #expect(one.say("Go"))
        one.keep(one.talk.interrupt(one.now))
        // It was on its way when the person stopped it.
        one.hear(permission(9))
        #expect(one.chat.asked.isEmpty && outcome(one, 9) == "cancelled")
        try one.reply(to: "session/prompt", ["stopReason": "cancelled"])
        #expect(one.chat.ends == [.interrupted])
        // The next turn asks as always.
        #expect(one.say("Again"))
        one.hear(permission(10))
        #expect(one.chat.asked.count == 1)
    }

    @Test func aHelpersQuestionOutlivesTheTurn() throws {
        let one = ACPRecording.open(.grok)
        #expect(one.say("Go"))
        one.hear(["method": "_x.ai/session_notification", "params": ["sessionId": "s1", "update": ["sessionUpdate": "subagent_spawned", "child_session_id": "child", "description": "Look"]]])
        one.hear(permission(9, session: "child"))
        let question = try #require(one.chat.asked.first)
        try one.reply(to: "session/prompt", ["stopReason": "end_turn"])
        // The app forgets what waited at a turn's end, so it's told again.
        #expect(one.chat.ends == [.done] && one.chat.asked == [question] && one.chat.events.last == .asks(question))
        one.keep(one.talk.answer(question.id, .option("yes"), now: one.now))
        #expect(outcome(one, 9) == "selected")
    }

    @Test func whatStillWaitsAtTheEndIsAnswered() throws {
        let one = ACPRecording.open(.antigravity)
        #expect(one.say("Go"))
        one.hear(permission(9))
        try one.reply(to: "session/prompt", ["stopReason": "end_turn"])
        #expect(one.chat.asked.isEmpty && outcome(one, 9) == "cancelled")
    }

    @Test func aQuestionItTakesBackIsAnsweredToo() throws {
        let one = ACPRecording.open(.antigravity)
        #expect(one.say("Go"))
        one.hear(permission(9))
        one.hear(["method": "$/cancel_request", "params": ["requestId": 9]])
        #expect(one.chat.asked.isEmpty && outcome(one, 9) == "cancelled")
    }

    @Test func anAnswerWhoseNameIsAnotherOnesId() throws {
        let one = ACPRecording.open(.antigravity)
        #expect(one.say("Go"))
        one.hear(["id": "f", "method": "elicitation/create", "params": ["sessionId": "s1", "mode": "form", "message": "How many?", "requestedSchema": ["type": "object", "properties": [
            "q1": ["type": "string", "title": "How many?", "oneOf": [["const": "1", "title": "2"], ["const": "2", "title": "1"]]],
        ]]]])
        one.keep(one.talk.answer(try #require(one.chat.asked.first).id, .parts(["q1": ["1"]]), now: one.now))
        #expect(one.sent.last?.object("result")?.object("content")?.text("q1") == "2")
    }

    @Test func aFormSaysWhatItIsAbout() throws {
        func ask(_ properties: ACPObject) throws -> (MakerQuestion, ACPRecording) {
            let one = ACPRecording.open(.antigravity)
            _ = one.say("Go")
            one.hear(["id": 9, "method": "elicitation/create", "params": ["sessionId": "s1", "mode": "form", "message": "Delete the shop's orders?", "requestedSchema": ["type": "object", "properties": properties]]])
            return (try #require(one.chat.asked.first), one)
        }
        let (sure, _) = try ask(["sure": ["type": "boolean", "title": "Sure?"]])
        #expect(sure.reason == "Delete the shop's orders?" && sure.parts.first?.text == "Sure?")
        // Said once where the question is the same.
        #expect(try ask(["a": ["type": "string"]]).0.reason == nil)
        // One with nothing to fill in only wants a yes.
        let (bare, one) = try ask([:])
        #expect(bare.parts.first?.text == "Delete the shop's orders?" && bare.parts.first?.options.count == 2)
        one.keep(one.talk.answer(bare.id, .parts([bare.parts[0].id: [bare.parts[0].options[0].name]]), now: one.now))
        #expect(one.sent.last?.object("result")?.text("action") == "accept" && one.sent.last?.object("result")?.object("content")?.isEmpty == true)
        let (again, other) = try ask([:])
        other.keep(other.talk.answer(again.id, .parts([again.parts[0].id: [again.parts[0].options[1].name]]), now: other.now))
        #expect(other.sent.last?.object("result")?.text("action") == "decline")
    }

    /// Grok passes on a connection's question under a name of its own, and wants the answer in its own shape too.
    @Test func aConnectionsQuestionThroughGrok() throws {
        for (answer, outcome) in [(MakerAnswer.parts(["sure": ["Yes"]]), "accept"), (.cancel, "cancel")] {
            let one = ACPRecording.open(.grok)
            _ = one.say("Go")
            one.hear(["id": 9, "method": "_x.ai/mcp/elicit", "params": ["sessionId": "s1", "toolCallId": "mcp-elicit-1", "serverName": "shop-admin", "message": "Delete the orders?", "mode": "form",
                                                                       "requestedSchema": ["type": "object", "properties": ["sure": ["type": "boolean", "title": "Sure?"]]]]])
            let question = try #require(one.chat.asked.first)
            #expect(question.title == "shop-admin has a question" && question.reason == "Delete the orders?")
            one.keep(one.talk.answer(question.id, answer, now: one.now))
            let said = try #require(one.sent.last?.object("result"))
            #expect(said.text("outcome") == outcome && (outcome == "cancel" || said.object("content")?["sure"] as? Bool == true) && one.chat.calls.isEmpty)
        }
        // One that wants a page opened is the program's own to do.
        let one = ACPRecording.open(.grok)
        one.hear(["id": 9, "method": "_x.ai/mcp/elicit", "params": ["sessionId": "s1", "serverName": "x", "mode": "url", "url": "https://example.com"]])
        #expect(one.chat.asked.isEmpty && one.sent.last?.object("error")?.whole("code") == -32601)
    }

    // MARK: Changes that stall, or that come before the first message

    @Test func aChangeItNeverAnswersHoldsNothingUp() throws {
        let one = ACPRecording(.grok, MakerStart(folder: "/p", model: "b"))
        one.talk.begin(one.now)
        one.keep([])
        one.hear(["id": 1, "result": ["_meta": ["modelState": ["currentModelId": "a", "availableModels": [["modelId": "a", "name": "A"], ["modelId": "b", "name": "B"]]]]]])
        one.hear(["id": 2, "result": ["sessionId": "s1"]])
        #expect(one.methods().last == "session/set_model" && one.chat.started.isEmpty)
        one.now += 1
        one.keep(one.talk.wake(one.now))
        // Waiting for it isn't asking again and again.
        #expect(try #require(one.talk.wakeAt) > one.now.addingTimeInterval(1))
        one.now += 60
        one.keep(one.talk.wake(one.now))
        #expect(one.chat.started == ["s1"] && one.chat.notices.count == 1 && one.chat.models?.current == "a" && one.say("Hello"))
        // And on the way.
        try one.reply(to: "session/prompt", ["stopReason": "end_turn"])
        one.keep(one.talk.set(model: "b", effort: nil, now: one.now))
        #expect(one.say("Now?") && one.methods().last == "session/set_model" && !one.say("And more?"))
        one.now += 60
        one.keep(one.talk.wake(one.now))
        #expect(one.methods().last == "session/prompt" && one.chat.notices.count == 2)
    }

    @Test func aModePickedBeforeTheFirstMessageIsTheOneItsIn() throws {
        let one = ACPRecording.open(.grok, MakerStart(folder: "/p", mode: "plan"), can: resumes)
        try one.reply(to: "session/set_mode")
        #expect(one.chat.modes?.current == "plan")
        one.keep(one.talk.set(mode: "always-approve", now: one.now))
        try one.reply(to: "session/close")
        // Nothing was said in it, so there's nothing to open again.
        try one.refuse("session/resume", -32603, "Path not found.")
        #expect(one.methods().last == "session/new" && one.sent.last?.object("params")?.object("_meta")?.flag("yoloMode") == true)
        try one.reply(to: "session/new", ["sessionId": "s2"])
        one.now += 1
        one.keep(one.talk.wake(one.now))
        #expect(one.chat.modes?.current == "always-approve" && one.chat.started.last == "s2" && one.methods().last == "session/new" && one.chat.notices.isEmpty)
    }

    @Test func whatWasPickedMeanwhileStaysWhenTheFolderIsTrusted() throws {
        let state: ACPObject = ["modelState": ["currentModelId": "a", "availableModels": [["modelId": "a", "name": "A"], ["modelId": "b", "name": "B"]]]]
        let one = ACPRecording(.grok, MakerStart(folder: "/p", model: "a", mode: "default"))
        one.talk.begin(one.now)
        one.keep([])
        one.hear(["id": 1, "result": ["_meta": state]])
        one.hear(["id": 2, "result": ["sessionId": "s1", "models": state["modelState"]!]])
        one.hear(["id": 0, "method": "_x.ai/folder_trust/request", "params": ["sessionId": "s1", "workspace": "/p"]])
        one.now += 1
        one.keep(one.talk.wake(one.now))
        one.keep(one.talk.set(model: "b", effort: nil, now: one.now))
        try one.reply(to: "session/set_model", ["models": (state["modelState"] as! ACPObject).merging(["currentModelId": "b"]) { $1 }])
        one.keep(one.talk.set(mode: "plan", now: one.now))
        try one.reply(to: "session/set_mode")
        one.sent = []
        one.keep(one.talk.answer(try #require(one.chat.asked.first).id, .option("trust"), now: one.now))
        try one.reply(to: "session/new", ["sessionId": "s2", "models": state["modelState"]!])
        #expect(one.sent.last?.object("params")?.text("modelId") == "b")
        try one.reply(to: "session/set_model", ["models": (state["modelState"] as! ACPObject).merging(["currentModelId": "b"]) { $1 }])
        try one.reply(to: "session/set_mode")
        one.now += 1
        one.keep(one.talk.wake(one.now))
        #expect(one.chat.started == ["s1", "s2"] && one.chat.models?.current == "b" && one.chat.modes?.current == "plan")
    }

    // MARK: Late and early

    @Test func aStepOfATurnThatIsOverKeepsWhatItSaid() throws {
        let one = ACPRecording.open(.antigravity)
        #expect(one.say("Go"))
        one.update(["sessionUpdate": "tool_call"].merging(test) { $1 })
        one.keep(one.talk.interrupt(one.now))
        one.now += 11
        one.keep(one.talk.wake(one.now))
        #expect(one.chat.ends == [.interrupted])
        one.update(["sessionUpdate": "tool_call_update", "toolCallId": "t1", "status": "failed", "content": [["type": "content", "content": ["type": "text", "text": "stopped"]]]])
        #expect(one.chat.items.count == 1 && one.chat.calls.first?.title == "Run the tests" && one.chat.calls.first?.state == .failed && one.chat.calls.first?.output == "stopped")
        #expect(one.chat.events.filter { $0 == .began }.count == 1)
    }

    /// Some models behind an agent count their calls from the start in each answer: "call_0".
    @Test func theSameIdInAnotherTurnIsAnotherStep() throws {
        let one = ACPRecording.open(.grok)
        for command in ["npm test", "npm run build"] {
            #expect(one.say(command))
            one.update(["sessionUpdate": "tool_call"].merging(test) { $1 }.merging(["rawInput": ["command": command, "description": command]]) { $1 })
            one.update(["sessionUpdate": "tool_call_update", "toolCallId": "t1", "status": "completed"])
            try one.reply(to: "session/prompt", ["stopReason": "end_turn"])
        }
        #expect(one.chat.calls.map(\.detail) == ["npm test", "npm run build"] && one.chat.calls.allSatisfy { $0.state == .done })
    }

    @Test func stoppingWhatItBeganByItselfAlwaysWorks() {
        for dialect in [ACPDialect.grok, .antigravity] {
            let one = ACPRecording.open(dialect)
            one.update(words("The build is "))
            #expect(one.talk.isWorking)
            one.keep(one.talk.interrupt(one.now))
            one.update(words("done, and"))
            one.now += 11
            one.keep(one.talk.wake(one.now))
            #expect(one.chat.ends == [.interrupted] && one.say("Now"), "\(dialect.maker.name)")
        }
    }

    @Test func nothingItLeftInTheBackgroundRunsForEver() throws {
        let one = ACPRecording.open(.grok)
        #expect(one.say("Go"))
        one.update(["sessionUpdate": "tool_call"].merging(test) { $1 }.merging(["_meta": ["x.ai/tool": ["name": "run_terminal_command"]]]) { $1 })
        one.update(["sessionUpdate": "tool_call_update", "toolCallId": "t1", "status": "completed", "rawOutput": ["type": "BackgroundTaskStarted", "task_id": "t1"]])
        try one.reply(to: "session/prompt", ["stopReason": "end_turn"])
        #expect(one.chat.calls.first?.state == .running)
        // Lanes closes the program, and what it left goes with it.
        one.keep(one.talk.over(problem: nil, one.now))
        #expect(one.chat.calls.first?.state == .failed && one.chat.ends == [.done] && one.chat.events.last == .closed(problem: nil))
    }

    @Test func waitingToTryAgainIsOverWhenItWorksAgain() {
        let one = ACPRecording.open(.grok)
        #expect(one.say("Go"))
        one.hear(["method": "_x.ai/session_notification", "params": ["sessionId": "s1", "update": ["sessionUpdate": "retry_state", "type": "retrying", "error_type": "rate_limited"]]])
        #expect(one.chat.events.contains { if case .doing(let what?) = $0 { return what.contains("tries again") } else { return false } })
        one.update(["sessionUpdate": "tool_call"].merging(test) { $1 })
        #expect(one.chat.events.last { if case .doing = $0 { return true } else { return false } } == .doing(nil))
    }

    @Test func messagesWithIdsThatBeginTheSame() {
        let one = ACPRecording.open(.antigravity)
        #expect(one.say("Go"))
        for (id, text) in [("step-12", "Twelve."), ("step-1", "One.")] { one.update(words(text).merging(["messageId": id]) { $1 }) }
        one.hear(["id": 3, "result": ["stopReason": "end_turn"]])
        #expect(one.chat.texts == ["Twelve.", "One."])
    }

    @Test func aPlanNobodyKnowsTakesNoToDosAway() {
        let one = ACPRecording.open(.antigravity)
        #expect(one.say("Go"))
        one.update(["sessionUpdate": "plan_update", "plan": ["type": "items", "planId": "list", "entries": [["content": "One", "status": "pending"]]]])
        one.update(["sessionUpdate": "plan_removed", "planId": "another"])
        #expect(!one.chat.events.contains(.todos([])))
        one.update(["sessionUpdate": "plan_removed", "planId": "list"])
        #expect(one.chat.events.last == .todos([]))
    }

    /// A helper's own state can be told many times, and its name can change after it's done.
    @Test func aHelperThatIsDoneStaysDone() throws {
        let one = ACPRecording.open(.antigravity)
        #expect(one.say("Go"))
        one.update(["sessionUpdate": "subagent_update", "sessionId": "child", "title": "Reader"])
        one.update(["sessionUpdate": "subagent_update", "sessionId": "child", "state": ["state": "idle", "stopReason": "error"]])
        one.update(["sessionUpdate": "subagent_update", "sessionId": "child", "title": "The reader"])
        #expect(one.chat.calls.count == 1 && one.chat.calls.first?.state == .failed)
    }

    // MARK: As the real programs do it

    /// Grok can plan by itself in any mode. Afterwards it says "default", and still does everything without asking.
    @Test func oneThatNeverAsksStillDoesntAfterAPlan() throws {
        let one = ACPRecording.open(.grok, MakerStart(folder: "/p", mode: "always-approve"), can: resumes)
        #expect(one.say("Plan it and do it") && one.chat.modes?.current == "always-approve")
        one.update(["sessionUpdate": "current_mode_update", "currentModeId": "plan"])
        #expect(one.chat.modes?.current == "plan")
        one.update(["sessionUpdate": "current_mode_update", "currentModeId": "default"])
        #expect(one.chat.modes?.current == "always-approve")
        // Out of its plan by hand is back to that too.
        one.update(["sessionUpdate": "current_mode_update", "currentModeId": "plan"])
        one.keep(one.talk.set(mode: "always-approve", now: one.now))
        try one.reply(to: "session/prompt", ["stopReason": "end_turn"])
        #expect(one.sent.last?.object("params")?.text("modeId") == "default" && !one.methods().contains("session/close"))
        try one.reply(to: "session/set_mode")
        #expect(one.chat.modes?.current == "always-approve")
        // Asking first takes opening it again, also from a plan.
        one.update(["sessionUpdate": "current_mode_update", "currentModeId": "plan"])
        one.keep(one.talk.set(mode: "default", now: one.now))
        #expect(one.methods().last == "session/close")
        try one.reply(to: "session/close")
        #expect(one.sent.last?.object("params")?.object("_meta")?["yoloMode"] as? Bool == false)
        try one.reply(to: "session/resume")
        try one.reply(to: "session/set_mode")
        #expect(one.chat.modes?.current == "default" && one.say("Now ask"))
    }

    /// The person's own settings for Grok can say it never asks. What Lanes shows is what it is.
    @Test func askingFirstIsSaidOutLoud() throws {
        for mode in [nil, "default", "plan"] {
            let meta = try #require(ACPRecording.open(.grok, MakerStart(folder: "/p", mode: mode)).sent[1].object("params")?.object("_meta"))
            #expect(meta["yoloMode"] as? Bool == false && meta["autoMode"] as? Bool == false)
        }
        #expect(ACPRecording.open(.grok, MakerStart(folder: "/p", mode: "auto")).sent[1].object("params")?.object("_meta")?["yoloMode"] as? Bool == false)
    }

    /// Its commands come before its answer when a conversation carries on.
    @Test func whatItSaysBeforeItsAnswerCounts() throws {
        let one = ACPRecording(.grok, MakerStart(folder: "/p", conversation: "s1"))
        one.talk.begin(one.now)
        one.keep([])
        one.hear(["id": 1, "result": ["agentCapabilities": resumes]])
        one.update(["sessionUpdate": "available_commands_update", "availableCommands": [["name": "compact", "description": "Makes room"]]])
        try one.reply(to: "session/resume")
        // A plan it was left in goes on without a word, so what it's in is said.
        #expect(one.sent.last?.object("params")?.text("modeId") == "default" && one.chat.started.isEmpty)
        try one.reply(to: "session/set_mode")
        #expect(one.chat.modes?.current == "default" && one.chat.events.contains(.commands([MakerCommand(name: "compact", what: "Makes room")])) && one.chat.started == ["s1"])
        // The ids of before aren't known here, so none is used again.
        #expect(one.say("Go"))
        one.update(["sessionUpdate": "tool_call"].merging(test) { $1 })
        #expect(one.chat.items.first?.id != "s1/t1" && one.chat.items.first?.id.hasPrefix("s1/") == true)
    }

    private func own(_ one: ACPRecording, _ update: ACPObject, session: String = "s1") { one.hear(["method": "_x.ai/session_notification", "params": ["sessionId": session, "update": update]]) }

    /// Grok asks for its helpers in the conversation's own name, and they work on after its turn.
    @Test func whatAHelperAsksInTheConversationsName() throws {
        let one = ACPRecording.open(.grok)
        #expect(one.say("Go"))
        own(one, ["sessionUpdate": "subagent_spawned", "child_session_id": "child", "description": "Count things"])
        try one.reply(to: "session/prompt", ["stopReason": "end_turn"])
        one.update(["sessionUpdate": "tool_call"].merging(test) { $1 }, session: "child")
        var ask = permission(9)
        ask["params"] = ["sessionId": "s1", "toolCall": test.merging(["_meta": ["x.ai/requestingSessionId": "child"]]) { $1 }, "options": options]
        one.hear(ask)
        let question = try #require(one.chat.asked.first)
        #expect(question.detail == "npm test" && question.reason?.contains("For the agent it started: Count things") == true)
        // It's the helper's step, not one of the conversation's.
        #expect(one.chat.calls.map(\.kind) == [.helper] && one.chat.calls[0].output == "Run the tests\n")
        #expect(one.say("Something else"))
        try one.reply(to: "session/prompt", ["stopReason": "end_turn"])
        #expect(one.chat.asked == [question])
        // The helper is gone, and so is its question.
        own(one, ["sessionUpdate": "subagent_finished", "child_session_id": "child", "status": "cancelled"])
        #expect(one.chat.asked.isEmpty && outcome(one, 9) == "cancelled" && one.chat.calls[0].state == .failed)
    }

    @Test func aQuestionSettledWithoutThePersonIsGone() {
        let one = ACPRecording.open(.grok)
        #expect(one.say("Go"))
        one.hear(permission(9))
        own(one, ["sessionUpdate": "interaction_resolved", "tool_call_id": "other"])
        #expect(one.chat.asked.count == 1)
        own(one, ["sessionUpdate": "interaction_resolved", "tool_call_id": "t1"])
        #expect(one.chat.asked.isEmpty)
    }

    @Test func changingTheModeSaysWhatStopsWithIt() throws {
        let one = ACPRecording.open(.grok, can: resumes)
        #expect(one.say("Go"))
        one.update(["sessionUpdate": "tool_call"].merging(test) { $1 }.merging(["_meta": ["x.ai/tool": ["name": "run_terminal_command"]]]) { $1 })
        one.update(["sessionUpdate": "tool_call_update", "toolCallId": "t1", "status": "completed", "rawOutput": ["type": "BackgroundTaskStarted", "task_id": "t1"]])
        try one.reply(to: "session/prompt", ["stopReason": "end_turn"])
        one.keep(one.talk.set(mode: "auto", now: one.now))
        #expect(one.methods().last == "session/close" && one.chat.notices.count == 1)
        one.hear(["method": "_x.ai/task_completed", "params": ["sessionId": "s1", "update": ["sessionUpdate": "task_completed", "task_snapshot": ["task_id": "t1", "output": "", "exit_code": NSNull(), "signal": "killed"]]]])
        #expect(one.chat.calls.first?.state == .failed)
    }

    @Test func aChangeWaitsNoLongerThanTheTurn() throws {
        let one = ACPRecording.open(.grok, can: resumes)
        #expect(one.say("Go"))
        one.keep(one.talk.set(mode: "always-approve", now: one.now))
        one.keep(one.talk.interrupt(one.now))
        one.now += 11
        one.keep(one.talk.wake(one.now))
        #expect(one.chat.ends == [.interrupted] && one.methods().last == "session/close")
    }

    /// The person turns "Never ask" off while it works: they hear when that counts, and nothing else waits for it.
    @Test func aModeThatHasToWaitSaysSo() throws {
        let state: ACPObject = ["currentModelId": "a", "availableModels": [["modelId": "a", "name": "A"], ["modelId": "b", "name": "B"]]]
        let one = ACPRecording.open(.grok, MakerStart(folder: "/p", mode: "always-approve"), can: resumes, new: ["models": state])
        #expect(one.say("Go"))
        one.keep(one.talk.set(mode: "default", now: one.now))
        #expect(one.chat.notices == ["Grok changes to that when this turn is over."])
        one.keep(one.talk.set(model: "b", effort: nil, now: one.now))
        #expect(one.methods().last == "session/set_model")
        try one.reply(to: "session/set_model", ["models": state.merging(["currentModelId": "b"]) { $1 }])
        try one.reply(to: "session/prompt", ["stopReason": "end_turn"])
        #expect(one.methods().last == "session/close" && one.chat.notices.count == 1)
    }

    /// While the person thinks about a question, or a command runs, it isn't quiet because it's done.
    @Test func workingByItselfIsNotOverWhileSomethingWaits() throws {
        let one = ACPRecording.open(.antigravity)
        one.update(words("I'll run the tests."))
        one.hear(permission(9))
        #expect(one.talk.wakeAt == nil)
        one.keep(one.talk.answer(try #require(one.chat.asked.first).id, .option("yes"), now: one.now))
        one.update(["sessionUpdate": "tool_call_update", "toolCallId": "t1", "status": "in_progress"])
        #expect(one.talk.wakeAt == nil)
        one.update(["sessionUpdate": "tool_call_update", "toolCallId": "t1", "status": "completed"])
        one.now += 5
        one.keep(one.talk.wake(one.now))
        #expect(one.chat.ends == [.done])
    }

    /// Grok calls a conversation by the first words said in it. After a handover those are Lanes' own.
    @Test func theFirstWordsAreNoName() {
        let one = ACPRecording.open(.grok)
        #expect(one.say("Until now Codex   had this.\n\n<conversation>\n- It fixed the total\n</conversation>\n\nNow the tests."))
        for title in ["Until now Codex had this. <conversation> - It fixed the", "Until now Codex had…", "Tests for the total"] { one.update(["sessionUpdate": "session_info_update", "title": title]) }
        #expect(one.chat.events.compactMap { if case .title(let title) = $0 { return title } else { return nil } } == ["Tests for the total"])
    }

    @Test func aLimitReachedByItselfIsSaid() {
        let one = ACPRecording.open(.grok)
        one.update(words("The build is done, so"))
        own(one, ["sessionUpdate": "retry_state", "type": "exhausted", "attempts": 0, "reason": "API error (status 429 Too Many Requests): rate_limit: You have reached your weekly usage limit.", "is_rate_limited": true])
        own(one, ["sessionUpdate": "turn_completed", "stop_reason": "rate_limit"])
        #expect(one.chat.ends == [.limit("You have reached your weekly usage limit.", resetsAt: nil)])
    }

    /// As the real program words them: an error comes as a reply, and the turn ends as if all were well.
    @Test func errorsThatComeAsReplies() {
        func end(_ said: String) -> [MakerEvent] {
            let one = ACPRecording.open(.antigravity)
            _ = one.say("Go")
            one.update(words("Some words first."))
            one.update(words("\n⚠ agent executor error: generating and executing: \(said), Details: []\n"))
            one.hear(["id": 3, "result": ["stopReason": "end_turn"]])
            #expect(one.chat.texts == ["Some words first."])
            return one.chat.events.filter { if case .ended = $0 { return true } else { return $0 == .signInNeeded } }
        }
        #expect(end("Error 400, Message: The story is too long.\n\nline two\nline three, Status: INVALID_ARGUMENT") == [.ended(.failed("The story is too long."))])
        #expect(end("Error 401, Message: Request had invalid authentication credentials., Status: UNAUTHENTICATED") == [.ended(.failed("Antigravity needs you to sign in again.")), .signInNeeded])
        #expect(end("Error 500, Message: Broke, Status: INTERNAL") == [.ended(.failed("Broke"))])
    }

    /// One that carries on has something in it, so it's never swapped for an empty one.
    @Test func anOlderConversationIsNotLostToAChange() throws {
        let one = ACPRecording(.grok, MakerStart(folder: "/p", conversation: "s1"))
        one.talk.begin(one.now)
        one.keep([])
        one.hear(["id": 1, "result": ["agentCapabilities": resumes]])
        try one.reply(to: "session/resume")
        try one.reply(to: "session/set_mode")
        one.keep(one.talk.set(mode: "auto", now: one.now))
        try one.reply(to: "session/close")
        try one.refuse("session/resume", -32603, "busy")
        #expect(!one.methods().contains("session/new"))
        guard case .closed(problem: "Grok Build couldn't start a conversation. It says: Busy")? = one.chat.events.last else { Issue.record("\(one.chat.events)"); return }
    }

    // MARK: Anything at all

    private struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 { state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407; return state ^ (state >> 29) }
    }

    /// Changes something in a message: a value of another kind, one that's missing, or half a text.
    private func bent(_ value: Any, _ dice: inout Dice, _ odds: Int) -> Any {
        if Int.random(in: 0..<odds, using: &dice) == 0 { return [NSNull(), 7, "", "completed", [Any](), ACPObject(), [["type": "text"]], true].randomElement(using: &dice)! }
        if let object = value as? ACPObject {
            var out = object
            for key in object.keys.sorted() { if Int.random(in: 0..<(odds * 3), using: &dice) == 0 { out[key] = nil } else { out[key] = bent(object[key]!, &dice, odds) } }
            return out
        }
        if let list = value as? [Any] { return list.map { bent($0, &dice, odds) } }
        if let text = value as? String, Int.random(in: 0..<odds, using: &dice) == 0 { return String(text.prefix(text.count / 2)) }
        return value
    }

    /// Real sessions with messages lost, doubled, swapped and bent, and a person who does things at the wrong
    /// moment. Nothing breaks, and in the end nothing runs, waits or is half written.
    @Test(arguments: ["grok-work", "agy-work", "grok-replay", "agy-replay"]) func whateverComesItEndsWell(_ name: String) throws {
        let lines = try ACPRecording.lines(name).filter { !$0.out }.map(\.message), dialect = name.hasPrefix("grok") ? ACPDialect.grok : .antigravity
        for seed in 1...150 {
            var dice = Dice(state: UInt64(seed))
            let one = ACPRecording(dialect, MakerStart(folder: "/Users/sam/shop", conversation: name.hasSuffix("replay") ? "00000001-0000-4000-8000-000000000000" : nil, mode: "plan"))
            one.talk.begin(one.now)
            one.keep([])
            var all = lines, asked: [String: Int] = [:]
            for _ in 0..<(seed % 6) { all.swapAt(.random(in: 0..<all.count, using: &dice), .random(in: 0..<all.count, using: &dice)) }
            for message in all {
                let luck = Int.random(in: 0..<60, using: &dice)
                if luck == 0 { continue }
                for heard in [seed % 3 == 0 ? message : bent(message, &dice, 400) as? ACPObject ?? message] + (luck == 1 ? [message] : []) {
                    if one.talk.phase != .over, heard["method"] is String, let id = heard["id"], !(id is NSNull) { asked["\(id)", default: 0] += 1 }
                    one.hear(heard)
                }
                switch Int.random(in: 0..<40, using: &dice) {
                case 0, 1, 2: _ = one.say("Go on \(seed)")
                case 3: one.keep(one.talk.interrupt(one.now))
                case 4: one.keep(one.talk.set(mode: dialect.modes.randomElement(using: &dice)!.id, now: one.now))
                case 5: one.keep(one.talk.set(model: "pretend-two", effort: "low", now: one.now))
                case 6, 7, 8: if let question = one.chat.asked.first { one.keep(one.talk.answer(question.id, [.cancel, .option(question.options.first?.id ?? "x"), .parts(["0": ["?"], "plan": ["go"]])].randomElement(using: &dice)!, now: one.now)) }
                case 9: one.now += 12
                default: break
                }
                if let due = one.talk.wakeAt, due <= one.now { one.keep(one.talk.wake(one.now)); #expect(one.talk.wakeAt.map { $0 > one.now } ?? true, "it asks to be woken for what's past") }
            }
            one.keep(one.talk.over(problem: seed % 2 == 0 ? nil : "It stopped.", one.now))
            let chat = one.chat, began = chat.events.filter { $0 == .began }.count
            #expect(chat.calls.allSatisfy { $0.state != .running } && chat.asked.isEmpty && chat.writing.isEmpty && !one.talk.isWorking, "seed \(seed)")
            #expect(chat.ends.count >= began && Set(chat.items.map(\.id)).count == chat.items.count, "seed \(seed)")
            // Every question got one answer, and no more.
            let answered = one.sent.filter { $0["method"] == nil }.reduce(into: [String: Int]()) { $0["\($1["id"] ?? "")", default: 0] += 1 }
            #expect(answered == asked, "seed \(seed)")
        }
    }
}
