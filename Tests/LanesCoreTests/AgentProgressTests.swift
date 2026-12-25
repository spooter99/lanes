import Foundation
import Testing
@testable import LanesCore

/// Rows and records in the shapes Claude Code 2.1.358 really draws and saves.
@Suite struct WorkingLineTests {
    private let prompt = [String(repeating: "─", count: 90), "❯\u{A0}", String(repeating: "─", count: 90), "  ⏵⏵ auto mode on (shift+tab to cycle) · esc to interrupt"]

    @Test func itsWordItsTokensAndWhatItsAt() throws {
        let line = try #require(WorkingLine.read(screen: ["⏺ Reading 2 files…", "", "✽ Herding… (4s · ↓ 497 tokens · thought for 1s)", ""] + prompt))
        #expect(line == WorkingLine(words: "Herding", tokens: "497", note: "thought for 1s"))
        #expect(WorkingLine.read(screen: ["· Philosophizing… (3m 2s · ↓ 12.4k tokens · thinking)"] + prompt)?.tokens == "12.4k")
        #expect(WorkingLine.read(screen: ["✶ Wandering… (0s · ↓ 28 tokens · thinking)", "  ⎿  Tip: Run /doctor (4s · 3 lines)"] + prompt) == WorkingLine(words: "Wandering", tokens: "28", note: "thinking"))
        #expect(WorkingLine.read(screen: ["✻ Sautéing…"] + prompt)?.words == "Sautéing")
    }

    @Test func howMuchACommandHasPrinted() {
        let rows = ["  Printing eight numbered lines · 5s", "  ⎿  $ for i in 1 2 3; do echo line $i; done (4s · 4 lines)", "     (ctrl+b to run in background)", "", "✽ Herding… (8s · ↓ 512 tokens)", ""]
        #expect(WorkingLine.read(screen: rows + prompt)?.lines == 4)
        #expect(WorkingLine.read(screen: ["  ⎿  $ make (1m 4s · 1 line)", "✽ Herding… (8s)"] + prompt)?.lines == 1)
    }

    @Test func whatItWaitsFor() {
        #expect(WorkingLine.read(screen: ["✻ Waiting for 2 background agents to finish", ""] + prompt) == WorkingLine(words: "Waiting for 2 agents", isWaiting: true))
        #expect(WorkingLine.read(screen: ["✻ Waiting for 1 dynamic workflow to finish", ""] + prompt)?.words == "Waiting for 1 workflow")
    }

    @Test func whatsSaidIsNotIt() {
        #expect(WorkingLine.read(screen: ["⏺ Done.", "✻ Sautéed for 1s · done 5:56 PM", ""] + prompt) == nil)
        #expect(WorkingLine.read(screen: ["  * item one… and more", "  · Waiting for the bus"] + prompt) == nil)
        #expect(WorkingLine.read(screen: []) == nil)
    }
}

@Suite struct AgentProgressTests {
    private func record(_ type: String, _ content: Any, at second: Int, tokens: Int? = nil, extra: [String: Any] = [:]) -> String {
        var message: [String: Any] = ["role": type, "content": content]
        if let tokens { message["usage"] = ["input_tokens": 2, "cache_read_input_tokens": tokens, "cache_creation_input_tokens": 100, "output_tokens": 8] }
        var o: [String: Any] = ["type": type, "uuid": UUID().uuidString, "isSidechain": true, "timestamp": String(format: "2026-12-25T16:31:%02d.000Z", second), "message": message]
        o.merge(extra) { $1 }
        return String(decoding: try! JSONSerialization.data(withJSONObject: o), as: UTF8.self) + "\n"
    }

    private func use(_ name: String, _ input: [String: Any]) -> [[String: Any]] { [["type": "tool_use", "id": "t", "name": name, "input": input]] }

