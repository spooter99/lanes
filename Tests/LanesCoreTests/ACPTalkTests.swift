import Foundation
import ImageIO
import Testing
@testable import LanesCore

@Suite("Agents over ACP: what's said and in which order") struct ACPTalkTests {
    private let resumes: ACPObject = ["loadSession": true, "sessionCapabilities": ["resume": ACPObject()]]
    private let choices: ACPObject = ["configOptions": [
        ["id": "model", "category": "model", "type": "select", "currentValue": "a", "options": [["group": "g", "name": "Best", "options": [["value": "a", "name": "A"], ["value": "b", "name": "B"]]]]],
        ["id": "thinking", "category": "thought_level", "type": "select", "currentValue": "low", "options": [["value": "high", "name": "High"], ["value": "low", "name": "Low"]]],
        ["id": "mode", "category": "mode", "type": "select", "currentValue": "default", "options": [["value": "default", "name": "Default"], ["value": "plan", "name": "Plan"], ["value": "strange", "name": "Strange", "description": "Who knows"]]],
    ]]
    private func permission(_ id: Any, _ call: ACPObject, session: String = "s1") -> ACPObject {
        ["jsonrpc": "2.0", "id": id, "method": "session/request_permission", "params": ["sessionId": session, "toolCall": call, "options": [
            ["optionId": "yes", "name": "allow once", "kind": "allow_once"], ["optionId": "always", "name": "Always allow npm", "kind": "allow_always"], ["optionId": "no", "name": "Deny", "kind": "reject_once"],
        ]]]
    }
    private let test: ACPObject = ["toolCallId": "t1", "title": "npm test", "kind": "execute", "status": "pending", "rawInput": ["command": "npm test", "description": "Run the tests"]]

    // MARK: Opening

    @Test func theChoicesAreMadeBeforeAnythingIsSaid() throws {
        let one = ACPRecording(.antigravity, MakerStart(folder: "/p", model: "b", effort: "high", mode: "plan"))
        one.talk.begin(one.now)
        one.keep([])
        let hello = try #require(one.sent.first?.object("params"))
        #expect(hello.object("clientCapabilities")?.flag("terminal") == false && hello.object("clientCapabilities")?.object("elicitation")?["url"] == nil)
        one.hear(["id": 1, "result": ["protocolVersion": 1]])
        one.hear(["id": 2, "result": ["sessionId": "s1"].merging(choices) { $1 }])
        #expect(one.methods().last == "session/set_config_option" && one.chat.started.isEmpty)
        #expect(one.sent.last?.object("params")?.text("value") == "b")
        // The answer has the choices as they are then: this model thinks harder by itself.
        var after = choices.objects("configOptions")
        after[0]["currentValue"] = "b"
        one.hear(["id": 3, "result": ["configOptions": after]])
        #expect(one.sent.last?.object("params")?.text("configId") == "thinking")
        after[1]["currentValue"] = "high"
        one.hear(["id": 4, "result": ["configOptions": after]])
        after[2]["currentValue"] = "plan"
        one.hear(["id": 5, "result": ["configOptions": after]])
        #expect(one.chat.started == ["s1"] && one.talk.phase == .ready)
        #expect(one.chat.models?.current == "b" && one.chat.models?.effort == "high" && one.chat.models?.list.map(\.name) == ["A", "B"])
        #expect(one.chat.models?.list[1].efforts.map(\.id) == ["low", "high"])
        #expect(one.chat.modes?.current == "plan" && one.chat.modes?.list.map(\.kind) == [.ask, .plan, .other])
    }

    @Test func aModelThatIsGoneIsLeftOut() {
        let one = ACPRecording.open(.antigravity, MakerStart(folder: "/p", model: "old", effort: "xhigh", mode: "gone"), new: choices)
        #expect(one.methods() == ["initialize", "session/new"] && one.chat.started == ["s1"] && one.chat.models?.current == "a")
    }

    @Test func carryingOnDoesNotSayItAllAgain() throws {
        let one = ACPRecording(.antigravity, MakerStart(folder: "/p", conversation: "old"))
        one.talk.begin(one.now)
        one.keep([])
        one.hear(["id": 1, "result": ["agentCapabilities": resumes]])
        #expect(one.methods().last == "session/resume" && one.sent.last?.object("params")?.text("sessionId") == "old")
        try one.reply(to: "session/resume")
        #expect(one.chat.started == ["old"] && one.chat.items.isEmpty && one.chat.notices.isEmpty)
    }

    @Test func aConversationThatIsGoneStartsANewOneAndSaysSo() throws {
        let one = ACPRecording(.antigravity, MakerStart(folder: "/p", conversation: "old"))
        one.talk.begin(one.now)
        one.keep([])
        one.hear(["id": 1, "result": ["agentCapabilities": resumes]])
        try one.refuse("session/resume", -32603, "Failed to read session old; retry, or load it with session/load")
        try one.refuse("session/load", -32002, "Session not found: old")
        #expect(one.methods() == ["initialize", "session/resume", "session/load", "session/new"])
        try one.reply(to: "session/new", ["sessionId": "s2"])
        #expect(one.chat.started == ["s2"] && one.chat.notices == ["Gemini couldn't find its part of this conversation, so it starts afresh."])
        #expect(one.say("Hello"))
        #expect(one.sent.last?.object("params")?.text("sessionId") == "s2")
    }

