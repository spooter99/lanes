import Foundation
import Testing
@testable import LanesCore

/// Records in the shape Claude Code 2.1.358 saved them in a real test session, with made-up words.
@Suite("Background tasks, to-dos, live text and modes")
struct ChatTasksTests {
    private func line(_ type: String, _ content: Any, _ extra: [String: Any] = [:], at second: Int = 0) -> String {
        var o: [String: Any] = ["type": type, "uuid": UUID().uuidString, "timestamp": String(format: "2026-12-25T12:36:%02d.907Z", second)]
        if type == "queue-operation" { o["operation"] = "enqueue"; o["content"] = content } else { o["message"] = ["role": type, "content": content] }
        o.merge(extra) { $1 }
        return String(decoding: try! JSONSerialization.data(withJSONObject: o, options: .sortedKeys), as: UTF8.self)
    }
    private func use(_ id: String, _ name: String, _ input: [String: Any], at second: Int = 0) -> String {
        line("assistant", [["type": "tool_use", "id": id, "name": name, "input": input]], at: second)
    }
    private func result(_ id: String, _ text: String, _ details: [String: Any]? = nil, failed: Bool = false, at second: Int = 0) -> String {
        line("user", [["type": "tool_result", "tool_use_id": id, "content": text, "is_error": failed]], details.map { ["toolUseResult": $0] } ?? [:], at: second)
    }
    private func read(_ lines: [String], ofHelper: Bool = false) -> ChatTranscript {
        let dir = TempDir("tasks")
        return ChatTranscript(ofHelper: ofHelper).updated(from: dir.write("c.jsonl", lines.joined(separator: "\n") + "\n"))
    }
    private func note(_ id: String, _ status: String, _ more: String = "") -> String {
        "<task-notification>\n<task-id>\(id)</task-id>\n<status>\(status)</status>\n<summary>x</summary>\(more)\n</task-notification>"
    }