    @Test func anAgentIsFollowedAsItGoes() throws {
        let dir = TempDir("agents")
        let first = record("user", "Look into it", at: 1, extra: ["brief": "asked"]) + record("assistant", use("Bash", ["command": "npm test", "description": "Run the tests"]), at: 3, tokens: 18_000)
        let file = dir.write("agent-a1.jsonl", first)
        var reader = AgentReader()
        reader.read(file.path)
        #expect(reader.progress.now == "Run the tests" && reader.progress.tokens == 18_110)
        // A line that's only half written waits for the rest.
        let next = record("user", [["type": "tool_result", "tool_use_id": "t", "content": "ok"]], at: 5), half = next.prefix(40)
        _ = dir.write("agent-a1.jsonl", first + half)
        reader.read(file.path)
        #expect(reader.progress.now == "Run the tests")
        _ = dir.write("agent-a1.jsonl", first + next + record("assistant", use("SubagentHandback", ["message": "All good"]), at: 9, tokens: 20_000))
        reader.read(file.path)
        #expect(reader.progress.now == "Reporting back" && reader.progress.tokens == 20_110)
        let started = try #require(reader.progress.started), last = try #require(reader.progress.last)
        #expect(last.timeIntervalSince(started) == 6)
    }

    @Test func aLongOnesEndIsReadFirst() {
        let dir = TempDir("agents"), long = String(repeating: "x", count: 300_000)
        let lines = (1...8).map { record("assistant", [["type": "text", "text": long]], at: $0, tokens: $0 * 1000) }.joined() + record("assistant", use("Read", ["file_path": "/p/cart.ts"]), at: 30, tokens: 9000)
        var reader = AgentReader()
        reader.read(dir.write("agent-a2.jsonl", lines).path)
        #expect(reader.progress.now == "Reading cart.ts" && reader.progress.tokens == 9110)
        reader.read("/nowhere/agent.jsonl")
        #expect(reader.progress.tokens == 9110)
    }

    @Test func tokensInShort() {
        #expect([0, 512, 1000, 18_430, 999_000, 1_770_433].map(AgentProgress.short) == ["0", "512", "1k", "18.4k", "999k", "1.8m"])
    }