    @Test func aSignInItHasIsUsedQuietlyAndNoOther() throws {
        func grok(_ known: Any) -> ACPRecording {
            let one = ACPRecording(.grok)
            one.talk.begin(one.now)
            one.keep([])
            one.hear(["id": 1, "result": ["_meta": ["defaultAuthMethodId": known]]])
            one.hear(["id": 2, "error": ["code": -32000, "message": "Authentication required"]])
            return one
        }
        let one = grok("cached_token")
        #expect(one.methods().last == "authenticate" && one.chat.events.isEmpty)
        try one.reply(to: "authenticate")
        #expect(one.methods().last == "session/new")
        try one.refuse("session/new", -32000)
        #expect(one.chat.events == [.signInNeeded])
        // One that would open a browser is the person's to start.
        #expect(grok("grok.com").chat.events == [.signInNeeded] && grok(NSNull()).methods() == ["initialize", "session/new"])
    }

    @Test func oneThatNeverAnswersIsGivenUp() {
        let one = ACPRecording(.grok)
        one.talk.begin(one.now)
        one.keep([])
        one.now += 91
        one.keep(one.talk.wake(one.now))
        #expect(one.chat.events == [.closed(problem: "Grok Build didn't answer.")])
    }

    @Test func whatLanesGivesItGoesInItsOwnWay() throws {
        let start = MakerStart(folder: "/p", mode: "auto", instructions: "Be brief.", folders: ["/other"], tools: [MakerTools(name: "lanes", command: "/bin/tool", arguments: ["x"], environment: ["A": "1"])])
        let grok = try #require(ACPRecording.open(.grok, start).sent[1].object("params"))
        #expect(grok.object("_meta")?.flag("autoMode") == true && grok.object("_meta")?.text("rules") == "Be brief.\n\nYou may also work in these folders:\n/other")
        let tool = try #require(grok.objects("mcpServers").first)
        #expect(tool.text("command") == "/bin/tool" && tool.objects("env").first?.text("value") == "1" && tool["args"] as? [String] == ["x"])
        let google = try #require(ACPRecording.open(.antigravity, start, can: ["sessionCapabilities": ["additionalDirectories": ACPObject()]]).sent[1].object("params"))
        #expect(google["additionalDirectories"] as? [String] == ["/other"] && google.object("_meta")?.object("antigravity")?.object("systemPrompt")?.text("append") == "Be brief.")
    }

    // MARK: Whether a folder is trusted

    private func untrusted(_ conversation: String? = nil) -> ACPRecording {
        let one = ACPRecording(.grok, MakerStart(folder: "/p", conversation: conversation))
        one.talk.begin(one.now)
        one.keep([])
        one.hear(["id": 1, "result": ["agentCapabilities": resumes]])
        one.hear(["id": 2, "result": ["sessionId": conversation ?? "s1"]])
        one.hear(["id": 0, "method": "_x.ai/folder_trust/request", "params": ["sessionId": conversation ?? "s1", "workspace": "/p", "configKinds": ["instructions"]]])
        one.now += 1
        one.keep(one.talk.wake(one.now))
        return one
    }

    @Test func trustingAFolderComesBeforeTheFirstMessage() throws {
        let one = untrusted()
        let question = try #require(one.chat.asked.first)
        #expect(question.kind == .access && question.detail == "/p" && one.chat.started == ["s1"])
        #expect(one.say("Fix it") && !one.methods().contains("session/prompt"))
        one.keep(one.talk.answer(question.id, .option("trust"), now: one.now))
        // The instructions count from the next conversation on, so the empty one makes way for another.
        #expect(one.sent.dropLast().last?.object("result")?.text("outcome") == "trust" && one.methods().last == "session/new")
        try one.reply(to: "session/new", ["sessionId": "s2"])
        one.now += 1
        one.keep(one.talk.wake(one.now))
        #expect(one.chat.started == ["s1", "s2"] && one.methods().last == "session/prompt" && one.sent.last?.object("params")?.text("sessionId") == "s2")
        #expect(one.chat.notices.isEmpty && one.chat.events.last == .began)
    }