    @Test func aCommandInTheBackgroundRunsUntilItsNote() throws {
        let start = [
            use("t1", "Bash", ["command": "npm run dev", "description": "Start the site", "run_in_background": true]),
            result("t1", "Command running in background with ID: b1. Output is being written to: /tmp/x/tasks/b1.output",
                   ["stdout": "", "stderr": "", "backgroundTaskId": "b1", "backgroundOutputPath": "/tmp/x/tasks/b1.output"], at: 10),
        ]
        let task = try #require(read(start).tasks.first)
        #expect(task.id == "b1" && task.kind == .command && task.title == "Start the site" && task.detail == "npm run dev")
        #expect(task.output == "/tmp/x/tasks/b1.output" && task.state == .running)
        let launch = try #require(task.started)
        #expect(task.isRunning(since: launch.addingTimeInterval(-60)))
        // Claude Code was started again since: it can't still be running.
        #expect(!task.isRunning(since: launch.addingTimeInterval(60)) && !task.isRunning(since: nil))
        if case .tool(let call)? = read(start).items.first?.body { #expect(call.task == "b1" && call.state == .done) } else { Issue.record("a step") }

        let queued = read(start + [line("queue-operation", note("b1", "completed"), at: 14)]).tasks[0]
        #expect(queued.state == .done && queued.ended?.timeIntervalSince(launch) == 4)
        let said = read(start + [line("user", note("b1", "failed"), at: 20)])
        #expect(said.tasks[0].state == .failed && said.items.count == 1, "the note itself isn't a message")
        #expect(read(start + [line("user", note("b1", "killed"))]).tasks[0].state == .stopped)
        // The path comes from the words when an older Claude Code gives no field for it.
        let older = read([start[0], result("t1", "Command running in background with ID: b1. Output is being written to: /tmp/x/tasks/b1.output", ["backgroundTaskId": "b1"])])
        #expect(older.tasks[0].output == "/tmp/x/tasks/b1.output")
    }

    @Test func helpersWorkflowsAndStopping() {
        let t = read([
            use("a", "Agent", ["description": "Check the copy", "prompt": "Read it all"]),
            result("a", "launched", ["isAsync": true, "status": "async_launched", "agentId": "ag1"]),
            use("w", "Workflow", ["script": "…"]),
            result("w", "launched", ["status": "async_launched", "taskId": "w1", "taskType": "local_workflow", "summary": "Two reviewers", "transcriptDir": "/tmp/w"]),
            use("m", "Monitor", ["description": "errors in the log", "command": "tail -f log"]),
            result("m", "started", ["taskId": "m1"]),
            line("user", "<task-notification>\n<task-id>m1</task-id>\n<event>one line</event>\n</task-notification>"),
            use("s", "TaskStop", ["task_id": "m1"]), result("s", "stopped"),
            line("user", note("ag1", "completed", "\n<result>All **good**</result>")),
        ])
        #expect(t.tasks.map(\.id) == ["ag1", "w1", "m1"])
        #expect(t.tasks.map(\.kind) == [.helper, .workflow, .watch])
        #expect(t.tasks.map(\.state) == [.done, .running, .stopped])
        #expect(t.tasks[0].title == "Check the copy" && t.tasks[0].answer == "All **good**")
        #expect(t.tasks[1].title == "Two reviewers" && t.tasks[1].folder == "/tmp/w")
    }

    @Test func aHelperThatAnsweredCanBeOpened() {
        let t = read([use("a", "Agent", ["description": "Check", "prompt": "p"]), result("a", "Fine", ["status": "completed", "agentId": "ag9"])])
        #expect(t.tasks.isEmpty)
        if case .tool(let call)? = t.items.first?.body { #expect(call.helper == "ag9") } else { Issue.record("a step") }
    }

    @Test func aHelpersOwnConversation() {
        let lines = [line("user", "Read it all", ["isSidechain": true]), line("assistant", [["type": "text", "text": "Read."]], ["isSidechain": true])]
        #expect(read(lines).items.isEmpty)
        #expect(read(lines, ofHelper: true).items.count == 2)
    }

    @Test func toDos() {
        let old = read([use("t", "TodoWrite", ["todos": [["content": "Write it", "status": "completed", "activeForm": "Writing it"], ["content": "Test it", "status": "in_progress", "activeForm": "Testing it"]]])])
        #expect(old.todos.map(\.state) == [.done, .doing] && old.todos[1].doing == "Testing it")

        var lines = [use("c1", "TaskCreate", ["subject": "Write it", "description": "d"]), result("c1", "Task #1 created successfully: Write it", ["task": ["id": "1", "subject": "Write it"]]),
                     use("c2", "TaskCreate", ["subject": "Test it", "activeForm": "Testing it"]), result("c2", "Task #2 created successfully: Test it"),
                     use("u1", "TaskUpdate", ["taskId": "1", "status": "completed"]), use("u2", "TaskUpdate", ["taskId": "2", "status": "in_progress"])]
        #expect(read(lines).todos == [TodoItem(id: "1", text: "Write it", state: .done), TodoItem(id: "2", text: "Test it", doing: "Testing it", state: .doing)])
        #expect(read(lines + [use("u3", "TaskUpdate", ["taskId": "2", "status": "deleted"])]).todos.count == 1)
        // The next list replaces one that's finished.
        lines += [use("u4", "TaskUpdate", ["taskId": "2", "status": "completed"]), use("c3", "TaskCreate", ["subject": "Ship it"]), result("c3", "Task #3 created successfully: Ship it")]
        #expect(read(lines).todos.map(\.text) == ["Ship it"])
    }

    @Test func theReplyUnderWay() throws {
        func piece(_ id: String, _ index: Int, _ delta: String, _ final: Bool = false) -> String {
            String(decoding: try! JSONSerialization.data(withJSONObject: ["message_id": id, "index": index, "delta": delta, "final": final, "hook_event_name": "MessageDisplay"]), as: UTF8.self) + "\n"
        }
        let one = try #require(LiveText.read(Data((piece("a", 0, "# The Sea\n\n") + piece("a", 2, "Third.", true) + piece("a", 1, "Second.\n\n")).utf8)))
        #expect(one == LiveText(id: "a", text: "# The Sea\n\nSecond.\n\nThird.", isFinal: true))
        let next = try #require(LiveText.read(Data((piece("a", 0, "Old") + piece("b", 0, "New **words**\n") + #"{"message_id":"b","ind"#).utf8)))
        #expect(next == LiveText(id: "b", text: "New **words**", isFinal: false), "the newest message, without the half-written piece")
        #expect(next.isSame(as: "New  **words**\n\nand more") && !next.isSame(as: "Other words"))
        #expect(LiveText.read(Data()) == nil)
    }

    @Test func wordsAppearWithTheirMarksClosed() {
        let text = "Press **Pay now** or run `npm test` and see [the page](https://a.b/c) done."
        #expect(LiveText.upTo(12, of: text) == "Press **Pay**")
        #expect(LiveText.upTo(30, of: text) == "Press **Pay now** or run `npm`")
        #expect(LiveText.upTo(50, of: text) == "Press **Pay now** or run `npm test` and see")
        #expect(LiveText.upTo(500, of: text) == text)
        #expect(LiveText.upTo(3, of: text) == "")
        #expect(LiveText.upTo(10, of: "- [ ] Buy milk now") == "- [ ] Buy")
        #expect(LiveText.upTo(22, of: "```js\nlet a = `x` + **b more\n```") == "```js\nlet a = `x` +")
        #expect(LiveText.pace(behind: 2, isFinal: true) >= 1 && LiveText.pace(behind: 900, isFinal: true) > LiveText.pace(behind: 900, isFinal: false))
    }

    /// Where drawing a few words is much work they come in larger steps, and just as fast.
    @Test func wordsThatAreMuchWorkComeInLargerSteps() {
        #expect(LiveText.rest(after: 0.005, isSaving: false) == LiveText.tick && LiveText.rest(after: 0.005, isSaving: true) == LiveText.tick * 2)
        #expect(LiveText.rest(after: 0.03, isSaving: false) == 0.15 && LiveText.rest(after: 2, isSaving: false) == 0.25)
        var small = 4_000, large = 4_000
        for _ in 0..<30 { small -= LiveText.pace(behind: small, isFinal: false) }
        for _ in 0..<10 { large -= LiveText.pace(behind: large, isFinal: false, after: LiveText.tick * 3) }
        #expect(abs(small - large) < 60 && small < 700)
    }

    @Test func theModeFromTheScreen() {
        #expect(PermissionMode.read(screen: ["❯ plan mode on is what I typed", "────", "  ⏵⏵ auto mode on (shift+tab to cycle)", ""]) == .auto)
        #expect(PermissionMode.read(screen: ["────", "  ⏸ manual mode on · ? for shortcuts"]) == .manual)
        #expect(PermissionMode.read(screen: ["────", "  ⏸ plan mode on (shift+tab to cycle)"]) == .plan)
        #expect(PermissionMode.read(screen: ["  ? for shortcuts"]) == .manual)
        #expect(PermissionMode.read(screen: [" Do you want to proceed?", " ❯ 1. Yes", "   2. No", " Esc to cancel"]) == nil)
        #expect(PermissionMode.read(screen: []) == nil)
    }

    @Test func aSiteOnThisMac() {
        #expect(LocalSite.first(in: "\u{1b}[32m  Local:\u{1b}[0m   http://localhost:\u{1b}[1m5173\u{1b}[22m/\n  Network: http://192.168.1.4:5173/")?.absoluteString == "http://localhost:5173/")
        #expect(LocalSite.first(in: "Serving HTTP on 0.0.0.0 port 8000 (http://0.0.0.0:8000/) ...")?.absoluteString == "http://localhost:8000/")
        #expect(LocalSite.first(in: "ready at http://127.0.0.1:3000.")?.absoluteString == "http://127.0.0.1:3000")
        #expect(LocalSite.first(in: "see https://example.com/localhost:3000") == nil && LocalSite.first(in: "http://localhost.evil.com/ http://localhost:3000x") == nil)
        #expect(!LocalSite.isLocal(URL(string: "http://localhost.evil.com:80/")!) && !LocalSite.isLocal(URL(string: "file:///localhost")!))
        #expect(!LocalSite.isLocal(URL(string: "http://localhost@evil.com/")!) && LocalSite.isLocal(URL(string: "http://shop.localhost:3000/a")!))
        #expect(LocalSite.name(URL(string: "http://localhost:5173/")!) == "localhost:5173" && LocalSite.name(URL(string: "http://localhost:5173/cart")!) == "localhost:5173/cart")
    }

    /// The real script, as Claude Code runs it.
    @Test func theScriptKeepsOnlyTheReplyUnderWay() throws {
        let dir = TempDir("live"), script = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Support/bin/lanes-live-text")
        func run(_ json: String, key: String? = "k") throws -> String {
            let process = Process(), input = Pipe(), output = Pipe()
            process.executableURL = script
            process.environment = ["PATH": "/usr/bin:/bin", "LANES_LIVE_DIR": dir.url.path].merging(key.map { ["LANES_SESSION_KEY": $0] } ?? [:]) { $1 }
            process.standardInput = input
            process.standardOutput = output
            try process.run()
            input.fileHandleForWriting.write(Data(json.utf8))
            try input.fileHandleForWriting.close()
            process.waitForEnd()
            #expect(process.terminationStatus == 0)
            return String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        }
        let file = dir.url.appendingPathComponent("k.jsonl")
        // Nothing is answered, or Claude Code would show that instead.
        #expect(try run(#"{"message_id":"a","index":0,"final":true,"delta":"Old"}"#) == "")
        _ = try run(#"{"message_id":"b","index":0,"final":false,"delta":"It's \"index\":0, 100% \\n fine\n"}"#)
        _ = try run(#"{"message_id":"b","index":1,"final":true,"delta":"شكراً"}"#)
        let live = try #require(LiveText.read(Data(contentsOf: file)))
        #expect(live == LiveText(id: "b", text: "It's \"index\":0, 100% \\n fine\nشكراً", isFinal: true))
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
        _ = try run("{}", key: nil)
    }

    @Test func aMenuIsToldFromThePrompt() {
        #expect(PermissionMode.menuIsOpen(screen: [" Select model", " ❯ 1. Opus", "   2. Sonnet", "", " Enter to confirm · Esc to exit", ""]))
        #expect(!PermissionMode.menuIsOpen(screen: ["❯ 1. first this", "  2. then that", "────", "❯ ", "────", "  ⏵⏵ auto mode on (shift+tab to cycle)"]))
        #expect(!PermissionMode.menuIsOpen(screen: ["✻ Working… (esc to interrupt)", "❯ ", ""]))
        #expect(!PermissionMode.menuIsOpen(screen: []))
    }
}
