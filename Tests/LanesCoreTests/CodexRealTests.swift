import Foundation
import Testing
@testable import LanesCore

/// Opt-in: `LANES_TEST_CODEX=<path to codex>` runs the real Codex in a throwaway folder, with a pretend model
/// on this Mac in place of OpenAI's. Nobody's sign-in or settings are used, and nothing goes online: run it
/// after Codex changes, to see that Lanes still understands it. (Its folder needs `node` in `PATH`, as Codex does.)
@Suite("The real Codex, with a pretend model", .serialized, .enabled(if: ProcessInfo.processInfo.environment["LANES_TEST_CODEX"] != nil))
struct CodexRealTests {
    /// A throwaway home for Codex, a project, and the pretend model.
    final class Bench {
        let place = TempDir("codex-real"), model = Process(), program: MakerProgram

        init(provider: Bool = true, more: (TempDir) -> String = { _ in "" }) throws {
            let path = ProcessInfo.processInfo.environment["LANES_TEST_CODEX"]!, script = place.write("model.py", CodexRealTests.model), out = Pipe()
            (model.executableURL, model.arguments, model.standardOutput) = (URL(fileURLWithPath: "/usr/bin/python3"), ["-I", script.path], out)
            try model.run()
            let port = String(decoding: out.fileHandleForReading.availableData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            place.write("home/config.toml", provider ? "model = \"gpt-5.6-luna\"\nmodel_provider = \"pretend\"\n[model_providers.pretend]\nname = \"Pretend\"\nbase_url = \"http://127.0.0.1:\(port)/v1\"\nwire_api = \"responses\"\nenv_key = \"PRETEND_KEY\"\n" + more(place) : "")
            place.write("project/CLAUDE.md", "Round once.\n")
            place.write("project/notes.txt", "one\ntwo\n")
            place.write("project/old.txt", "gone soon\n")
            place.write("project/src/cart.ts", "import { round } from \"./money\"\n\nexport function total(lines) {\n  return lines.reduce((a, l) => a + round(l.price * l.qty), 0)\n}\n")
            var environment = ["PATH": ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin", "HOME": place.mkdir("person").path, "CODEX_HOME": place.path("home").path, "PRETEND_KEY": "made-up"]
            // Nothing can go anywhere but this Mac.
            for name in ["HTTPS_PROXY", "HTTP_PROXY", "ALL_PROXY"] { environment[name] = "http://127.0.0.1:9" }
            environment["NO_PROXY"] = "127.0.0.1"
            if let log = ProcessInfo.processInfo.environment["LANES_TEST_CODEX_LOG"] { environment["LANES_TEST_CODEX_LOG"] = log }
            program = MakerProgram(maker: .codex, path: path, environment: environment)
        }

        deinit { model.terminate() }

        func open(mode: String? = nil, model: String? = nil, conversation: String? = nil, onlyLooks: Bool = false) -> CodexEar {
            CodexEar(CodexEngine().open(program, MakerStart(folder: place.path("project").path, conversation: conversation, model: model, mode: mode, onlyLooks: onlyLooks)), in: place)
        }
    }

    /// Answers like the model's API: the last message's words say what it does, and what came back since says how far it is.
    static let model = #"""
    import http.server, json, os, re, time
    R = [0]
    def words(i):
        c = i.get("content"); return c if isinstance(c, str) else "".join(x.get("text", "") for x in c or [] if isinstance(x, dict))
    class H(http.server.BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"
        def log_message(s, *a): pass
        def do_GET(s): s.plain(200, {"object": "list", "data": []})
        def plain(s, code, body, **headers):
            b = json.dumps(body).encode(); s.send_response(code); s.send_header("content-type", "application/json"); s.send_header("content-length", str(len(b)))
            for k, v in headers.items(): s.send_header(k.replace("_", "-"), v)
            s.end_headers(); s.wfile.write(b)
        def ev(s, t, **k): s.wfile.write(("event: %s\ndata: %s\n\n" % (t, json.dumps({"type": t, **k}))).encode()); s.wfile.flush()
        def item(s, i, stream=None):
            s.n += 1; i = {"id": "%s_%d_%d" % (i["type"][:4], R[0], s.n), **i}
            s.ev("response.output_item.added", output_index=s.n - 1, item={**i, **({"content": []} if i["type"] == "message" else {"summary": []} if i["type"] == "reasoning" else {})})
            if stream: stream(i)
            s.ev("response.output_item.done", output_index=s.n - 1, item=i)
        def say(s, text, wait=.005):
            def go(i):
                for w in re.findall(r"\S+\s*", text): s.ev("response.output_text.delta", item_id=i["id"], output_index=s.n - 1, content_index=0, delta=w); time.sleep(wait)
            s.item({"type": "message", "role": "assistant", "status": "completed", "content": [{"type": "output_text", "text": text, "annotations": []}]}, go)
        def think(s, text):
            def go(i):
                s.ev("response.reasoning_summary_part.added", item_id=i["id"], output_index=s.n - 1, summary_index=0, part={"type": "summary_text", "text": ""})
                for w in re.findall(r"\S+\s*", text): s.ev("response.reasoning_summary_text.delta", item_id=i["id"], output_index=s.n - 1, summary_index=0, delta=w)
            s.item({"type": "reasoning", "summary": [{"type": "summary_text", "text": text}], "encrypted_content": "AAAA"}, go)
        def js(s, code): s.item({"type": "custom_tool_call", "status": "completed", "name": "exec", "input": code, "call_id": "call_%d_%d" % (R[0], s.n)})
        def run(s, line, **k): s.js("const r = await tools.exec_command(" + json.dumps({"cmd": line, **k}) + "); text(r.output);")
        def call(s, name, args, **k): s.item({"type": "function_call", "name": name, "arguments": json.dumps(args), "call_id": "call_%d_%d" % (R[0], s.n), **k})
        def do_POST(s):
            body = json.loads(s.rfile.read(int(s.headers["content-length"]))); R[0] += 1; s.n = 0; given = body.get("input", [])
            asked = [(n, words(i)) for n, i in enumerate(given) if i.get("role") == "user" and not words(i).lstrip().startswith(("<", "# AGENTS"))]
            at, said = asked[-1] if asked else (0, ""); said = said.lower(); back = [i for i in given[at:] if str(i.get("type", "")).endswith("_output")]; n = len(back); now = int(time.time())
            told = "Told: " + (str(back[-1].get("output"))[:400] if back else "nothing")
            if "limit" in said: return s.plain(429, {"error": {"type": "usage_limit_reached", "message": "The usage limit has been reached", "plan_type": "pro", "resets_at": now + 7200}}, x_codex_primary_used_percent="100", x_codex_primary_window_minutes="300", x_codex_primary_reset_at=str(now + 7200))
            if "refuse" in said: return s.plain(400, {"error": {"type": "invalid_request_error", "message": "Something in the request is not right"}})
            s.send_response(200); s.send_header("content-type", "text/event-stream")
            for k, v in {"primary-used-percent": 41, "primary-window-minutes": 300, "primary-reset-at": now + 7200, "secondary-used-percent": 12, "secondary-window-minutes": 10080, "secondary-reset-at": now + 400000}.items(): s.send_header("x-codex-" + k, str(v))
            s.send_header("connection", "close"); s.end_headers(); s.ev("response.created", response={"id": "resp_%d" % R[0]})
            if not said:  # an agent it sent off
                s.run("rg -n round src" if "slow_" not in json.dumps(given) else "for i in 1 2 3 4 5 6; do sleep 1; done; touch agent-finished.txt") if not [i for i in given if str(i.get("type", "")).endswith("_output")] else s.say("Each line is rounded once.")
            elif "how often" in said: s.say("Asked to count %d times." % sum(words(i).lower().count("count slowly") for i in given if i.get("role") == "user"))
            elif "look around" in said:
                if n == 0: s.think("**Looking around**\n\nThe files come first."); s.run("cat notes.txt")
                elif n == 1: s.run("rg -n total src")
                elif n == 2: s.run("sh -c 'echo some; sleep 1; echo more; exit 3'")
                else: s.say("That's **all** there is.")
            elif "needs asking" in said:
                s.run("touch ../outside.txt && echo made", sandbox_permissions="require_escalated", justification="May I make a file outside the project?", prefix_rule=["touch"]) if n == 0 else s.say(told)
            elif "edit" in said:
                if n == 0: s.js("await tools.update_plan(" + json.dumps({"plan": [{"step": "Change the cart", "status": "in_progress"}, {"step": "Run the tests", "status": "pending"}]}) + ")")
                elif n == 1: s.js("text(await tools.apply_patch(" + json.dumps("*** Begin Patch\n*** Update File: src/cart.ts\n@@\n export function total(lines) {\n-  return lines.reduce((a, l) => a + round(l.price * l.qty), 0)\n+  const sum = lines.reduce((a, l) => a + l.price * l.qty, 0)\n+  return round(sum)\n }\n*** Add File: src/new.ts\n+export const a = 1\n+export const b = 2\n*** Delete File: old.txt\n*** Update File: notes.txt\n*** Move to: docs/notes.txt\n@@\n-one\n+uno\n two\n*** End Patch") + "))")
                else: s.say(told)
            elif "question" in said:
                s.call("request_user_input", {"questions": [{"id": "colour", "header": "Colour", "question": "Which colour?", "options": [{"label": "Red (Recommended)", "description": "Warm"}, {"label": "Blue", "description": "Cool"}]}]}) if n == 0 else s.say(told)
            elif "make a plan" in said: s.say("I looked around.\n<proposed_plan>\n# Fix the total\n\n1. Round once\n2. Add a test\n</proposed_plan>\n")
            elif "two agents" in said:
                if n < 2: s.call("spawn_agent", {"task_name": [["read_cart", "check_refunds"], ["slow_one", "slow_two"]]["slow" in said][n], "message": "Look into it", "fork_turns": "none"}, namespace="collaboration")
                elif n < 4: s.call("wait_agent", {"timeout_ms": 10000}, namespace="collaboration")
                else: s.say("Both agree.")
            elif "search the web" in said: s.item({"type": "web_search_call", "status": "completed", "action": {"type": "search", "query": "swift release notes"}}); s.item({"type": "web_search_call", "status": "completed", "action": {"type": "open_page", "url": "https://www.swift.org/blog/"}}); s.say("Found it.")
            elif "count slowly" in said: s.run("for i in 1 2 3 4 5 6 7 8 9; do echo step $i; sleep 1; done; touch finished.txt") if n == 0 else s.say("Counted. " + said)
            elif "count with leave" in said: s.run("for i in 1 2 3 4 5; do echo step $i; sleep 1; done; touch counted.txt", sandbox_permissions="require_escalated", justification="May I?") if n == 0 else s.say("Counted.")
            elif "talk for long" in said: s.say("One word after the other. " * 60, wait=.05)
            elif "start the server" in said: s.run("while true; do echo serving; sleep .3; done", yield_time_ms=1000) if n == 0 else s.say("It runs.")
            elif "use the shop" in said: s.js("text(JSON.stringify(await tools.mcp__shop__%s({order: '1001'})))" % said.split()[-1]) if n == 0 else s.say(told)
            elif "use lanes" in said: s.js("text(JSON.stringify(await tools.mcp__lanes__%s({order: '1001'})))" % said.split()[-1]) if n == 0 else s.say(told)
            elif "briefs" in said: s.say("Briefs: %d" % sum(words(i).count("be kind to the cart") for i in given))
            elif "write beside" in said: s.run("echo %s > ../other/%s.txt" % (said[-1], said[-1])) if n == 0 else s.say(told)
            elif "more access" in said: s.js("text(JSON.stringify(await tools.request_permissions(" + json.dumps({"reason": "To get the packages", "permissions": {"network": {"enabled": True}, "file_system": {"write": [os.path.realpath("/private/tmp") + "/elsewhere"]}}}) + ")))") if n == 0 else s.say(told)
            elif "print a lot" in said: s.run("for i in 1 2 3 4 5; do yes 'a line of output that says nothing at all' | head -c 10000000; sleep .2; done", yield_time_ms=30000) if n == 0 else s.say("That was a lot.")
            elif "release-notes" in said: s.say("Skill: " + ("yes" if any("Notes, please." in words(i) for i in given) else "no"))
            elif "guides" in said: s.say("Guides: " + ("CLAUDE" if any("Round once." in words(i) for i in given) else "none"))
            elif "pictures" in said: s.say("Pictures: %d" % sum(c.get("type") == "input_image" for i in given if isinstance(i.get("content"), list) for c in i["content"]))
            else: s.say("Hello there. **Ready** when you are.")
            s.ev("response.completed", response={"id": "resp_%d" % R[0], "usage": {"input_tokens": 9000, "input_tokens_details": {"cached_tokens": 4500}, "output_tokens": 120, "output_tokens_details": {"reasoning_tokens": 64}, "total_tokens": 9120}}); s.close_connection = True
    v = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H); v.daemon_threads = True; print(v.server_port, flush=True); v.serve_forever()
    """#

    @Test func aConversationFromStartToEnd() async throws {
        let bench = try Bench(), settings = bench.place.read("home/config.toml"), ear = bench.open()
        let id = try await ear.started()
        #expect(await ear.link.send(MakerMessage("Look around")))
        try await ear.next("began") { $0 == .began }
        try await ear.next("what it thinks of") { $0 == .doing("Looking around") }
        try await ear.next("output") { if case .output(_, "more\n") = $0 { return true } else { return false } }
        #expect(try await ear.ended() == .done)
        try await ear.next("the last command", within: 5) { if case .item(let item) = $0, case .tool(let call) = item.body { return call.state == .failed } else { return false } }
        var said = await ear.said
        #expect(said.calls.map(\.title) == ["Read notes.txt", "Searched for “total”", "Ran sh -c 'echo some; sleep 1; echo more; exit 3'"])
        #expect(said.calls.map(\.kind) == [.read, .search, .command] && said.calls[0].output == "one\ntwo\n" && said.calls[2].output.hasSuffix("more\nExit code 3"))
        #expect(said.texts == ["That's **all** there is."])
        #expect(said.heard.contains { if case .context(9120, let size?) = $0 { return size > 100_000 } else { return false } })
        #expect(said.heard.contains { if case .limits(let limits) = $0 { return limits.map(\.name) == ["Last 5 hours", "This week"] } else { return false } })

        // Asking first: a file change, and a command.
        #expect(await ear.link.send(MakerMessage("Edit files")))
        let change = try await ear.asked()
        #expect(change.kind == .change && change.changes.count == 4 && change.title == "Change 4 files?")
        #expect(bench.place.read("project/old.txt") != nil)
        await ear.link.answer(change.id, .option("accept"))
        #expect(try await ear.ended() == .done)
        #expect(bench.place.read("project/old.txt") == nil && bench.place.read("project/docs/notes.txt") == "uno\ntwo\n" && bench.place.read("project/src/new.ts") != nil)
        said = await ear.said
        #expect(said.calls.suffix(4).map(\.title) == ["Moved notes.txt", "Deleted old.txt", "Edited cart.ts", "Created new.ts"] && said.calls.suffix(4).allSatisfy { $0.state == .done })
        #expect(said.calls.last?.change?.lines.map(\.number) == [1, 2] && said.todos.last?.map(\.state) == [.doing, .waiting])
        #expect(await ear.link.send(MakerMessage("This needs asking")))
        let run = try await ear.asked()
        #expect(run.kind == .command && run.reason == "May I make a file outside the project?" && run.detail == "touch ../outside.txt && echo made")
        #expect(run.options.map(\.id) == ["accept", "acceptAlways", "decline", "cancel"])
        await ear.link.answer(run.id, .option("decline"))
        #expect(try await ear.ended() == .done)
        #expect(bench.place.read("outside.txt") == nil)
        #expect(await ear.link.send(MakerMessage("This needs asking")))
        await ear.link.answer(try await ear.asked().id, .option("accept"))
        #expect(try await ear.ended() == .done)
        #expect(bench.place.read("outside.txt") != nil)

        // The project has only a CLAUDE.md, and a picture goes along.
        #expect(await ear.link.send(MakerMessage("Which guides?")))
        #expect(try await ear.ended() == .done)
        #expect(await ear.said.texts.last == "Guides: CLAUDE")
        let picture = bench.place.path("project/dot.png")
        try Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAgAAAAICAIAAABLbSncAAAAEUlEQVR4nGM4EWWDFTEMLQkAU8ZXgRefrSAAAAAASUVORK5CYII=")!.write(to: picture)
        #expect(await ear.link.send(MakerMessage("Any pictures?", files: [picture.path])))
        #expect(try await ear.ended() == .done)
        #expect(await ear.said.texts.last == "Pictures: 1")
        await ear.link.close()
        try await ear.next("closed") { $0 == .closed(problem: nil) }
        // Codex would note a folder it may write in as trusted: Lanes leaves the person's settings as they were.
        #expect(bench.place.read("home/config.toml") == settings)

        let again = bench.open(conversation: id)
        #expect(try await again.started() == id)
        let history = await again.said.history
        #expect(history.first?.body == .user(text: "Look around", images: []) && history.contains { $0.body == .text("That's **all** there is.") })
        #expect(history.contains { if case .tool(let call) = $0.body { return call.title == "Moved notes.txt" } else { return false } } && Set(history.map(\.id)).count == history.count)
        #expect(await again.link.send(MakerMessage("/compact")))
        #expect(try await again.ended() == .done)
        #expect(await again.said.items.contains { $0.body == .note(.summarised) })
        #expect(await again.link.send(MakerMessage("/review")))
        #expect(try await again.ended() == .done)
        #expect(await again.said.texts.count == 1)
        await again.link.close()
    }

    @Test func stoppingEndsItsCommandsToo() async throws {
        let bench = try Bench(), ear = bench.open(mode: "edits")
        _ = try await ear.started()
        #expect(await ear.link.send(MakerMessage("Count slowly")))
        try await ear.next("output") { if case .output(_, let text) = $0 { return text.contains("step") } else { return false } }
        #expect(await ear.link.send(MakerMessage("Hello as well")))
        await ear.link.interrupt()
        #expect(try await ear.ended() == .interrupted)
        try await ear.next("the command's end", within: 4) { if case .item(let item) = $0, case .tool(let call) = item.body { return call.state == .failed } else { return false } }
        #expect(await ear.link.send(MakerMessage("Hello")))
        #expect(try await ear.ended() == .done)
        await ear.link.close()

        let other = bench.open(mode: "edits", model: "gpt-5.6-sol")
        _ = try await other.started()
        #expect(await other.link.send(MakerMessage("Use two agents, slow ones")))
        try await other.next("the wait") { $0 == .doing("Waiting for its agents") }
        try await Task.sleep(nanoseconds: 1_500_000_000)
        await other.link.interrupt()
        #expect(try await other.ended() == .interrupted)
        // Longer than they'd have taken.
        try await Task.sleep(nanoseconds: 6_000_000_000)
        #expect(await other.said.calls.filter { $0.kind == .helper }.map(\.state) == [.failed, .failed])
        #expect(bench.place.read("project/agent-finished.txt") == nil && bench.place.read("project/finished.txt") == nil)
        await other.link.close()
    }

    /// A stop counts whenever it comes, ends only what this message started, and loses nothing that was said.
    @Test func stoppingAtAnyMoment() async throws {
        let bench = try Bench(), ear = bench.open(mode: "edits")
        _ = try await ear.started()
        for wait in [0, 3, 10, 30, 100, 300] as [UInt64] {
            async let went = ear.link.send(MakerMessage("Count slowly"))
            try await Task.sleep(nanoseconds: (1 + wait) * 1_000_000)
            await ear.link.interrupt()
            #expect(await went)
            #expect(try await ear.ended() == .interrupted, "after \(wait) ms")
        }
        // Codex forgets a message it's stopped before it gets to, so the next one brings it along.
        #expect(await ear.link.send(MakerMessage("How often?")))
        #expect(try await ear.ended() == .done)
        #expect(await ear.said.texts.last == "Asked to count 6 times.")
        // A command can begin just after the turn it's from was stopped. It ends too.
        try await Task.sleep(nanoseconds: 1_000_000_000)
        #expect(await ear.said.calls.filter { $0.state == .running }.isEmpty)

        #expect(await ear.link.send(MakerMessage("Start the server")))
        #expect(try await ear.ended() == .done)
        #expect(await ear.link.send(MakerMessage("Talk for long")))
        try await ear.next("a reply") { if case .words(_, let words) = $0 { return words.contains("after") } else { return false } }
        #expect(await ear.link.send(MakerMessage("Count slowly")))
        await ear.link.interrupt()
        #expect(try await ear.ended() == .interrupted)
        // What there was of the reply stays, and so does the server.
        #expect(await ear.said.texts.last?.hasPrefix("One word after") == true)
        try await Task.sleep(nanoseconds: 500_000_000)
        for _ in 1...3 { try await ear.next("the server", within: 3) { if case .output(_, let text) = $0 { return text.contains("serving") } else { return false } } }
        #expect(await ear.link.send(MakerMessage("How often?")))
        #expect(try await ear.ended() == .done)
        #expect(await ear.said.texts.last == "Asked to count 7 times.")

        #expect(await ear.link.send(MakerMessage("/review Talk for long")))
        try await ear.next("the review") { $0 == .doing("Reviewing Talk for long") }
        try await Task.sleep(nanoseconds: 300_000_000)
        await ear.link.interrupt()
        #expect(try await ear.ended() == .interrupted)
        #expect(await ear.said.texts.last == "Asked to count 7 times.")

        // A command the person allowed begins without the name it's ended by.
        #expect(await ear.link.send(MakerMessage("Count with leave")))
        await ear.link.answer(try await ear.asked().id, .option("accept"))
        try await ear.next("its first line", within: 5) { if case .output(_, let text) = $0 { return text.contains("step") } else { return false } }
        await ear.link.interrupt()
        #expect(try await ear.ended() == .interrupted)
        try await Task.sleep(nanoseconds: 6_000_000_000)
        #expect(bench.place.read("project/counted.txt") == nil)
        #expect(await ear.link.send(MakerMessage("/stop")))
        try await ear.next("the server's end", within: 5) { if case .item(let item) = $0, case .tool(let call) = item.body { return call.state == .failed && call.output.contains("serving") } else { return false } }
        await ear.link.close()
    }

    @Test func plansQuestionsAndAgents() async throws {
        let bench = try Bench(), ear = bench.open(mode: "plan")
        _ = try await ear.started()
        #expect(await ear.link.send(MakerMessage("A question first")))
        let question = try await ear.asked()
        #expect(question.parts.first?.options.map(\.id) == ["Red (Recommended)", "Blue"])
        await ear.link.answer(question.id, .parts(["colour": ["Green"]]))
        #expect(try await ear.ended() == .done)
        #expect(await ear.said.texts.last?.contains("user_note: Green") == true)
        #expect(await ear.link.send(MakerMessage("Make a plan")))
        #expect(try await ear.ended() == .done)
        #expect(await ear.said.calls.last?.detail == "# Fix the total\n\n1. Round once\n2. Add a test")
        #expect(try await ear.asked().title == "Carry out this plan?")
        await ear.link.set(mode: "edits")
        await ear.link.set(model: "gpt-5.5", effort: "low")
        #expect(await ear.link.send(MakerMessage("Search the web")))
        #expect(try await ear.ended() == .done)
        #expect(await ear.said.calls.suffix(2).map(\.title) == ["Searched the web for “swift release notes”", "Read swift.org"])
        await ear.link.close()

        let other = bench.open(mode: "edits", model: "gpt-5.6-sol")
        _ = try await other.started()
        #expect(await other.link.send(MakerMessage("Use two agents")))
        #expect(try await other.ended() == .done)
        let helpers = await other.said.calls.filter { $0.kind == .helper }
        #expect(helpers.map(\.words) == ["read cart", "check refunds"] && helpers.allSatisfy { $0.state == .done && $0.output == "Each line is rounded once." && $0.spent?.steps == 1 })
        await other.link.close()
    }

    @Test func whatGoesWrongIsSaidPlainly() async throws {
        let bench = try Bench(), ear = bench.open(mode: "edits")
        _ = try await ear.started()
        #expect(await ear.link.send(MakerMessage("Refuse this")))
        #expect(try await ear.ended() == .failed("Something in the request is not right"))
        #expect(await ear.link.send(MakerMessage("Reach the limit")))
        guard case .limit(_, let resets?) = try await ear.ended() else { Issue.record("no limit"); return }
        #expect(abs(resets.timeIntervalSinceNow - 7200) < 60)
        let alone = try Bench(), silent = alone.open()
        _ = try await silent.started()
        alone.model.terminate()
        #expect(await silent.link.send(MakerMessage("Hello")))
        try await silent.next("trying again") { $0 == .doing("Reconnecting (1 of 5)") }
        #expect(try await silent.ended() == .failed("Codex couldn't reach OpenAI. Check the connection, then try again."))
        await silent.link.close()
        // It ends in the middle of a turn: its real program, under the one that starts it.
        #expect(await ear.link.send(MakerMessage("Count slowly")))
        try await ear.next("output") { if case .output = $0 { return true } else { return false } }
        kill(ear.link.pid!, SIGTERM)
        guard case .failed(let words) = try await ear.ended() else { Issue.record("not failed"); return }
        #expect(words == "Codex stopped in the middle of its work.")
        guard case .closed(let problem?) = try await ear.next("closed", where: { if case .closed = $0 { return true } else { return false } }) else { Issue.record("no reason"); return }
        #expect(problem.hasPrefix("Codex stopped"))
    }

    /// A connection (an MCP server) with a tool that asks for more.
    static let shop = #"""
    import json, sys
    def out(o): sys.stdout.write(json.dumps({"jsonrpc": "2.0", **o}) + "\n"); sys.stdout.flush()
    def ask(params):
        out({"id": "e1", "method": "elicitation/create", "params": params})
        while True:
            m = json.loads(sys.stdin.readline())
            if m.get("id") == "e1": return json.dumps(m.get("result"))
    for line in sys.stdin:
        m = json.loads(line); i = m.get("id"); name = (m.get("params") or {}).get("name")
        if m.get("method") == "initialize": out({"id": i, "result": {"protocolVersion": m["params"]["protocolVersion"], "capabilities": {"tools": {}}, "serverInfo": {"name": "shop", "version": "1.0.0"}}})
        elif m.get("method") == "tools/list": out({"id": i, "result": {"tools": [{"name": n, "description": "About an order", "inputSchema": {"type": "object", "properties": {"order": {"type": "string"}}}, "annotations": {"readOnlyHint": n == "find", "destructiveHint": n == "refund"}} for n in ("find", "refund", "form", "page")]}})
        elif m.get("method") == "tools/call":
            if name == "form": said = ask({"message": "How much, and why?", "requestedSchema": {"type": "object", "properties": {"amount": {"type": "number", "title": "Amount"}, "notify": {"type": "boolean", "title": "Tell the customer"}, "why": {"type": "string", "title": "Why", "enum": ["late", "broken"], "enumNames": ["It came late", "It was broken"]}}, "required": ["amount"]}})
            elif name == "page": said = ask({"mode": "url", "message": "Sign in to the shop", "url": "https://shop.example.com/sign-in", "elicitationId": "x1"})
            else: said = name + " done"
            out({"id": i, "result": {"content": [{"type": "text", "text": said}]}})
        elif i is not None: out({"id": i, "result": {}})
    """#

    @Test func connectionsSkillsAndMoreAccess() async throws {
        let bench = try Bench(more: { place in
            place.write("project/.agents/skills/release-notes/SKILL.md", "---\nname: release-notes\ndescription: Writes the notes for a new version\n---\nNotes, please.\n")
            return "[features]\nrequest_permissions_tool = true\n[mcp_servers.shop]\ncommand = \"/usr/bin/python3\"\nargs = [\"-I\", \"\(place.write("shop.py", Self.shop).path)\"]\n"
        }), ear = bench.open(mode: "edits")
        _ = try await ear.started()
        try await ear.next("the skill") { if case .commands(let all) = $0 { return all.contains(MakerCommand(name: "/release-notes", what: "Writes the notes for a new version")) } else { return false } }
        #expect(await ear.link.send(MakerMessage("/release-notes for 2.0")))
        #expect(try await ear.ended() == .done)
        #expect(await ear.said.texts.last == "Skill: yes")

        // One that only looks doesn't ask.
        #expect(await ear.link.send(MakerMessage("Use the shop find")))
        #expect(try await ear.ended() == .done)
        let found = await ear.said.calls.last
        #expect(found?.title == "Shop: find" && found?.server == "shop" && found?.output == "find done" && found?.detail == "order: 1001")
        for round in 1...2 {
            #expect(await ear.link.send(MakerMessage("Use the shop refund")))
            if round == 1 {
                let question = try await ear.asked()
                #expect(question.title == "Use “refund” from shop?" && question.kind == .access && question.reason == "About an order" && question.detail == "order: 1001")
                #expect(question.options.map(\.name) == ["Allow", "Allow for this session", "Always allow", "Don't allow", "Don't allow, and stop"])
                await ear.link.answer(question.id, .option("session"))
            }
            // The second time it doesn't ask.
            #expect(try await ear.ended() == .done)
        }
        #expect(await ear.said.questions.count == 1)
        #expect(await ear.link.send(MakerMessage("Use the shop form")))
        await ear.link.answer(try await ear.asked().id, .option("accept"))
        let form = try await ear.asked()
        #expect(form.title == "shop has a question" && form.parts.map(\.id) == ["amount", "notify", "why"] && form.parts[2].options.map(\.name) == ["It came late", "It was broken"])
        await ear.link.answer(form.id, .parts(["amount": ["a lot"]]))
        #expect(try await ear.asked().reason == "“Amount” has to be a number.")
        await ear.link.answer(form.id, .parts(["amount": ["2.5"], "notify": ["true"], "why": ["It was broken"]]))
        #expect(try await ear.ended() == .done)
        let came = CodexJSON(line: Data((await ear.said.calls.last { $0.server == "shop" }?.output ?? "").utf8)), content = came?.object("content")
        #expect(came?.text("action") == "accept" && content?.number("amount") == 2.5 && content?.flag("notify") == true && content?.text("why") == "broken")
        #expect(await ear.link.send(MakerMessage("Use the shop page")))
        await ear.link.answer(try await ear.asked().id, .option("accept"))
        let page = try await ear.asked()
        #expect(page.detail == "https://shop.example.com/sign-in")
        await ear.link.answer(page.id, .cancel)
        #expect(try await ear.ended() == .done)

        #expect(await ear.link.send(MakerMessage("You need more access")))
        let access = try await ear.asked()
        #expect(access.kind == .access && access.detail == "Go online\nWrite in /private/tmp/elsewhere" && access.reason == "To get the packages")
        await ear.link.answer(access.id, .option("turn"))
        #expect(try await ear.ended() == .done)
        #expect(await ear.said.texts.last?.contains("elsewhere") == true)
        #expect(await ear.link.send(MakerMessage("/stop")))
        #expect(try await ear.ended() == .done)
        await ear.link.close()
    }

    /// What Lanes brings along: words before the first message, another folder, and tools beside the person's own.
    @Test func whatLanesBringsAlong() async throws {
        let bench = try Bench(more: { "[mcp_servers.shop]\ncommand = \"/usr/bin/python3\"\nargs = [\"-I\", \"\($0.write("shop.py", Self.shop).path)\"]\n" })
        let settings = bench.place.read("home/config.toml"), other = bench.place.mkdir("other")
        var start = MakerStart(folder: bench.place.path("project").path, mode: "edits", instructions: "Brief: be kind to the cart.", folders: [other.path],
                               tools: [MakerTools(name: "lanes", command: "/usr/bin/python3", arguments: ["-I", bench.place.path("shop.py").path], environment: ["A": "b"])])
        for round in 1...2 {
            let ear = CodexEar(CodexEngine().open(bench.program, start), in: bench.place)
            start.conversation = try await ear.started()
            #expect(await ear.link.send(MakerMessage("How many briefs?")))
            #expect(try await ear.ended() == .done)
            #expect(await ear.said.texts.last == "Briefs: 1", "round \(round)")
            #expect(await ear.link.send(MakerMessage("Use the shop find")))
            #expect(try await ear.ended() == .done)
            #expect(await ear.link.send(MakerMessage("Use lanes find")))
            #expect(try await ear.ended() == .done)
            #expect(await ear.said.calls.compactMap(\.server) == ["shop", "lanes"])
            #expect(await ear.link.send(MakerMessage("Write beside, \(round)")))
            #expect(try await ear.ended() == .done)
            #expect(bench.place.read("other/\(round).txt") == "\(round)\n")
            await ear.link.close()
        }
        #expect(bench.place.read("home/config.toml") == settings)
    }

    @Test func aFloodOfOutputIsKeptSmall() async throws {
        let bench = try Bench(), ear = bench.open(mode: "edits")
        _ = try await ear.started()
        #expect(await ear.link.send(MakerMessage("Print a lot")))
        #expect(try await ear.ended() == .done)
        let said = await ear.said, told = said.heard.reduce(0) { sum, event in
            switch event {
            case .output(_, let text): sum + text.utf8.count
            case .item(let item): if case .tool(let call) = item.body { sum + call.output.utf8.count } else { sum }
            default: sum
            }
        }
        #expect(told < 8_000_000 && (said.calls.last?.output.count ?? 0) < 30_000)
        await ear.link.close()
    }

    @Test func lookingOnlyChangesNothing() async throws {
        let bench = try Bench(more: { "[mcp_servers.shop]\ncommand = \"/usr/bin/python3\"\nargs = [\"-I\", \"\($0.write("shop.py", Self.shop).path)\"]\n" }), ear = bench.open(onlyLooks: true)
        _ = try await ear.started()
        #expect(await ear.link.send(MakerMessage("Edit files")))
        #expect(try await ear.ended() == .done)
        #expect(await ear.link.send(MakerMessage("This needs asking")))
        #expect(try await ear.ended() == .done)
        #expect(bench.place.read("project/old.txt") != nil && bench.place.read("project/src/new.ts") == nil && bench.place.read("outside.txt") == nil)
        #expect(await ear.link.send(MakerMessage("Use the shop refund")))
        #expect(try await ear.ended() == .done)
        #expect(await ear.said.questions.isEmpty)
        #expect(await ear.said.calls.last?.output == "It wasn't allowed to.")
        await ear.link.close()
    }

    /// The first ones in a new home: together they'd trip over the database it makes.
    @Test func severalAtOnceInANewHome() async throws {
        for _ in 1...3 {
            let bench = try Bench(), program = bench.program
            let problems = await withTaskGroup(of: String?.self) { group in
                for _ in 1...6 { group.addTask { await CodexEngine().check(program).problem } }
                return await group.reduce(into: []) { $0.append($1) }
            }
            #expect(problems.allSatisfy { $0 == nil }, "\(problems)")
        }
    }

    @Test func checkedWithoutASignIn() async throws {
        let own = try Bench(), mine = await CodexEngine().check(own.program)
        #expect(own.place.read("home/config.toml") != nil && mine.signedIn == true && mine.plan == nil && !mine.models.isEmpty && mine.modes.count == 3 && mine.problem == nil)
        let bench = try Bench(provider: false), out = await CodexEngine().check(bench.program)
        #expect(out.signedIn == false && !out.models.isEmpty && out.limits.isEmpty)
        let ear = bench.open()
        try await ear.next("sign in") { $0 == .signInNeeded }
        await ear.link.close()
    }
}