    @Test func notTrustingItGoesOnAsItIs() throws {
        let one = untrusted()
        #expect(one.say("Fix it"))
        one.keep(one.talk.answer(try #require(one.chat.asked.first).id, .option("no"), now: one.now))
        #expect(one.sent.dropLast().last?.object("result")?.text("outcome") == "cancelled" && one.methods().last == "session/prompt")
        // Stopped before it's answered: nothing was sent, and nothing waits.
        let other = untrusted()
        #expect(other.say("Fix it"))
        other.keep(other.talk.interrupt(other.now))
        #expect(other.chat.ends == [.interrupted] && other.chat.asked.isEmpty && !other.methods().contains("session/prompt") && !other.talk.isWorking)
        // One that carries on was asked at its start.
        #expect(untrusted("old").chat.asked.isEmpty)
    }

    // MARK: Turns

    @Test func aMessageWaitsUnlessTheAgentTakesItNow() throws {
        let grok = ACPRecording.open(.grok)
        #expect(grok.say("One") && !grok.say("Two") && grok.methods().filter { $0 == "session/prompt" }.count == 1)
        let google = ACPRecording.open(.antigravity)
        #expect(google.say("One") && google.say("Two"))
        google.hear(["id": 3, "result": ["stopReason": "end_turn"]])
        #expect(google.chat.ends.isEmpty)
        google.hear(["id": 4, "result": ["stopReason": "end_turn"]])
        #expect(google.chat.ends == [.done] && google.chat.events.filter { $0 == .began }.count == 1)
    }

    @Test func stoppingAnswersWhatWaits() throws {
        let one = ACPRecording.open(.antigravity)
        #expect(one.say("Go"))
        one.hear(permission("front:7", test))
        #expect(one.chat.asked.count == 1)
        one.keep(one.talk.interrupt(one.now))
        #expect(one.methods().last == "session/cancel")
        let answer = try #require(one.sent.last { $0.text("id") == "front:7" })
        #expect(answer.object("result")?.object("outcome")?.text("outcome") == "cancelled" && one.chat.asked.isEmpty)
        // What it says about being stopped isn't an error.
        try one.refuse("session/prompt", -32603, "context canceled")
        #expect(one.chat.ends == [.interrupted] && one.chat.calls.first?.state == .failed)
        #expect(one.say("Again"))
    }

    @Test func oneThatDoesNotStopIsLeftToItself() throws {
        let one = ACPRecording.open(.antigravity)
        #expect(one.say("Go"))
        one.keep(one.talk.interrupt(one.now))
        one.now += 11
        one.keep(one.talk.wake(one.now))
        #expect(one.chat.ends == [.interrupted])
        // Its late answer changes nothing.
        try one.reply(to: "session/prompt", ["stopReason": "end_turn"])
        #expect(one.chat.ends == [.interrupted] && one.say("Again"))
    }

    @Test func endingsInPlainWords() throws {
        func end(_ dialect: ACPDialect = .grok, _ result: ACPObject? = nil, _ error: ACPObject? = nil) -> [MakerEvent] {
            let one = ACPRecording.open(dialect)
            _ = one.say("Go")
            one.chat.events = []
            one.hear(["id": 3].merging(error.map { ["error": $0] } ?? ["result": result ?? [:]]) { $1 })
            return one.chat.events
        }
        #expect(end(.grok, ["stopReason": "end_turn"]) == [.ended(.done)] && end(.grok, ["stopReason": "something_new"]) == [.ended(.done)])
        #expect(end(.grok, ["stopReason": "refusal"]) == [.ended(.failed("Grok won't help with this one."))])
        #expect(end(.grok, ["stopReason": "max_tokens"]) == [.ended(.failed("Grok reached the most it can say at once. Ask it to go on."))])
        // As the real program words them.
        #expect(end(.grok, nil, ["code": -32003, "message": "Rate limited", "data": "API error (status 429 Too Many Requests): rate_limit_exceeded: You have reached your usage limit. It resets at 5pm."])
            == [.ended(.limit("You have reached your usage limit. It resets at 5pm.", resetsAt: nil))])
        #expect(end(.grok, nil, ["code": -32603, "message": "Internal error", "data": ["message": "API error (status 402 Payment Required): insufficient_credits: You have run out of credits", "http_status": 402]])
            == [.ended(.limit("You have run out of credits", resetsAt: nil))])
        #expect(end(.grok, nil, ["code": -32603, "message": "Internal error", "data": ["message": "API error (status 400 Bad Request): invalid_request: Bad request of some kind", "http_status": 400]])
            == [.ended(.failed("Bad request of some kind"))])
        #expect(end(.grok, nil, ["code": -32603, "message": "Internal error"]) == [.ended(.failed("Grok Build ran into a problem and stopped."))])
        #expect(end(.grok, nil, ["code": -32603, "message": "Internal error", "data": ["message": "Unauthorized (401) from https://x: Invalid API key\n\n  Model: a", "http_status": 401]])
            == [.ended(.failed("Grok Build needs you to sign in again.")), .signInNeeded])
    }

    @Test func aProgramThatDiesInTheMiddle() {
        let one = ACPRecording.open(.grok)
        #expect(one.say("Go"))
        one.update(["sessionUpdate": "tool_call"].merging(test) { $1 })
        one.update(["sessionUpdate": "agent_message_chunk", "content": ["type": "text", "text": "Half a sen"]])
        one.keep(one.talk.over(problem: "Grok Build stopped.", one.now))
        #expect(one.chat.texts == ["Half a sen"] && one.chat.calls.first?.state == .failed)
        #expect(one.chat.events.suffix(2) == [.ended(.failed("Grok Build stopped.")), .closed(problem: "Grok Build stopped.")])
        #expect(!one.say("Anyone?"))
        // Closed by Lanes between two turns: nothing went wrong.
        let quiet = ACPRecording.open(.grok)
        quiet.keep(quiet.talk.over(problem: nil, quiet.now))
        #expect(quiet.chat.events.last == .closed(problem: nil) && quiet.chat.ends.isEmpty)
    }

    // MARK: Questions

    @Test func aPermissionHasTheAgentsOwnAnswers() throws {
        let one = ACPRecording.open(.antigravity)
        #expect(one.say("Go"))
        one.hear(permission(9, test))
        let question = try #require(one.chat.asked.first)
        #expect(question.kind == .command && question.title == "Run this command?" && question.detail == "npm test" && question.reason == "Run the tests" && question.folder == "/p")
        #expect(question.options.map(\.name) == ["Allow once", "Always allow npm", "Deny"] && question.options.map(\.kind) == [.allowOnce, .allowAlways, .rejectOnce])
        #expect(try one.chat.call("Run the tests").state == .running)
        one.keep(one.talk.answer(question.id, .option("always"), now: one.now))
        #expect(one.sent.last?.object("result")?.object("outcome")?.text("optionId") == "always" && one.sent.last?.whole("id") == 9)
        #expect(one.chat.events.last == .settled(question: question.id))
        // Said no: the step says so.
        one.hear(permission(10, test))
        one.keep(one.talk.answer(try #require(one.chat.asked.first).id, .option("no"), now: one.now))
        #expect(one.chat.calls.first?.state == .failed && one.chat.calls.first?.output == "You said no.")
        // Dismissed is a no too.
        one.hear(permission(11, test))
        one.keep(one.talk.answer(try #require(one.chat.asked.first).id, .cancel, now: one.now))
        #expect(one.sent.last?.object("result")?.object("outcome")?.text("optionId") == "no")
        // Some agents end the turn there. Nobody stopped it.
        try one.reply(to: "session/prompt", ["stopReason": "cancelled"])
        #expect(one.chat.ends == [.done])
    }

    @Test func aChangeIsShownBeforeItsMade() throws {
        let one = ACPRecording.open(.antigravity)
        #expect(one.say("Go"))
        one.hear(permission(9, ["toolCallId": "e", "kind": "edit", "title": "File a.txt", "content": [["type": "diff", "path": "/p/a.txt", "oldText": "one\ntwo\n", "newText": "one\n2\n"]]]))
        let question = try #require(one.chat.asked.first)
        #expect(question.kind == .change && question.title == "Change a.txt?" && question.changes.first?.lines.map(\.text) == ["one", "two", "2"])
    }

    @Test func whatLanesDoesNotKnowGetsAnAnswer() {
        let one = ACPRecording.open(.grok)
        for (id, method) in ["terminal/create", "fs/read_text_file", "_x.ai/something_new", "elicitation/create"].enumerated() { one.hear(["id": id + 50, "method": method, "params": ["sessionId": "s1", "mode": "url"]]) }
        #expect(one.sent.suffix(4).map { $0.object("error")?.whole("code") } == [-32601, -32601, -32601, -32601] && one.sent.last?.whole("id") == 53)
        one.hear(["method": "_x.ai/fs_notify", "params": ["a": 1]])
        one.update(["sessionUpdate": "from_the_future", "content": 5])
        one.hear(["id": 999, "result": ACPObject()])
        #expect(one.chat.asked.isEmpty && one.chat.items.isEmpty)
    }

    @Test func whereItMayOnlyLookNobodyIsAsked() throws {
        let start = MakerStart(folder: "/p", mode: "always-approve", onlyLooks: true)
        let one = ACPRecording.open(.grok, start)
        let meta = try #require(one.sent[1].object("params")?.object("_meta"))
        #expect(one.chat.modes?.current == "default" && meta.flag("yoloMode") == false && (meta.object("agentProfile")?["tools"] as? [String])?.contains("write") == false)
        #expect(one.sent[0].object("params")?.object("clientCapabilities")?["_meta"] == nil)
        #expect(one.say("Look"))
        one.hear(permission(9, test))
        #expect(one.chat.asked.isEmpty && one.sent.last?.object("result")?.object("outcome")?.text("optionId") == "no")
        #expect(one.chat.calls.first?.state == .failed && one.chat.calls.first?.output == "It may only look here.")
    }

    @Test func aPlanIsAgreedOrSentBackWithWords() throws {
        func answer(_ said: [String]) throws -> (ACPObject, ACPRecording) {
            let one = ACPRecording.open(.grok)
            _ = one.say("Plan it")
            one.update(["sessionUpdate": "tool_call", "toolCallId": "p", "title": "exit_plan_mode", "rawInput": ACPObject(), "_meta": ["x.ai/tool": ["name": "exit_plan_mode"]]])
            one.hear(["id": 3, "method": "_x.ai/exit_plan_mode", "params": ["sessionId": "s1", "toolCallId": "p", "planContent": "# The plan\n1. Round once"]])
            #expect(one.chat.calls.last?.kind == .plan && one.chat.calls.last?.detail == "# The plan\n1. Round once")
            let question = try #require(one.chat.asked.first)
            #expect(question.parts.first?.takesWords == true)
            one.keep(one.talk.answer(question.id, .parts(["plan": said]), now: one.now))
            return (try #require(one.sent.last?.object("result")), one)
        }
        #expect(try answer(["Go ahead"]).0.text("outcome") == "approved" && answer(["Keep planning"]).0.text("outcome") == "cancelled")
        let (shorter, _) = try answer(["Shorter, please"])
        #expect(shorter.text("outcome") == "rejected" && shorter.text("feedback") == "Shorter, please")
        // It calls that a step well done. The chat says it wasn't agreed, and keeps the plan.
        let sentBack = try answer(["Shorter, please"]).1
        sentBack.update(["sessionUpdate": "tool_call_update", "toolCallId": "p", "status": "completed", "content": [["type": "content", "content": ["type": "text", "text": "The user wants to revise the plan."]]]])
        #expect(sentBack.chat.calls.last?.state == .failed && sentBack.chat.calls.last?.detail.hasPrefix("# The plan") == true)
        let agreed = try answer(["Go ahead"]).1
        agreed.update(["sessionUpdate": "tool_call_update", "toolCallId": "p", "status": "completed"])
        #expect(agreed.chat.calls.last?.state == .done)
    }

    @Test func formsOfEverySort() throws {
        let one = ACPRecording.open(.antigravity)
        _ = one.say("Go")
        one.hear(["id": "f", "method": "elicitation/create", "params": ["sessionId": "s1", "mode": "form", "message": "Two things", "requestedSchema": ["type": "object", "properties": [
            "a": ["type": "string", "title": "Which?", "enum": ["red", "blue"]], "a_other": ["type": "string", "title": "Other"], "b": ["type": "boolean", "title": "Sure?"],
            "c": ["type": "integer", "title": "How many?"], "d": ["type": "array", "title": "Where?", "items": ["type": "string", "enum": ["x", "y"]]], "e": ["type": "string", "description": "A name"],
        ]]]])
        let question = try #require(one.chat.asked.first)
        #expect(question.kind == .choice && question.parts.map(\.id) == ["a", "b", "c", "d", "e"] && question.parts.map(\.takesWords) == [true, false, true, false, true] && question.parts[3].several)
        one.keep(one.talk.answer(question.id, .parts(["a": ["green"], "b": ["Yes"], "c": ["12"], "d": ["x", "y"], "e": ["Sam"]]), now: one.now))
        let content = try #require(one.sent.last?.object("result")?.object("content"))
        #expect(content.text("a_other") == "green" && content["a"] == nil && content["b"] as? Bool == true && content.whole("c") == 12 && content["d"] as? [String] == ["x", "y"] && content.text("e") == "Sam")
    }

    // MARK: Changing things on the way

    @Test func aModeThatOnlyComesWithOpeningOpensItAgain() throws {
        let one = ACPRecording.open(.grok, can: resumes)
        #expect(one.say("Go"))
        one.keep(one.talk.set(mode: "always-approve", now: one.now))
        // Not under a turn.
        #expect(!one.methods().contains("session/close"))
        try one.reply(to: "session/prompt", ["stopReason": "end_turn"])
        #expect(one.methods().last == "session/close")
        // A message goes once that's done.
        #expect(one.say("Now") && one.methods().last == "session/close")
        try one.reply(to: "session/close")
        #expect(one.methods().last == "session/resume" && one.sent.last?.object("params")?.object("_meta")?.flag("yoloMode") == true)
        try one.reply(to: "session/resume")
        // It can still be in another it was left in, and doesn't say so.
        #expect(one.methods().last == "session/set_mode" && one.sent.last?.object("params")?.text("modeId") == "default")
        try one.reply(to: "session/set_mode")
        #expect(one.chat.modes?.current == "always-approve" && one.chat.started == ["s1"] && one.methods().last == "session/prompt")
        try one.reply(to: "session/prompt", ["stopReason": "end_turn"])
        // And one it takes at any time.
        one.keep(one.talk.set(mode: "plan", now: one.now))
        try one.reply(to: "session/close")
        #expect(one.sent.last?.object("params")?.object("_meta")?["yoloMode"] as? Bool == false)
        try one.reply(to: "session/resume")
        #expect(one.methods().last == "session/set_mode" && one.sent.last?.object("params")?.text("modeId") == "plan")
        try one.reply(to: "session/set_mode")
        #expect(one.chat.modes?.current == "plan")
    }

    @Test func aChangeThatFailsSaysSoAndShowsWhatItIs() throws {
        let one = ACPRecording.open(.antigravity, new: choices)
        one.keep(one.talk.set(model: "b", effort: nil, now: one.now))
        try one.refuse("session/set_config_option", -32602, "not for your plan")
        #expect(one.chat.notices == ["Gemini couldn't switch to that model: Not for your plan"] && one.chat.models?.current == "a")
        #expect(one.say("Hello"))
    }

    @Test func olderAgentsHaveModelsAndModesOfTheirOwn() throws {
        let one = ACPRecording.open(.antigravity, new: [
            "models": ["currentModelId": "m1", "availableModels": [["modelId": "m1", "name": "One"], ["modelId": "m2", "name": "Two", "description": "Bigger"]]],
            "modes": ["currentModeId": "ask", "availableModes": [["id": "ask", "name": "Ask"], ["id": "yolo", "name": "Yolo"]]],
        ])
        #expect(one.chat.models?.list.map(\.name) == ["One", "Two"] && one.chat.models?.current == "m1" && one.chat.modes?.list.map(\.kind) == [.ask, .never])
        one.keep(one.talk.set(mode: "yolo", now: one.now))
        #expect(one.methods().last == "session/set_mode")
        one.update(["sessionUpdate": "current_mode_update", "currentModeId": "yolo"])
        try one.reply(to: "session/set_mode")
        #expect(one.chat.modes?.current == "yolo")
        one.keep(one.talk.set(model: "m2", effort: nil, now: one.now))
        #expect(one.methods().last == "session/set_model")
    }

    // MARK: The rest of what it can say

    @Test func wordsWithAndWithoutIds() {
        let one = ACPRecording.open(.grok)
        _ = one.say("Go")
        func words(_ text: String, _ id: String? = nil, _ kind: String = "agent_message_chunk") -> ACPObject {
            var update: ACPObject = ["sessionUpdate": kind, "content": ["type": "text", "text": text]]
            if let id { update["messageId"] = id }
            return update
        }
        one.update(words("\n\nHello "))
        one.update(words("there"))
        one.update(["sessionUpdate": "tool_call"].merging(test) { $1 })
        one.update(words("After."))
        one.update(words("A", "m1"))
        one.update(words("B", "m2"))
        one.update(words("same id, a thought", "m2", "agent_thought_chunk"))
        one.hear(["id": 3, "result": ["stopReason": "end_turn"]])
        #expect(one.chat.texts == ["Hello there", "After.", "A", "B"] && Set(one.chat.items.map(\.id)).count == one.chat.items.count)
        guard case .thinking? = one.chat.items.last?.body else { Issue.record("the thought is lost"); return }
        #expect(one.chat.events.contains(.doing("Thinking")) && one.chat.events.last == .ended(.done))
    }

    @Test func helpersThatTellWhatTheyDo() throws {
        let one = ACPRecording.open(.antigravity)
        _ = one.say("Go")
        one.update(["sessionUpdate": "subagent_update", "sessionId": "child", "title": "Test reader"])
        one.update(["sessionUpdate": "tool_call"].merging(test) { $1 }, session: "child")
        one.hear(permission(5, test, session: "child"))
        #expect(one.chat.asked.first?.reason == "Run the tests\nFor the agent it started: Test reader")
        one.update(["sessionUpdate": "agent_message_chunk", "content": ["type": "text", "text": "All green."]], session: "child")
        #expect(try one.chat.call("Agent: Test reader").state == .running && one.chat.call("Agent: Test reader").output == "Run the tests\n")
        one.update(["sessionUpdate": "subagent_update", "sessionId": "child", "state": ["state": "idle", "stopReason": "end_turn"]])
        let helper = try one.chat.call("Agent: Test reader")
        #expect(helper.state == .done && helper.output == "All green." && one.chat.items.count == 1 && one.chat.texts.isEmpty)
    }

    @Test func aHelperInTheBackgroundIsDoneWhenItIs() throws {
        let one = ACPRecording.open(.grok)
        _ = one.say("Go")
        one.update(["sessionUpdate": "tool_call", "toolCallId": "a", "title": "Count things", "rawInput": ["description": "Count things", "prompt": "Count them.", "run_in_background": true], "_meta": ["x.ai/tool": ["name": "spawn_subagent"]]])
        one.update(["sessionUpdate": "tool_call_update", "toolCallId": "a", "status": "completed", "content": [["type": "content", "content": ["type": "text", "text": "Subagent started in background.\nsubagent_id: child"]]]])
        func own(_ update: ACPObject) { one.hear(["method": "_x.ai/session_notification", "params": ["sessionId": "s1", "update": update]]) }
        own(["sessionUpdate": "subagent_spawned", "child_session_id": "child", "description": "Count things", "subagent_type": "explore"])
        one.hear(["id": 3, "result": ["stopReason": "end_turn"]])
        #expect(one.chat.ends == [.done] && one.chat.calls.count == 1 && one.chat.calls[0].state == .running && one.chat.calls[0].output.isEmpty && one.chat.calls[0].agent == "explore")
        own(["sessionUpdate": "subagent_finished", "child_session_id": "child", "status": "completed", "duration_ms": 4_200, "tokens_used": 900, "tool_calls": 2, "output": "Three."])
        #expect(one.chat.calls[0].state == .done && one.chat.calls[0].output == "Three." && one.chat.calls[0].spent == Spent(seconds: 4, tokens: 900, steps: 2))
    }

    @Test func aHelpersRoomIsItsOwn() {
        let one = ACPRecording.open(.grok)
        _ = one.say("Go")
        one.hear(["method": "_x.ai/session_notification", "params": ["sessionId": "s1", "update": ["sessionUpdate": "subagent_spawned", "child_session_id": "child", "description": "Look"]]])
        let words: ACPObject = ["sessionUpdate": "agent_message_chunk", "content": ["type": "text", "text": "x"]]
        one.hear(["method": "session/update", "params": ["sessionId": "s1", "update": words, "_meta": ["totalTokens": 500]]])
        one.hear(["method": "session/update", "params": ["sessionId": "child", "update": words, "_meta": ["totalTokens": 90_000]]])
        #expect(one.chat.events.compactMap { if case .context(let used, _) = $0 { return used } else { return nil } } == [500])
    }

    /// Work it began by itself has an end too, also where the agent doesn't say so.
    @Test func whatItBeginsByItselfEnds() {
        let one = ACPRecording.open(.antigravity)
        one.update(["sessionUpdate": "agent_message_chunk", "content": ["type": "text", "text": "The build is done."]])
        #expect(one.chat.events.contains(.began) && one.talk.isWorking && !one.say("Wait"))
        one.now += 5
        one.keep(one.talk.wake(one.now))
        #expect(one.chat.ends == [.done] && one.chat.texts == ["The build is done."] && one.say("Now"))
    }

    @Test func noticesRoomPlansAndNames() {
        let one = ACPRecording.open(.antigravity)
        _ = one.say("Fix the rounding of totals")
        one.update(["sessionUpdate": "notice", "severity": "warning", "title": "A connection is down", "description": "It goes on without it."])
        one.update(["sessionUpdate": "compaction_update", "compactionId": "c", "status": "in_progress"])
        one.update(["sessionUpdate": "compaction_update", "compactionId": "c", "status": "completed"])
        one.update(["sessionUpdate": "plan_update", "plan": ["type": "markdown", "planId": "p", "content": "# Plan", "path": "/p/plan.md"]])
        one.update(["sessionUpdate": "plan_update", "plan": ["type": "items", "planId": "q", "entries": [["content": "One", "status": "completed"]]]])
        one.update(["sessionUpdate": "session_info_update", "title": "Fix the rounding"])
        one.update(["sessionUpdate": "session_info_update", "title": "Rounding"])
        #expect(one.chat.notices == ["A connection is down. It goes on without it."])
        #expect(one.chat.events.contains(.doing("Making room in the conversation")) && one.chat.items.contains { $0.body == .note(.summarised) })
        #expect(one.chat.calls.last?.kind == .plan && one.chat.events.contains(.todos([TodoItem(id: "0", text: "One", state: .done)])))
        #expect(one.chat.events.compactMap { if case .title(let title) = $0 { return title } else { return nil } } == ["Rounding"])
    }

    @Test func hugeOutputsAreCutShort() throws {
        let one = ACPRecording.open(.antigravity)
        _ = one.say("Go")
        let long = String(repeating: "0123456789\n", count: 40_000)
        one.update(["sessionUpdate": "tool_call"].merging(test) { $1 }.merging(["status": "completed", "content": [["type": "content", "content": ["type": "text", "text": long]]]]) { $1 })
        #expect(try one.chat.call("Run the tests").output.count < 30_000 && one.chat.call("Run the tests").output.contains("characters left out"))
    }
}

@Suite("Agents over ACP: the small parts") struct ACPPartsTests {
    @Test func aWholeFileShowsOnlyWhatChanged() {
        let old = (1...40).map { "line \($0)" }.joined(separator: "\n") + "\n"
        let new = old.replacingOccurrences(of: "line 5\n", with: "line five\n").replacingOccurrences(of: "line 30\n", with: "line 30\nline 30 and a half\n")
        let change = ACPDiff.change(path: "/a", old: old, new: new)
        #expect(change.added == 2 && change.removed == 1 && !change.isNew && change.lines.filter { $0.kind == .gap }.count == 1)
        #expect(change.lines.first == .init(.same, "line 2", 2) && change.lines.first { $0.kind == .removed } == .init(.removed, "line 5", 5))
        #expect(change.lines.contains(.init(.added, "line 30 and a half", 31)) && change.lines.last == .init(.same, "line 33", 34))
        #expect(ACPDiff.change(path: "/a", old: nil, new: "one\ntwo").lines == [.init(.added, "one", 1), .init(.added, "two", 2)])
        #expect(ACPDiff.change(path: "/a", old: "one\n", new: "").lines == [.init(.removed, "one", 1)])
        #expect(ACPDiff.change(path: "/a", old: "same\n", new: "same\n").lines.isEmpty)
        // Two huge files with nothing in common don't take for ever.
        let a = (0..<20_000).map { "a\($0)" }.joined(separator: "\n"), b = (0..<20_000).map { "b\($0)" }.joined(separator: "\n"), began = Date()
        #expect(ACPDiff.change(path: "/a", old: a, new: b).lines.count == 2_000 && Date().timeIntervalSince(began) < 3)
    }

    @Test func aPieceOfAFileFindsItsPlace() throws {
        let file = "first\nsecond\nthird one\nfourth\nfifth\nsixth\nseventh\n"
        let steps = ACPSteps(dialect: .grok, folder: "/p", files: ACPFiles(text: { $0 == "/p/a.txt" ? file : nil }, picture: { _ in nil }))
        func change(_ old: String, _ new: String, _ status: String = "pending") -> FileChange? {
            var step = ACPStep(item: "i", began: Date())
            step.take(["title": "Edit", "kind": "edit", "status": status, "content": [["type": "diff", "path": "a.txt", "oldText": old, "newText": new]]], .grok)
            return steps.call(step).call.change
        }
        let middle = try #require(change("one\nfourth", "two\nfourth"))
        #expect(middle.path == "/p/a.txt" && middle.lines.first { $0.kind == .removed } == .init(.removed, "third one", 3) && middle.lines.first { $0.kind == .added } == .init(.added, "third two", 3))
        #expect(middle.lines.first == .init(.same, "first", 1) && middle.lines.last == .init(.same, "sixth", 6))
        // After it's made, it's the new words that are in the file.
        #expect(change("was", "fifth", "completed")?.lines.first { $0.kind == .added }?.number == 5)
        // Not there, or there twice: the lines, without numbers.
        #expect(change("nowhere", "x")?.lines == [.init(.removed, "nowhere"), .init(.added, "x")] && change("i", "x")?.lines.first?.number == nil)
    }

    @Test func toolsOnlyTheirKindIsKnownOf() {
        let steps = ACPSteps(dialect: .antigravity, folder: "/p", files: .none)
        func call(_ update: ACPObject) -> ToolCall {
            var step = ACPStep(item: "i", began: Date())
            step.take(update, .antigravity)
            return steps.call(step).call
        }
        #expect(call(["title": "`ls -la`", "kind": "execute"]).detail == "ls -la")
        #expect(call(["title": "Read", "kind": "read", "locations": [["path": "src/a.ts"]]]).path == "/p/src/a.ts")
        #expect(call(["title": "x", "kind": "fetch", "rawInput": ["url": "https://www.example.com/a"]]).title == "Read www.example.com")
        #expect(call(["title": "x", "kind": "search", "rawInput": ["query": "total"]]).kind == .search)
        #expect(call(["title": "Delete", "kind": "delete", "locations": [["path": "/p/old.ts"]]]).title == "Deleted old.ts")
        #expect(call(["title": "Do a thing", "kind": "other"]).words == "Do a thing" && call(["name": "github__list_issues", "title": "x"]).server == "github")
        #expect(call(["title": "x", "kind": "invented"]).kind == .other)
    }

    @Test func waitsAreRead() {
        #expect(ACPProblem.wait("Please retry in 3h12m.") == 11_520 && ACPProblem.wait("retryDelay:90s") == 90 && ACPProblem.wait("It resets in 2 hours and 5 minutes") == 7_500)
        #expect(ACPProblem.wait("try again after 1 day") == 86_400 && ACPProblem.wait("It resets at 5pm") == nil && ACPProblem.wait("in 5 minutes") == nil)
    }

    @Test func whatAntigravitySaysAboutItself() throws {
        let models = ACPEngine.models("Fetching available models...\ngemini-4-neon-high\tGemini 4 Neon (High)\ngemini-4-neon-low\tGemini 4 Neon (Low)\ngemini-3.1-pro-low           Gemini 3.1 Pro (Low)\nplain-one  Plain One\n")
        #expect(models.map(\.id) == ["gemini-4-neon", "gemini-3.1-pro", "plain-one"] && models.map(\.name) == ["Gemini 4 Neon", "Gemini 3.1 Pro", "Plain One"])
        #expect(models[0].efforts.map(\.id) == ["low", "high"] && models[2].efforts.isEmpty)
        let limits = ACPEngine.limits(Data(#"{"quotas":[{"group":"Gemini models","limit":"Weekly","remaining_percentage":62.5,"reset_time":"2026-12-28T10:00:00Z"},{"group":"Other models","limit":"5-hour","remaining_fraction":1}]}"#.utf8))
        #expect(limits.map(\.name) == ["Gemini models, this week", "Other models, last 5 hours"] && limits.map(\.usedPercent) == [37.5, 0] && limits[0].resetsAt != nil)
        #expect(ACPEngine.limits(Data("no JSON".utf8)).isEmpty)
    }

    @Test func picturesAreSentAndOtherFilesNamed() throws {
        let place = TempDir("acp files")
        let small = place.path("small.png"), large = place.path("large.png")
        for (url, side) in [(small, 60), (large, 3_000)] {
            let context = try #require(CGContext(data: nil, width: side, height: side / 2, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            let out = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
            CGImageDestinationAddImage(out, try #require(context.makeImage()), nil)
            CGImageDestinationFinalize(out)
        }
        let bytes = try Data(contentsOf: small).base64EncodedString()
        let sent = try #require(ACPAttachment.block(small.path, pictures: true))
        #expect(sent.text("type") == "image" && sent.text("mimeType") == "image/png" && sent.text("data") == bytes)
        let shrunk = try #require(ACPAttachment.block(large.path, pictures: true)?.text("data").flatMap { Data(base64Encoded: $0) })
        let source = try #require(CGImageSourceCreateWithData(shrunk as CFData, nil)), size = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        #expect(size?[kCGImagePropertyPixelWidth] as? Int == 2_000)
        #expect(ACPAttachment.block(small.path, pictures: false)?.text("type") == "resource_link")
        let notes = try #require(ACPAttachment.block(place.write("my notes.txt", "hello").path, pictures: true))
        #expect(notes.text("uri")?.hasSuffix("my%20notes.txt") == true && notes.text("name") == "my notes.txt" && notes.text("mimeType") == "text/plain" && notes.whole("size") == 5)
    }
}