    @Test func aWorkflowsPhasesAndAgents() throws {
        let dir = TempDir("flow"), run = "wf_1a2b"
        _ = dir.write("c/workflows/scripts/review-\(run).js", "export const meta = {\n  name: 'review',\n  phases: [{ title: 'Look', detail: 'title: x [1]' }, { title: \"Don't guess\" }],\n}\nphase('Look')\nconst x = [{ title: 'Not one' }]")
        let folder = "c/subagents/workflows/\(run)"
        _ = dir.write("\(folder)/agent-a1.jsonl", record("assistant", use("Read", ["file_path": "/p/a.ts"]), at: 2, tokens: 5000))
        _ = dir.write("\(folder)/agent-a2.jsonl", record("assistant", use("Grep", ["pattern": "x"]), at: 2, tokens: 7000))
        let begun = #"{"type":"launched","inputSha256":"e2"}"# + "\n" + #"{"type":"started","key":"k1","agentId":"a1","label":"files","phase":"Look"}"# + "\n" + #"{"type":"started","key":"k2","agentId":"a2","label":"sizes","phase":"Look"}"# + "\n"
        _ = dir.write("\(folder)/journal.jsonl", begun)
        var reader = WorkflowReader(folder: dir.url.appendingPathComponent(folder).path)
        reader.read()
        #expect(reader.progress.phases == ["Look", "Don't guess"])
        #expect(reader.progress.parts.map(\.agents.count) == [2, 0] && reader.progress.done == 0 && reader.progress.tokens == 12_220)
        #expect(reader.progress.agents[0].progress.now == "Reading a.ts")

        _ = dir.write("\(folder)/journal.jsonl", begun + #"{"type":"result","key":"k1","agentId":"a1","result":"ok"}"# + "\n" + #"{"type":"started","agentId":"../../x","label":"no"}"# + "\n")
        reader.read()
        #expect(reader.progress.done == 1 && reader.progress.agents.map(\.state) == [.done, .running])

        _ = dir.write("c/workflows/\(run).json", #"{"status":"completed","result":"Two files.","durationMs":8759,"totalTokens":77632,"workflowProgress":[{"type":"workflow_phase","title":"Look"},{"type":"workflow_agent","agentId":"a1","state":"done","durationMs":6125,"tokens":26448},{"type":"workflow_agent","agentId":"a2","state":"error","durationMs":900,"tokens":100}]}"#)
        reader.read()
        #expect(reader.progress.result == "Two files." && reader.progress.seconds == 9 && reader.progress.tokens == 77_632)
        #expect(reader.progress.agents.map(\.state) == [.done, .failed] && reader.progress.agents[0].seconds == 6)
    }

    @Test func whichAgentACallStarted() {
        let dir = TempDir("meta")
        _ = dir.write("agent-a9.meta.json", #"{"agentType":"Explore","description":"Look","toolUseId":"toolu_1"}"#)
        _ = dir.write("agent-b.meta.json", "{broken")
        #expect(AgentFiles.started(in: dir.url.path) == ["toolu_1": "a9"])
        #expect(AgentFiles.started(in: "/nowhere").isEmpty)
    }

    @Test func anAgentsPageHasItsTaskAndItsReport() throws {
        let dir = TempDir("page")
        let told = #"{"type":"attachment","uuid":"q","isSidechain":true,"attachment":{"type":"queued_command","prompt":"What you said to Claude","commandMode":"prompt"}}"# + "\n"
        let harness = "[Workflow harness — computed task] For the agent. The computed task text follows:\n  Sum up:\n  \n    - one"
        let file = dir.write("agent-a3.jsonl", told + record("user", harness, at: 1, extra: ["brief": "other"]) + record("assistant", use("Bash", ["command": "ls"]), at: 2)
            + record("assistant", use("SubagentHandback", ["message": "**Two** files."]), at: 3))
        let bodies = ChatTranscript(ofHelper: true).updated(from: file).items.map(\.body)
        #expect(bodies.first == .user(text: "Sum up:\n\n  - one", images: []))
        #expect(bodies.last == .text("**Two** files.") && bodies.count == 3)
    }

    @Test func whatEndingsSay() throws {
        let agent = "<task-notification>\n<task-id>a1</task-id>\n<status>completed</status>\n<result>This agent's report was delivered to you (its SubagentHandback call).</result>\n<usage><subagent_tokens>20322</subagent_tokens><tool_uses>2</tool_uses><duration_ms>10531</duration_ms></usage>\n</task-notification>"
        #expect(SideTask.endings(in: agent) == [.init(id: "a1", state: .done, answer: nil, spent: Spent(seconds: 11, tokens: 20_322, steps: 2))])
        func answer(_ result: String) -> String? { SideTask.endings(in: "<task-notification><task-id>w</task-id><status>completed</status><result>\(result)</result></task-notification>").first?.answer }
        #expect(answer(#""Files: \"a\", b.""#) == #"Files: "a", b."#)
        #expect(answer(#"{"ok":true,"openIssues":["a","b"],"summary":"All good"}"#) == "**Summary**: All good\n\n**Ok**: Yes\n\n**Open issues**\n\n- a\n- b")
        #expect(answer(#"[{"part":"chat"},{"part":"window"}]"#) == "**Part**: chat\n\n---\n\n**Part**: window")
        #expect(answer("[cut short") == "[cut short")
        #expect(answer("Plain words") == "Plain words")
    }

    @Test func aWorkflowIsAStepOfItsOwn() {
        let call = ToolWords.call("Workflow", ["script": "export const meta = {\n  name: 'look-and-check',\n  description: 'Two quick checks',\n  phases: [] }"])
        #expect(call.kind == .workflow && call.agent == "look-and-check" && call.words == "Two quick checks")
        #expect(ToolWords.call("Workflow", ["name": "nightly"]).agent == "nightly")
    }
}
