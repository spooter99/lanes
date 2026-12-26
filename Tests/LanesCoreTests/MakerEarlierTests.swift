import Foundation
import Testing
@testable import LanesCore

/// Conversations begun outside Lanes: listing them and reading one, without changing anything.
@Suite("Earlier conversations of other makers", .serialized) struct MakerEarlierTests {
    private static let demo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("scripts/demo")

    /// A home where the demo's stand-ins had conversations of their own.
    private func home() async throws -> TempDir {
        let place = TempDir("earlier")
        let made = try await ProcessRunner.run("/usr/bin/python3", ["-c", "import sys; sys.path.insert(0, sys.argv[1]); sys.dont_write_bytecode = True; from earlier import write; write(sys.argv[2])", Self.demo.path, place.url.path], environment: ["PATH": "/usr/bin:/bin"]).get()
        #expect(made.exitCode == 0, "\(made.stderrText)")
        return place
    }

    private func program(_ maker: Maker, _ place: TempDir) -> MakerProgram {
        MakerProgram(maker: maker, path: Self.demo.appendingPathComponent(maker.command).path, environment: ["HOME": place.url.path, "PATH": "/usr/bin:/bin", "DEMO_CODEX_PACE": "0.02", "DEMO_GROK_PACE": "0.02", "DEMO_AGY_PACE": "0.02"])
    }

    private func files(_ place: TempDir) -> [String: Data] {
        var out: [String: Data] = [:]
        for case let name as String in FileManager.default.enumerator(atPath: place.url.path) ?? .init() { out[name] = FileManager.default.contents(atPath: place.url.path + "/" + name) }
        return out
    }

    private func words(_ past: MakerPast) -> [String] {
        past.items.compactMap { switch $0.body { case .user(let text, _): "You: " + text; case .text(let text): text; default: nil } }
    }

    @Test func codexListsWhatAPersonBeganAndReadsOne() async throws {
        let place = try await home(), program = program(.codex, place), engine = CodexEngine(), before = files(place)
        let list = try #require(await engine.earlier(program))
        // In a terminal, an editor and by a script; by its name, else by the first thing said.
        #expect(list.map(\.title) == ["Stop orders from arriving twice", "The bars in this chart overlap on a phone. Can you fix it?", "Weekly package updates", "Summarise the changes since the last tag", "Checkout copy, second try"])
        #expect(list[0].folder == place.path("projects/api").path && abs(list[0].lastActive.timeIntervalSinceNow + 95 * 60) < 60)
        let past = await engine.past(list[0], program)
        #expect(past.trouble == nil && !past.isCut && past.isOpenElsewhere == false)
        #expect(words(past).first == "You: Why do some orders arrive twice?" && words(past).last?.contains("All 14 tests pass") == true)
        #expect(past.items.compactMap { if case .tool(let call) = $0.body { return call.output } else { return nil } }.last == "14 passed")
        #expect(past.items.allSatisfy { $0.maker == .codex && $0.date.map { $0 < Date().addingTimeInterval(-60) } == true })
        // A picture that went with a message.
        let pictured = await engine.past(list[1], program)
        #expect(pictured.items.contains { if case .user(_, let images) = $0.body { return images.count == 1 } else { return false } })
        // A long one, a page at a time, whole and in order.
        let long = await engine.past(list[2], program)
        #expect(!long.isCut && words(long).count == 320 && words(long)[0].hasPrefix("You: Update number 1:") && words(long)[318].hasPrefix("You: Update number 160:"))
        #expect(Set(long.items.map(\.id)).count == long.items.count)
        #expect(await engine.past(list[4], program).trouble == .gone)
        #expect(files(place) == before)
    }

    @Test(arguments: [Maker.grok, .google]) func agentsOverACPListAndReplay(_ maker: Maker) async throws {
        let place = try await home(), program = program(maker, place), engine = ACPEngine(), before = files(place)
        let list = try #require(await engine.earlier(program))
        #expect(list.map(\.title) == (maker == .grok ? ["Names for the loyalty program", "Compare three queue libraries"] : ["Turn the interview notes into a summary", "Alt texts for the product photos"]))
        let past = await engine.past(list[0], program), again = await engine.past(list[0], program)
        #expect(past.trouble == nil && words(past).count == (maker == .grok ? 4 : 2) && words(past)[0].hasPrefix("You: "))
        #expect(past.items.allSatisfy { $0.maker == maker && $0.date == list[0].lastActive })
        // The same names each time: reading it again doesn't double anything.
        #expect(past.items == again.items && Set(past.items.map(\.id)).count == past.items.count)
        #expect(await engine.past(MakerConversation(id: UUID().uuidString, title: "Gone", folder: "/tmp", lastActive: Date()), program).trouble == .gone)
        #expect(files(place) == before)
        // Signed out, it doesn't say.
        var out = program
        out.environment["DEMO_\(maker == .grok ? "GROK" : "AGY")_SIGNED_OUT"] = "1"
        #expect(await engine.earlier(out) == nil)
    }

