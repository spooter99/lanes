import Foundation
import Testing
@testable import LanesCore

/// The real programs at real work, each against a pretend model on this Mac with a made-up key and a home of
/// its own: no sign-in, no account, nothing on the internet. Only when asked for, with where they are:
/// `LANES_TEST_GROK=~/.grok/bin/grok LANES_TEST_AGY=~/.local/bin/agy make test`.
@Suite("Agents over ACP: the real programs", .serialized) struct ACPRealTests {
    private static func path(_ name: String) -> String? { ProcessInfo.processInfo.environment[name].map { ($0 as NSString).expandingTildeInPath } }
    static let grok = path("LANES_TEST_GROK"), agy = path("LANES_TEST_AGY")

    /// A place with a project and a home, and the pretend model.
    final class Stage {
        /// Not in the Mac's temporary folder: Antigravity doesn't ask before it writes there.
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(".build/acp-try/\(UUID().uuidString.prefix(8))")
        var project: String { root.path + "/shop" }
        let model = Process(), input = Pipe()
        var port = 0

        init() throws {
            for folder in ["shop/src", "home/.grok", "home/.gemini/antigravity-cli"] { try FileManager.default.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true) }
            try write("shop/src/cart.ts", "export function total(lines) {\n  let sum = 0\n  for (const line of lines) {\n    sum += Math.round(line.price)\n  }\n  return sum\n}\n")
            try write("plays.json", "{}")
            let output = Pipe()
            model.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            model.arguments = ["-I", URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/pretend-model.py").path, root.path + "/plays.json"]
            (model.standardInput, model.standardOutput) = (input, output)
            try model.run()
            try Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAACgAAAAeCAIAAADRv8uKAAAAK0lEQVR4nO3NMQ0AAAgDsLlEClpxgww4mvRvputExGKxWCwWi8VisVj8N158P786wYvBDwAAAABJRU5ErkJggg==")!.write(to: root.appendingPathComponent("a picture.png"))
            try write("some notes.txt", "Mind the tax.")
            port = try #require(Int(String(decoding: output.fileHandleForReading.availableData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)))
            try write("home/.grok/config.toml", """
            [cli]
            auto_update = false
            [models]
            default = "pretend"
            [model.pretend]
            model = "pretend-1"
            base_url = "http://127.0.0.1:\(port)/v1"
            name = "Pretend"
            api_key = "made-up"
            context_window = 100000
            max_retries = 1
            [model.second]
            model = "pretend-2"
            base_url = "http://127.0.0.1:\(port)/v1"
            name = "Second"
            api_key = "made-up"
            context_window = 50000
            [features]
            telemetry = false
            remote_fetch = false
            managed_config = false
            """)
            try write("home/.gemini/antigravity-cli/settings.json", #"{"modelProvider": "gemini"}"#)
        }

        deinit {
            model.terminate()
            try? FileManager.default.removeItem(at: root)
        }

        func write(_ path: String, _ text: String) throws { try text.write(to: root.appendingPathComponent(path), atomically: true, encoding: .utf8) }
        func read(_ path: String) -> String? { try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8) }
        func plays(_ plays: [String: [[String: Any]]]) throws { try JSONSerialization.data(withJSONObject: plays).write(to: root.appendingPathComponent("plays.json")) }
        func heard() async throws -> String { String(decoding: try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/heard")!).0, as: UTF8.self) }

        func program(_ maker: Maker, _ path: String, key: Bool = true) -> MakerProgram {
            // Anything but the pretend model runs into a wall.
            var environment = ["HOME": root.path + "/home", "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "USER": "sam", "LANG": "en_US.UTF-8", "NO_PROXY": "127.0.0.1,localhost",
                               "HTTPS_PROXY": "http://127.0.0.1:9", "HTTP_PROXY": "http://127.0.0.1:9", "ALL_PROXY": "http://127.0.0.1:9", "GROK_TELEMETRY_ENABLED": "0", "DISABLE_TELEMETRY": "1", "DISABLE_ERROR_REPORTING": "1"]
            if key, maker == .google { environment["GEMINI_API_KEY"] = "made-up"; environment["GOOGLE_GEMINI_BASE_URL"] = "http://127.0.0.1:\(port)" }
            return MakerProgram(maker: maker, path: path, environment: environment)
        }
    }

    @Test(.enabled(if: grok != nil), .timeLimit(.minutes(3))) func grokDoesTheWork() async throws {
        let stage = try Stage(), cart = stage.project + "/src/cart.ts"
        try stage.plays([
            "Fix the rounding": [
                ["think": "It rounds each line.", "say": "Let me look.", "call": "read_file", "args": ["target_file": cart]],
                ["call": "search_replace", "args": ["file_path": cart, "old_string": "Math.round(line.price)", "new_string": "line.price"]],
                ["call": "run_terminal_command", "args": ["command": "echo ok; echo bad >&2; exit 2", "description": "Run the tests"]],
                ["say": "Fixed."],
            ],
            "Ask me": [["call": "ask_user_question", "args": ["questions": [["question": "Which?", "options": [["label": "A", "description": "a"], ["label": "B", "description": "b"]], "multiSelect": false]]]], ["say": "Right."]],
            "Write it": [["call": "write", "args": ["file_path": stage.project + "/made.txt", "content": "hi\n"]], ["say": "Written."]],
            "Say no": [["call": "write", "args": ["file_path": stage.project + "/refused.txt", "content": "hi\n"]], ["say": "Never said."]],
            "Take long": [["say": String(repeating: "word ", count: 400), "pace": 0.05]],
            "Too much": [["error": 429, "body": ["error": ["message": "You have reached your usage limit.", "code": "usage_limit_reached"]]]],
        ])
        let program = stage.program(.grok, Self.grok!), one = ACPFollowed(program, MakerStart(folder: stage.project, instructions: "Say MANGO.", folders: ["/other/place"]))
        one.answers = { question in
            if question.parts.isEmpty { return question.options.first { $0.kind == .allowOnce }.map { .option($0.id) } ?? .option("trust") }
            return .parts([question.parts[0].id: ["Something else entirely"]])
        }
        try await one.wait("a conversation") { !$0.started.isEmpty }
        try await one.turn("Fix the rounding")
        #expect(stage.read("shop/src/cart.ts")?.contains("sum += line.price\n") == true && one.chat.texts == ["Let me look.", "Fixed."])
        #expect(try one.chat.call("Edited cart.ts").change?.lines.first { $0.kind == .added }?.number == 4 && one.chat.call("Run the tests").state == .failed)
        try await one.turn("Ask me", files: [stage.root.path + "/a picture.png", stage.root.path + "/some notes.txt"])
        let heard = try await stage.heard()
        #expect(heard.contains("Say MANGO.") && heard.contains("/other/place") && heard.contains("data:image/") && heard.contains("some notes.txt"))
        // Words of one's own are taken where Grok only offered two answers.
        #expect(try await stage.heard().contains("Something else entirely"))
        #expect(one.chat.models?.current == "pretend")

        // Everything without asking, set on the way, and back.
        await one.link.set(mode: "always-approve")
        try await one.wait("the mode") { $0.modes?.current == "always-approve" }
        one.answers = { _ in Issue.record("it asked"); return .cancel }
        try await one.turn("Write it")
        #expect(stage.read("shop/made.txt") == "hi\n")
        await one.link.set(mode: "default")
        try await one.wait("the mode") { $0.modes?.current == "default" }
        one.answers = { .option($0.options.first { $0.kind == .rejectOnce }?.id ?? "") }
        try await one.turn("Say no")
        #expect(stage.read("shop/refused.txt") == nil && one.chat.ends.last == .done)

        // Stopped, and a limit.
        #expect(await one.link.send(MakerMessage("Take long")))
        try await one.wait("some words") { !$0.writing.isEmpty }
        #expect(await one.link.send(MakerMessage("Not now")) == false)
        await one.link.interrupt()
        try await one.wait("the stop") { $0.ends.last == .interrupted }
        try await one.turn("Too much")
        #expect(one.chat.ends.last == .limit("You have reached your usage limit.", resetsAt: nil))
        let id = try #require(one.chat.started.last)
        await one.link.close()
        try await one.wait("the end") { $0.events.last == .closed(problem: nil) }

        // Carried on, in a new program.
        let next = ACPFollowed(program, MakerStart(folder: stage.project, conversation: id, mode: "always-approve"))
        try await next.wait("the conversation again") { $0.started == [id] }
        #expect(next.chat.modes?.current == "always-approve" && next.chat.notices.isEmpty && next.chat.items.isEmpty)
        try await next.turn("Hello again")
        #expect(try await stage.heard().contains("Fix the rounding"))
        await next.link.close()
        let gone = ACPFollowed(program, MakerStart(folder: stage.project, conversation: "01a2ae88-0000-7000-8000-000000000000"))
        try await gone.wait("a new one") { !$0.started.isEmpty }
        #expect(gone.chat.notices.count == 1)
        kill(try #require(gone.link.pid), SIGKILL)
        try await gone.wait("its end") { if case .closed(let problem)? = $0.events.last { return problem?.hasPrefix("Grok Build stopped.") == true } else { return false } }
    }

    @Test(.enabled(if: grok != nil), .timeLimit(.minutes(2))) func grokOnlyLooksAndIsTrusted() async throws {
        let stage = try Stage(), program = stage.program(.grok, Self.grok!)
        #expect(try await ProcessRunner.run("/usr/bin/git", ["init", "-q", stage.project], environment: ["HOME": stage.root.path]).get().exitCode == 0)
        try stage.write("shop/AGENTS.md", "Always say PINEAPPLE.\n")
        try stage.plays(["Look": [["call": "read_file", "args": ["target_file": stage.project + "/src/cart.ts"]], ["call": "write", "args": ["file_path": stage.project + "/no.txt", "content": "x"]], ["say": "It rounds."]]])
        let looks = ACPFollowed(program, MakerStart(folder: stage.project, onlyLooks: true))
        looks.answers = { _ in Issue.record("it asked"); return .cancel }
        try await looks.turn("Look")
        #expect(stage.read("shop/no.txt") == nil && looks.chat.texts == ["It rounds."] && looks.chat.ends == [.done])
        #expect(try await !stage.heard().contains("PINEAPPLE"))
        await looks.link.close()

        // Its instructions count from the first message on, once the folder is trusted.
        let one = ACPFollowed(program, MakerStart(folder: stage.project))
        one.answers = { question in question.id.isEmpty ? .cancel : .option("trust") }
        try await one.turn("Hello")
        #expect(try await stage.heard().contains("PINEAPPLE") && !one.chat.events.contains { if case .notice = $0 { return true } else { return false } })
        await one.link.close()
        let check = await ACPEngine().check(program)
        #expect(check.signedIn == true && check.models.contains { $0.name == "Pretend" } && check.problem == nil)
    }

    /// What crosses, comes late or goes on in the background.
    @Test(.enabled(if: grok != nil), .timeLimit(.minutes(3))) func grokWhenThingsCross() async throws {
        let stage = try Stage(), program = stage.program(.grok, Self.grok!)
        func write(_ name: String) -> [String: Any] { ["call": "write", "args": ["file_path": stage.project + "/" + name, "content": "hi\n"]] }
        try stage.plays([
            "Plan by yourself": [["call": "enter_plan_mode", "args": [:]], ["call": "exit_plan_mode", "args": [:]], write("after-plan.txt"), ["say": "Done."]],
            "Now ask": [write("asked.txt"), ["say": "Done."]], "After the plan": [write("unplanned.txt"), ["say": "Done."]],
            "Start a helper": [["call": "spawn_subagent", "args": ["description": "Write a file", "prompt": "Helper work", "subagent_type": "general-purpose", "run_in_background": true]], ["say": "It's on it."], ["say": "It's done."]],
            "Helper work": [write("helped.txt").merging(["wait": 1.5]) { $1 }, ["say": "Written."]],
            "Same ids": [["id": "call_0", "call": "run_terminal_command", "args": ["command": "echo one", "description": "First"]], ["id": "call_0", "call": "run_terminal_command", "args": ["command": "echo two", "description": "Second"]], ["say": "Both."]],
            "Leave it": [["call": "run_terminal_command", "args": ["command": "sleep 60", "description": "Build it", "block_until_ms": 200]], ["say": "It goes on."]],
        ])
        // The person's own settings say it never asks; what's chosen in Lanes counts.
        try stage.write("home/.grok/config.toml", (stage.read("home/.grok/config.toml") ?? "") + "\n[ui]\npermission_mode = \"always-approve\"\n")
        // A mode picked before anything was said: the empty conversation is opened again in it.
        let one = ACPFollowed(program, MakerStart(folder: stage.project))
        one.answers = { question in question.parts.isEmpty ? .option(question.options.first { $0.kind == .allowOnce }?.id ?? "") : .parts([question.parts[0].id: ["Go ahead"]]) }
        try await one.wait("a conversation") { !$0.started.isEmpty }
        await one.link.set(mode: "always-approve")
        try await one.turn("Plan by yourself")
        #expect(stage.read("shop/after-plan.txt") == "hi\n" && one.chat.modes?.current == "always-approve")
        #expect(!one.chat.events.contains { if case .asks(let question) = $0 { return question.kind == .change } else { return false } })
        await one.link.set(mode: "default")
        try await one.turn("Now ask")
        #expect(one.chat.modes?.current == "default" && stage.read("shop/asked.txt") == "hi\n")
        #expect(one.chat.events.contains { if case .asks(let question) = $0 { return question.kind == .change } else { return false } })
        try await one.turn("Same ids")
        #expect(try one.chat.call("First").output == "one\n" && one.chat.call("Second").output == "two\n")

        // Another model, and a message at the same moment.
        await one.link.set(model: "second", effort: nil)
        try await one.turn("Hello")
        #expect(one.chat.models?.current == "second")
        #expect(try await stage.heard().contains("pretend-2"))

        // The helper asks when the turn is long over, and does its work.
        let ends = one.chat.ends.count
        try await one.turn("Start a helper")
        #expect(stage.read("shop/helped.txt") == nil)
        try await one.wait("what the helper made") { _ in stage.read("shop/helped.txt") != nil }
        try await one.wait("the end of it") { $0.ends.count == ends + 2 && $0.asked.isEmpty }
        #expect(try one.chat.call("Agent: Write a file").output == "Written." && one.chat.texts.last == "It's done." && one.chat.calls.allSatisfy { $0.state != .running })

        // What it left in the background goes with the mode, and with the program.
        try await one.turn("Leave it")
        #expect(try one.chat.call("Build it").state == .running)
        await one.link.set(mode: "auto")
        try await one.wait("the mode") { $0.modes?.current == "auto" }
        #expect(try one.chat.call("Build it").state == .failed && one.chat.notices.count == 1)
        let id = try #require(one.chat.started.last)
        await one.link.close()
        let next = ACPFollowed(program, MakerStart(folder: stage.project, conversation: id))
        try await next.wait("the conversation again") { $0.started == [id] }
        // Its commands are there before the first message.
        #expect(next.chat.events.contains { if case .commands(let list) = $0 { return list.contains { $0.name == "compact" } } else { return false } })
        #expect(next.chat.modes?.current == "default")
        // Left in a plan: it's still in it when it comes back, unless it's told.
        await next.link.set(mode: "plan")
        try await next.wait("the mode") { $0.modes?.current == "plan" }
        try await next.turn("Hello")
        await next.link.close()
        let last = ACPFollowed(program, MakerStart(folder: stage.project, conversation: id, mode: "default"))
        try await last.turn("After the plan")
        #expect(last.chat.modes?.current == "default" && stage.read("shop/unplanned.txt") == "hi\n")
        await last.link.close()
    }

    @Test(.enabled(if: agy != nil), .timeLimit(.minutes(3))) func antigravityDoesTheWork() async throws {
        let stage = try Stage(), cart = stage.project + "/src/cart.ts"
        try stage.plays([
            "Fix the rounding": [
                ["think": "**Reading the cart**\n\nIt rounds each line.", "say": "Let me look.", "call": "read_file", "args": ["Path": cart]],
                ["call": "edit_file", "args": ["Path": cart, "Target": "Math.round(line.price)", "Replacement": "line.price"]],
                ["call": "run_command", "args": ["CommandLine": "echo ok; exit 2", "toolSummary": "Run the tests", "WaitMsBeforeAsync": 5000]],
                ["say": "Fixed."],
            ],
            "Ask me": [["call": "ask_question", "args": ["questions": [["question": "Which?", "options": ["A", "B"]]]]], ["say": "Right."]],
            "Take long": [["call": "run_command", "args": ["CommandLine": "sleep 20", "toolSummary": "Wait", "WaitMsBeforeAsync": 30000]], ["say": "Never said."]],
            "Too much": [["error": 429, "body": ["error": ["code": 429, "message": "You exceeded your current quota.", "status": "RESOURCE_EXHAUSTED",
                                                                "details": [["@type": "type.googleapis.com/google.rpc.RetryInfo", "retryDelay": "11520s"]]] as [String: Any]]]],
        ])
        let program = stage.program(.google, Self.agy!), one = ACPFollowed(program, MakerStart(folder: stage.project, model: "gemini-3.1-pro", effort: "low", mode: "default", instructions: "Say MANGO.", folders: [stage.root.path + "/home"]))
        one.answers = { question in question.parts.isEmpty ? .option(question.options.first { $0.kind == .allowOnce }?.id ?? "") : .parts([question.parts[0].id: ["B"]]) }
        try await one.wait("a conversation") { !$0.started.isEmpty }
        #expect(one.chat.models?.current == "gemini-3.1-pro" && one.chat.models?.effort == "low" && one.chat.modes?.current == "default")
        try await one.turn("Fix the rounding")
        #expect(stage.read("shop/src/cart.ts")?.contains("sum += line.price\n") == true && one.chat.texts == ["Let me look.", "Fixed."])
        // It asked before it changed the file, and showed the change.
        #expect(one.chat.events.contains { if case .asks(let question) = $0 { return question.kind == .change && question.changes.first?.added == 1 } else { return false } })
        #expect(try one.chat.call("Edited cart.ts").change?.lines.first { $0.kind == .added }?.number == 4 && one.chat.call("Run the tests").output == "ok\n")
        try await one.turn("Ask me", files: [stage.root.path + "/a picture.png", stage.root.path + "/some notes.txt"])
        let heard = try await stage.heard()
        #expect(heard.contains("Say MANGO.") && heard.contains(stage.root.path + "/home") && heard.contains("inlineData") && heard.contains("some notes.txt") || heard.contains("some%20notes.txt"))
        #expect(try one.chat.call("Gemini asked").questions.first?.answer == "B")
        #expect(await one.link.send(MakerMessage("Take long")))
        try await one.wait("the command") { $0.calls.last?.title == "Wait" && $0.asked.isEmpty }
        await one.link.interrupt()
        try await one.wait("the stop") { $0.ends.last == .interrupted }
        try await one.turn("Too much")
        guard case .limit("You exceeded your current quota.", let resets?)? = one.chat.ends.last else { Issue.record("it ended with \(one.chat.ends)"); return }
        #expect(resets.timeIntervalSinceNow > 11_000)
        let id = try #require(one.chat.started.last)
        await one.link.close()
        let next = ACPFollowed(program, MakerStart(folder: stage.project, conversation: id))
        try await next.wait("the conversation again") { !$0.started.isEmpty }
        #expect(next.chat.started == [id] && next.chat.notices.isEmpty && next.chat.items.isEmpty)
        await next.link.close()
        let gone = ACPFollowed(program, MakerStart(folder: stage.project, conversation: UUID().uuidString.lowercased()))
        try await gone.wait("a new one") { !$0.started.isEmpty }
        #expect(gone.chat.notices.count == 1)
        await gone.link.close()
    }

    @Test(.enabled(if: agy != nil), .timeLimit(.minutes(2))) func antigravityOnlyLooksAndSaysHowItIs() async throws {
        let stage = try Stage()
        try stage.write("shop/AGENTS.md", "Always say PINEAPPLE.\n")
        try stage.plays(["Look": [["call": "read_file", "args": ["Path": stage.project + "/src/cart.ts"]], ["say": "It rounds."]]])
        let program = stage.program(.google, Self.agy!), looks = ACPFollowed(program, MakerStart(folder: stage.project, onlyLooks: true))
        try await looks.turn("Look")
        let heard = try await stage.heard()
        #expect(looks.chat.texts == ["It rounds."] && heard.contains("src/cart.ts") && heard.contains("PINEAPPLE") && !heard.contains("write_file") && !heard.contains("run_command"))
        await looks.link.close()
        let check = await ACPEngine().check(program)
        #expect(check.signedIn == true && check.plan == "Gemini API key" && check.models.count > 3 && !check.models[0].efforts.isEmpty)
        // Without the key: signed out, said by both.
        try stage.write("home/.gemini/antigravity-cli/settings.json", "{}")
        let out = stage.program(.google, Self.agy!, key: false)
        #expect(await ACPEngine().check(out) == MakerCheck(signedIn: false, modes: ACPDialect.antigravity.modes.filter { $0.id != "auto" }))
        let link = ACPFollowed(out, MakerStart(folder: stage.project))
        try await link.wait("that it's signed out") { $0.events == [.signInNeeded] }
        await link.link.close()
    }

    @Test(.enabled(if: agy != nil), .timeLimit(.minutes(3))) func antigravityWhenThingsCross() async throws {
        let stage = try Stage(), program = stage.program(.google, Self.agy!)
        func run(_ command: String, _ what: String, _ wait: Int = 8_000) -> [String: Any] { ["call": "run_command", "args": ["CommandLine": command, "toolSummary": what, "WaitMsBeforeAsync": wait]] }
        try stage.plays([
            "How many": [["call": "ask_question", "args": ["questions": [["question": "How many?", "options": ["3", "1", "2"]], ["question": "Where?", "options": ["Here", "There"], "is_multi_select": true]]]], ["say": "Right."]],
            "Take a while": [run("sleep 2; echo slept", "Sleep a little"), ["say": "Slept."]],
            "Two at once": [["calls": [run("echo one", "First"), run("echo two", "Second")]], ["say": "Both."]],
            "Leave it": [run("sleep 3; echo built", "Build it", 200), ["say": "It goes on."]],
            "Never mind": [run("echo x", "Try it"), ["say": "Never said."]],
        ])
        let one = ACPFollowed(program, MakerStart(folder: stage.project))
        one.answers = { question in question.parts.isEmpty ? .option(question.options.first { $0.kind == .allowOnce }?.id ?? "") : .parts([question.parts[0].id: ["1"], question.parts[1].id: ["There", "or in the shed"]]) }
        // A model and a message at the same moment.
        try await one.wait("a conversation") { !$0.started.isEmpty }
        await one.link.set(model: "gemini-3.1-pro", effort: "low")
        try await one.turn("How many")
        #expect(one.chat.models?.current == "gemini-3.1-pro" && one.chat.models?.effort == "low")
        // The answer is the one the person saw, not the one that has its number.
        #expect(try one.chat.call("Gemini asked").questions.map(\.answer) == ["1", "There, or in the shed"])
        let heard = try await stage.heard()
        #expect(heard.contains("A1: 1") && heard.contains("or in the shed"))

        // Two messages into a turn, and its mode changed under it.
        #expect(await one.link.send(MakerMessage("Take a while")))
        try await one.wait("the command") { $0.calls.last?.title == "Sleep a little" && $0.asked.isEmpty }
        await one.link.set(mode: "accept-edits")
        #expect(await one.link.send(MakerMessage("And mind the tax")))
        #expect(await one.link.send(MakerMessage("And the date")))
        try await one.wait("its end") { $0.ends.count == 2 }
        #expect(one.chat.modes?.current == "accept-edits" && one.chat.ends == [.done, .done])
        let joined = try await stage.heard()
        #expect(joined.contains("And mind the tax") && joined.contains("And the date"))
        try await one.turn("Two at once")
        #expect(try one.chat.call("First").output == "one\n" && one.chat.call("Second").output == "two\n")
        try await one.turn("Leave it")
        #expect(try one.chat.call("Build it").output == "built\n" && one.chat.calls.allSatisfy { $0.state != .running })

        // Stopped while it asks, and gone on after.
        one.answers = { _ in .option("nothing") }
        let link = one.link
        #expect(await link.send(MakerMessage("Never mind")))
        await link.interrupt()
        try await one.wait("the stop") { $0.ends.last == .interrupted }
        #expect(one.chat.asked.isEmpty && !one.chat.texts.contains("Never said."))
        try await one.turn("Hello")
        #expect(one.chat.ends.last == .done && Set(one.chat.items.map(\.id)).count == one.chat.items.count)
        await link.close()
    }
}