    @Test func manyPagesAreJoined() async throws {
        let place = TempDir("earlier-many")
        for number in 0..<130 {
            place.write(".codex-stand-in/stand-in-threads/t\(number).json", #"{"cwd": "/w", "turns": [{"id": "a", "items": [{"type": "userMessage", "id": "i", "content": [{"type": "text", "text": "Number \#(number)"}]}]}], "used": 1, "updated": \#(2_000_000 - number)}"#)
            place.write(".agy-stand-in/s\(number).json", #"{"cwd": "/w", "updated": \#(2_000_000 - number), "title": "Number \#(number)", "said": [{"sessionUpdate": "user_message_chunk", "content": {"type": "text", "text": "Hi"}}]}"#)
        }
        #expect(await CodexEngine().earlier(program(.codex, place))?.map(\.title) == (0..<130).map { "Number \($0)" })
        #expect(await ACPEngine().earlier(program(.google, place))?.map(\.title) == (0..<130).map { "Number \($0)" })
    }

    @Test func aProgramThatDoesntAnswerIsntAnEmptyList() async throws {
        let place = TempDir("earlier-none"), file = place.write("codex", "#!/bin/sh\nexit 3\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        for maker in Maker.others {
            let program = MakerProgram(maker: maker, path: file.path, environment: [:])
            #expect(await MakerEngines.engine(for: maker)?.earlier(program) == nil)
            guard case .failed? = await MakerEngines.engine(for: maker)?.past(MakerConversation(id: "a", title: "", folder: "/", lastActive: Date()), program).trouble else { Issue.record("\(maker) said nothing"); continue }
        }
    }

    @Test func helpersAndEmptyThreadsAreLeftOut() {
        func one(_ more: [String: Any]) -> MakerConversation? {
            CodexLink.conversation(CodexJSON(["id": "t", "cwd": "/w/shop", "preview": "Fix it\nand more", "updatedAt": 100, "ephemeral": false].merging(more) { $1 }))
        }
        #expect(one([:]) == MakerConversation(id: "t", title: "Fix it", folder: "/w/shop", lastActive: Date(timeIntervalSince1970: 100)))
        #expect(one(["name": "Its name", "recencyAt": 90])?.title == "Its name" && one(["recencyAt": 90])?.lastActive == Date(timeIntervalSince1970: 90))
        #expect(one(["parentThreadId": "p"]) == nil && one(["threadSource": "subagent"]) == nil && one(["ephemeral": true]) == nil && one(["preview": ""]) == nil)
        #expect(one(["preview": "<environment>x</environment>"])?.title == "shop")
        #expect(one(["preview": Handover.message([], to: .codex, folder: "/w/shop", words: "Go on")])?.title == "Go on")
    }

    @Test func whatAnEditorAddsIsntThePersonsWords() {
        let sent = "# Context from my IDE setup:\n\n## Active file: src/cart.ts\n\n## My request for Codex:\nRound it once\n"
        let items = MakerPast.tidy([ChatItem(id: "1", body: .user(text: sent, images: [])), ChatItem(id: "2", body: .user(text: "", images: []))], of: .codex, at: Date(timeIntervalSince1970: 5))
        #expect(items == [ChatItem(id: "1", date: Date(timeIntervalSince1970: 5), body: .user(text: "Round it once", images: []), maker: .codex)])
        var call = ToolCall(kind: .command, title: "yes", detail: "")
        call.output = String(repeating: "y", count: 1_000_000)
        guard case .tool(let kept)? = MakerPast.tidy([ChatItem(id: "3", body: .tool(call))], of: .codex, at: Date()).first?.body else { Issue.record("no step"); return }
        #expect(kept.output.utf8.count < MakerPast.mostOutput && kept.state == .done)
        // Of a very long one the latest part is kept, and at least the last thing said.
        var past = MakerPast(items: (0..<10).map { ChatItem(id: "\($0)", body: .text(String(repeating: "x", count: 800))) })
        past.shorten(to: 3_500)
        #expect(past.items.map(\.id) == ["7", "8", "9"] && past.isCut)
        past.shorten(to: 10)
        #expect(past.items.map(\.id) == ["9"])
        var short = MakerPast(items: past.items)
        short.shorten()
        #expect(short.items == past.items && !short.isCut)
    }

    /// Lines as Grok 1.0.77 writes them, shortened.
    @Test func groksOwnRecordIsReadWithItsTimes() throws {
        let place = TempDir("grok-record"), id = "01a2aef0-be9a-7580-ae87-d0122bff8543"
        func line(_ at: Int, _ update: String) -> String { #"{"timestamp":\#(at),"method":"session/update","params":{"sessionId":"\#(id)","update":\#(update),"_meta":{"agentTimestampMs":\#(at)250}}}"# + "\n" }
        place.write(".grok/sessions/%2Fw%2Fshop/\(id)/updates.jsonl",
                    line(1_798_231_343, #"{"sessionUpdate":"user_message_chunk","content":{"type":"text","text":"Look at it"}}"#)
                    + line(1_798_231_344, #"{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"First "}}"#) + line(1_798_231_344, #"{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"words."}}"#)
                    + line(1_798_231_345, #"{"sessionUpdate":"tool_call","toolCallId":"c1","title":"Read `a.txt`","kind":"read","status":"pending","locations":[{"path":"/w/shop/a.txt"}]}"#)
                    + line(1_798_231_346, #"{"sessionUpdate":"tool_call_update","toolCallId":"c1","status":"completed","content":[{"type":"content","content":{"type":"text","text":"hi"}}]}"#)
                    + "half a li\n" + line(1_798_231_400, #"{"sessionUpdate":"user_message_chunk","content":{"type":"text","text":"And now?"}}"#))
        let all = try #require(GrokSessions.all(["HOME": place.url.path])), folder = try #require(GrokSessions.folder(of: id, in: all))
        #expect(GrokSessions.all(["HOME": "/nowhere", "GROK_HOME": place.path(".grok").path]) == all && GrokSessions.all(["HOME": "/nowhere"]) == nil && GrokSessions.folder(of: "..", in: all) == nil && GrokSessions.folder(of: "x", in: all) == nil)
        let conversation = MakerConversation(id: id, title: "", folder: "/w/shop", lastActive: Date()), past = GrokSessions.past(conversation, in: folder)
        #expect(words(past) == ["You: Look at it", "First words.", "You: And now?"] && past.isOpenElsewhere == false && !past.isCut)
        #expect(past.items.first?.date == Date(timeIntervalSince1970: 1_798_231_343.25) && past.items.last?.date == Date(timeIntervalSince1970: 1_798_231_400.25))
        // Times that no clock ever showed.
        place.write(".grok/sessions/%2Fw/odd/updates.jsonl", ["1e300", "-1e300", "1e18"].enumerated().map { n, at in
            #"{"timestamp":\#(at),"method":"session/update","params":{"sessionId":"\#(id)","update":{"sessionUpdate":"\#(n == 0 ? "tool_call" : "tool_call_update")","toolCallId":"c","title":"Run","kind":"execute","status":"\#(n == 2 ? "completed" : "in_progress")"}}}"# + "\n" }.joined())
        #expect(GrokSessions.past(conversation, in: place.path(".grok/sessions/%2Fw/odd")).items.map(\.date) == [conversation.lastActive])
        let end = GrokSessions.past(conversation, in: folder, most: 260)
        #expect(end.isCut && words(end) == ["You: And now?"])
    }

    /// Grok is only asked to open one when it keeps none itself: that would change it, and make it look used just now.
    @Test func whatGrokDoesntHaveIsntOpened() async throws {
        let place = TempDir("grok-gone"), ran = place.path("ran").path, file = place.write("grok", "#!/bin/sh\ntouch '\(ran)'\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        _ = place.mkdir(".grok/sessions/%2Fw/empty")
        _ = place.mkdir(".grok/sessions/%2Fw/pipe")
        #expect(mkfifo(place.path(".grok/sessions/%2Fw/pipe/updates.jsonl").path, 0o600) == 0)
        func past(_ id: String) async -> MakerPast.Trouble? {
            await ACPEngine().past(MakerConversation(id: id, title: "", folder: "/w", lastActive: Date()), MakerProgram(maker: .grok, path: file.path, environment: ["HOME": place.url.path])).trouble
        }
        #expect(await past("gone") == .gone)
        for id in ["empty", "pipe"] { #expect(await past(id) == .failed("Grok's record of it couldn't be read.")) }
        #expect(!FileManager.default.fileExists(atPath: ran))
    }

    @Test func whoHasAFileOpen() async throws {
        let place = TempDir("open-file"), file = place.write("thread.jsonl", "a\n").path, holder = Process()
        (holder.executableURL, holder.arguments, holder.standardOutput) = (URL(fileURLWithPath: "/usr/bin/tail"), ["-f", file], FileHandle.nullDevice)
        #expect(!OpenFile.isOpen(file, by: "tail", besides: 0))
        try holder.run()
        defer { holder.terminate() }
        for _ in 0..<200 where !OpenFile.isOpen(file, by: "tail", besides: 0) { try await Task.sleep(nanoseconds: 20_000_000) }
        #expect(!OpenFile.isOpen(place.write("other.jsonl", "").path, by: "tail", besides: 0))
        // Lanes' own programs don't count, nor does another kind of program.
        #expect(!OpenFile.isOpen(file, by: "tail") && OpenFile.isOpen(file, by: "tail", besides: 0) && !OpenFile.isOpen(file, by: "codex", besides: 0))
    }
}

extension MakerEarlierTests {
    /// A program of the maker's that has a file open and that Lanes didn't start.
    private func hold(_ file: String, as name: String, in place: TempDir) throws -> Int32 {
        // (A copy of one of the Mac's own programs only runs once it's signed again.)
        let program = place.path(name).path, shell = Process(), out = Pipe()
        try FileManager.default.copyItem(atPath: "/usr/bin/tail", toPath: program)
        (shell.executableURL, shell.arguments, shell.standardOutput) = (URL(fileURLWithPath: "/bin/sh"), ["-c", "/usr/bin/codesign -f -s - \"$0\" >/dev/null 2>&1; \"$0\" -f \"$1\" >/dev/null 2>&1 & echo $!", program, file], out)
        try shell.run()
        let pid = Int32(String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        shell.waitUntilExit()
        return pid
    }

    /// Carried on here once, and opened in a terminal since: the person hears that, whichever way it's picked up again.
    @Test func oneThatsOpenElsewhereSaysSoWhenItGoesOnHere() async throws {
        let place = TempDir("held"), id = UUID().uuidString.lowercased(), said = "has this conversation open somewhere else too"
        let file = place.write(".codex-stand-in/stand-in-threads/\(id).json", #"{"cwd":"/","turns":[],"used":1,"name":null,"source":"cli","updated":1,"lost":false}"#).path
        func open(_ maker: Maker) -> any MakerLink {
            let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            let program = MakerProgram(maker: maker, path: root.appendingPathComponent("scripts/demo/\(maker.command)").path, environment: ["PATH": "/usr/bin:/bin", "HOME": place.url.path])
            return maker == .codex ? CodexEngine().open(program, MakerStart(folder: "/", conversation: id)) : ACPEngine().open(program, MakerStart(folder: "/", conversation: id))
        }
        func hears(_ link: any MakerLink) async -> Bool {
            let end = Task { try? await Task.sleep(nanoseconds: 4_000_000_000); await link.close() }
            defer { end.cancel() }
            for await event in link.events { if case .notice(let words) = event, words.contains(said) { await link.close(); return true } }
            return false
        }
        #expect(await !hears(open(.codex)))
        let codex = try hold(file, as: "codex", in: place)
        defer { kill(codex, SIGKILL) }
        for _ in 0..<200 where !OpenFile.isOpen(file, by: "codex") { try await Task.sleep(nanoseconds: 20_000_000) }
        #expect(await hears(open(.codex)))
        let events = place.write(".grok/sessions/%2F/\(id)/events.jsonl", "").path
        _ = place.write(".grok/sessions/%2F/\(id)/updates.jsonl", "")
        let grok = try hold(events, as: "grok", in: place)
        defer { kill(grok, SIGKILL) }
        for _ in 0..<200 where !OpenFile.isOpen(events, by: "grok") { try await Task.sleep(nanoseconds: 20_000_000) }
        #expect(await hears(open(.grok)))
    }
}

/// The real programs, opted in to as in `CodexRealTests` and `ACPRealTests`: what they saved is listed and read, and
/// stays as it was, also while another program has it open.
@Suite("Earlier conversations: the real programs", .serialized) struct MakerEarlierRealTests {
    private func said(_ past: MakerPast) -> [String] {
        past.items.compactMap { switch $0.body { case .user(let text, _): "You: " + text; case .text(let text): text; default: nil } }
    }

    /// Everything under a folder but logs and databases' own notes.
    private func threads(_ folder: URL) -> [String: Data] {
        var out: [String: Data] = [:]
        for case let name as String in FileManager.default.enumerator(atPath: folder.path) ?? .init() where name.hasSuffix(".jsonl") && !name.contains("logs/") { out[name] = FileManager.default.contents(atPath: folder.path + "/" + name) }
        return out
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["LANES_TEST_CODEX"] != nil), .timeLimit(.minutes(2))) func codex() async throws {
        let bench = try CodexRealTests.Bench(), ear = bench.open(mode: "never"), id = try await ear.started()
        #expect(await ear.link.send(MakerMessage("Look around")))
        #expect(try await ear.ended() == .done)
        // Still open there, as if in Codex's own app.
        let engine = CodexEngine(), list = try #require(await engine.earlier(bench.program)), before = threads(bench.place.path("home"))
        #expect(list.map(\.id) == [id] && list.map(\.title) == ["Look around"] && !before.isEmpty)
        let past = await engine.past(list[0], bench.program)
        #expect(said(past) == ["You: Look around", "That's **all** there is."] && past.trouble == nil && !past.isCut)
        #expect(threads(bench.place.path("home")) == before)
        let file = try #require(before.keys.first { $0.contains(id) })
        #expect(OpenFile.isOpen(bench.place.path("home/" + file).path, by: "codex", besides: 0))
        // The one that has it isn't disturbed; and once it's closed, what's written carries the same thread on.
        #expect(await ear.link.send(MakerMessage("Hello")))
        #expect(try await ear.ended() == .done)
        await ear.link.close()
        #expect(!OpenFile.isOpen(bench.place.path("home/" + file).path, by: "codex", besides: 0))
        let on = bench.open(conversation: id)
        #expect(try await on.started() == id)
        #expect(await on.link.send(MakerMessage("Hello again")))
        #expect(try await on.ended() == .done)
        await on.link.close()
        #expect(said(await engine.past(list[0], bench.program)).filter { $0.hasPrefix("You: ") } == ["You: Look around", "You: Hello", "You: Hello again"])
        #expect(await engine.past(MakerConversation(id: "01999999-0000-7000-8000-000000000000", title: "", folder: "/", lastActive: Date()), bench.program).trouble == .gone)
    }

    @Test(.enabled(if: ACPRealTests.grok != nil), .timeLimit(.minutes(2))) func grok() async throws { try await agent(.grok, ACPRealTests.grok!) }
    @Test(.enabled(if: ACPRealTests.agy != nil), .timeLimit(.minutes(2))) func antigravity() async throws { try await agent(.google, ACPRealTests.agy!) }

    private func agent(_ maker: Maker, _ path: String) async throws {
        let stage = try ACPRealTests.Stage(), program = stage.program(maker, path), engine = ACPEngine()
        try stage.plays(["Look": [["say": "Let me look.", "call": "read_file", "args": [maker == .grok ? "target_file" : "Path": stage.project + "/src/cart.ts"]], ["say": "It rounds."]]])
        let one = ACPFollowed(program, MakerStart(folder: stage.project))
        one.answers = { .option($0.options.first?.id ?? "") }
        try await one.turn("Look at the cart")
        let id = try #require(one.chat.started.last), list = try #require(await engine.earlier(program)), home = stage.root.appendingPathComponent("home"), before = threads(home)
        #expect(list.map(\.id) == [id], "\(list) \(id)")
        #expect(list[0].folder == ProjectKey.realPath(URL(fileURLWithPath: stage.project)).path && abs(list[0].lastActive.timeIntervalSinceNow) < 120)
        // Read while the first program still has it.
        let past = await engine.past(list[0], program)
        #expect(past.trouble == nil && said(past).first == "You: Look at the cart" && said(past).last?.hasSuffix("It rounds.") == true)
        #expect(past.items.contains { if case .tool(let call) = $0.body { return call.kind == .read && call.state == .done } else { return false } })
        #expect(threads(home) == before)
        // Reading doesn't make it look used just now.
        #expect(await engine.earlier(program)?.first?.lastActive == list[0].lastActive)
        if maker == .grok, let folder = GrokSessions.all(program.environment).flatMap({ GrokSessions.folder(of: id, in: $0) }) { #expect(OpenFile.isOpen(folder.appendingPathComponent("events.jsonl").path, by: "grok", besides: 0)) }
        try await one.turn("Look again")
        #expect(one.chat.ends.last == .done)
        await one.link.close()
        let next = ACPFollowed(program, MakerStart(folder: stage.project, conversation: id))
        try await next.turn("Look once more")
        #expect(next.chat.started == [id] && next.chat.notices.isEmpty)
        await next.link.close()
        #expect(said(await engine.past(list[0], program)).filter { $0.hasPrefix("You: ") } == ["You: Look at the cart", "You: Look again", "You: Look once more"])
        #expect(await engine.past(MakerConversation(id: "01999999-0000-7000-8000-000000000000", title: "", folder: stage.project, lastActive: Date()), program).trouble == .gone)
    }
}
