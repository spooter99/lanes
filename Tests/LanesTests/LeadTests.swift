import Foundation
import Testing
@testable import Lanes
@testable import LanesCore
@testable import LanesTools

/// The tools as the agent's program has them: the real `lanes-tools`, with what it was started with.
@MainActor
private final class Agent {
    private final class Here {}
    static let helper = Bundle(for: Here.self).bundleURL.deletingLastPathComponent().appendingPathComponent("lanes-tools").path
    private let process: LineProcess
    private var answers: [Int: [String: Any]] = [:], number = 0, over = false

    init(_ tools: MakerTools) throws {
        process = LineProcess(tools.command, tools.arguments, environment: tools.environment, folder: "/")
        try process.start()
        Task { [weak self, lines = process.lines] in
            for await line in lines {
                guard let one = try? JSONSerialization.jsonObject(with: line) as? [String: Any], let id = one["id"] as? Int else { continue }
                self?.answers[id] = one
            }
            self?.over = true
        }
    }

    func use(_ tool: String, _ arguments: [String: Any] = [:]) async -> (words: String, failed: Bool) {
        number += 1
        let id = number
        process.send(["jsonrpc": "2.0", "id": id, "method": "tools/call", "params": ["name": tool, "arguments": arguments]])
        while answers[id] == nil, !over { try? await Task.sleep(nanoseconds: 10_000_000) }
        guard let result = answers[id]?["result"] as? [String: Any] else { return ("", true) }
        return ((result["content"] as? [[String: Any]])?.first?["text"] as? String ?? "", result["isError"] as? Bool ?? false)
    }

    func close() async { await process.close() }
}

/// The id a tool's answer names.
private func chatId(_ words: String) -> String { words.firstMatch(of: #/\(chat ([0-9a-f]{8})\)/#).map { String($0.1) } ?? "" }

@MainActor
@Suite("A project's agent and its chats", .serialized) struct LeadTests {
    /// A project that Codex leads, with Grok for its chats, and the lead's tools.
    private func led(_ home: TestHome, _ change: (inout LanesProject) -> Void = { _ in }) async throws -> (AppModel, PretendMaker, LanesProject, UUID, PretendMaker.Link, Agent) {
        let (model, pretend) = try await home.openWithMakers(helper: Agent.helper)
        var project = LanesProject(name: "Shop", folders: [home.project.path], lead: .init(maker: .codex), worker: .init(maker: .grok))
        change(&project)
        #expect(model.addProject(project))
        let lead = try #require(model.startChat(in: project, message: "Hello", lead: true)), link = pretend.last
        try await wait("the lead answers") { model.isQuiet(lead) && link.heard.count == 1 }
        return (model, pretend, try #require(model.project(project.id)), lead, link, try Agent(#require(link.start.tools.first)))
    }

    @Test func itStartsChatsAndHearsWhatCameOfThem() async throws {
        let home = try TestHome(), (model, pretend, project, lead, link, agent) = try await led(home)
        #expect(link.start.tools.count == 1 && link.start.tools[0].name == "lanes" && link.start.tools[0].allowed == ToolList.reading && link.start.instructions?.contains("you lead this project") == true)
        let ready = await agent.use("list_agents").words
        #expect(ready.contains("- Codex is ready. Models:\n  - big") && ready.contains("- Gemini isn't installed.") && ready.hasSuffix("usual agent for chats: Grok."))
        #expect(await agent.use("list_chats").words == "The project has no chats yet.")

        pretend.holds = true
        let begun = await agent.use("start_chat", ["title": "Checkout totals", "task": "Fix the rounding"])
        #expect(begun.words.hasPrefix("Started “Checkout totals” (chat ") && !begun.failed)
        let chat = try #require(model.records.first { $0.id.short == chatId(begun.words) })
        #expect(chat.maker == .grok && chat.project == project.id && model.title(of: chat.id) == "Checkout totals")
        // What the person looks at stays.
        #expect(model.selectedSessions == [lead])
        let work = pretend.last
        try await wait("it has its task") { work.heard.map(\.text) == [LeadWords.message("Fix the rounding")] && model.activity(of: chat.id) == .working }
        #expect(work.start.tools.isEmpty && work.start.instructions?.contains("one piece of this project's work") == true)
        #expect(await agent.use("list_chats").words.contains("[\(chat.id.short)] Checkout totals\n  Grok (big), working"))

        work.say(.item(ChatItem(id: "w1", body: .text("Rounded once, at the end."))), .ended(.done))
        try await wait("the lead hears it") { link.heard.count == 2 }
        let report = try #require(ProjectReport.read(link.heard[1].text))
        #expect(report.lines == [.init(chat: chat.id.short, title: "Checkout totals", what: .finished, words: "Rounded once, at the end.")])
        // In its chat it's news, not the person's words, and nothing of it is left to be written.
        try await wait("the lead is done") { model.isQuiet(lead) }
        #expect(await model.allItems(lead).map(\.body).contains(.note(.report(report))) && !model.chat(lead).pending.contains { ProjectReport.read($0.text) != nil } && model.chat(lead).draft.isEmpty)
        #expect(await model.allItems(lead).filter { if case .user = $0.body { return true } else { return false } }.count == 1)

        // A follow-up goes to the same chat. Read with a tool, its answer isn't told as well.
        #expect(await agent.use("message_chat", ["chat": chat.id.short, "message": "Add a test"]).words == "Sent. “Checkout totals” is on it, and Lanes tells you here when it's done.")
        try await wait("it goes on") { work.heard.last?.text == LeadWords.message("Add a test") }
        work.say(.item(ChatItem(id: "w2", body: .text("Added."))), .ended(.done))
        try await wait("it's done") { model.isQuiet(chat.id) }
        #expect(await agent.use("read_chat", ["chat": chat.id.short]).words == "“Checkout totals”, Grok, done. Its agent said:\n\nAdded.")
        try await Task.sleep(nanoseconds: 3_200_000_000)
        #expect(link.heard.count == 2)
        #expect(await agent.use("read_chat", ["chat": "Checkout totals", "everything": true]).words.contains("The project's agent: Add a test\n\nGrok: Added."))
        #expect(await agent.use("resolve_chat", ["chat": chat.id.short]).words == "“Checkout totals” is marked as done with." && model.record(chat.id)?.resolved == true)
        #expect(await agent.use("list_chats").words == "No open chats. 1 is marked as done with.")
        await agent.close()
        model.prepareToQuit()
    }

    @Test func itKnowsWhoseWorkIsntInTheProjectYet() async throws {
        let home = try TestHome()
        try home.makeGitProject()
        let (model, pretend, project, lead, link, agent) = try await led(home)
        #expect(link.start.folder == home.project.path && model.together.runs.isEmpty)
        pretend.holds = true
        let begun = await agent.use("start_chat", ["title": "Checkout totals", "task": "Fix the rounding"]).words
        #expect(begun.contains("with Grok, in its own copy of the project."))
        let chat = try #require(model.records.first { $0.id.short == chatId(begun) }?.id)
        try await wait("it's at it") { pretend.links.count == 2 && pretend.last.heard.count == 1 }
        let work = pretend.last, copy = try #require(model.together.run(of: chat)?[seat: chat]?.copy)
        #expect(work.start.folder == copy.folder && copy.root.contains("/.claude/worktrees/grok-checkout-totals") && work.start.tools.isEmpty)
        #expect(await agent.use("start_chat", ["title": "Too soon", "task": "Go", "from_chat": chat.short]).words.contains("isn't done yet"))
        try home.write("cart.ts", "export const total = 2\n", in: copy.root)
        work.say(.item(ChatItem(id: "w1", body: .tool({ var call = ToolCall(kind: .edit, title: "Edit", detail: ""); (call.path, call.state, call.change) = (copy.root + "/cart.ts", .done, FileChange(path: copy.root + "/cart.ts", isNew: false, lines: [.init(.added, "2")])); return call }()))),
                 .item(ChatItem(id: "w2", body: .text("Rounded once."))), .ended(.done))
        try await wait("the lead hears it") { link.heard.count == 2 }
        #expect(link.heard[1].text.contains("1 file changed (+1) in its own copy") && link.heard[1].text.contains("until the person brings it in"))
        let listed = await agent.use("list_chats").words
        for part in ["1 file changed (+1): cart.ts", "Its work isn't in the project yet: 1 file (+1 −1)", copy.root, copy.branch, "the person's to do"] { #expect(listed.contains(part), "\(listed)") }
        #expect(await agent.use("read_chat", ["chat": chat.short]).words.contains("done.\nIts work isn't in the project yet"))
        // Only the person says it's done with before that.
        let refused = await agent.use("resolve_chat", ["chat": chat.short])
        #expect(refused.failed && refused.words.contains("The person brings it in") && model.record(chat)?.resolved == false)

        // The next piece needs that work now: it begins with it, in a copy of its own.
        let next = await agent.use("start_chat", ["title": "Tax", "task": "Add the tax", "agent": "codex", "from_chat": chat.short]).words
        #expect(next.contains("in a copy of its own with the work of “Checkout totals”"))
        let second = try #require(model.records.first { $0.id.short == chatId(next) }?.id)
        try await wait("it's at it too") { pretend.links.count == 3 && pretend.last.heard.count == 1 }
        #expect(home.read("cart.ts", in: pretend.last.start.folder) == "export const total = 2\n" && pretend.last.start.folder != copy.folder)
        #expect(await agent.use("start_chat", ["title": "None", "task": "Go", "from_chat": second.short]).failed)

        // The person brings it in, and it's done with.
        await model.act(.bringIn(more: false), on: chat)
        #expect(home.read("cart.ts") == "export const total = 2\n" && model.selectedSessions == [lead])
        #expect(await agent.use("list_chats").words.contains("Its work is in the project."))
        #expect(await !agent.use("resolve_chat", ["chat": chat.short]).failed)
        await model.act(.removeCopy, on: chat)
        #expect(await agent.use("message_chat", ["chat": chat.short, "message": "And the tests"]).words.contains("was removed, so it can only be read now. Start another chat"))
        #expect(model.project(project.id)?.conversation == lead)
        await agent.close()
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)
    }

    @Test func fourWorkAndTheOthersWaitTheirTurn() async throws {
        let home = try TestHome(), (model, pretend, project, lead, link, agent) = try await led(home)
        pretend.holds = true
        var ids: [UUID] = []
        for n in 1...6 {
            let said = await agent.use("start_chat", ["title": "Part \(n)", "task": "Do part \(n)"]).words
            #expect(said.contains(n <= 4 ? "Started “Part \(n)”" : "waits its turn: 4 chats are at work"))
            ids.append(try #require(model.records.first { $0.id.short == chatId(said) }?.id))
        }
        let links = { pretend.links.dropFirst() }
        #expect(links().count == 4 && model.chats(in: project).count == 6 && model.leadDesk.line.map(\.id) == [ids[4], ids[5]])
        #expect(await agent.use("list_chats").words.contains("Part 5\n  Grok, waits its turn"))
        // More for one in line goes with its task.
        #expect(await agent.use("message_chat", ["chat": ids[4].short, "message": "And tidy up"]).words.contains("still waits its turn"))
        // One is done: the next begins by itself.
        links()[1].say(.item(ChatItem(id: "a", body: .text("Done."))), .ended(.done))
        try await wait("the fifth") { links().count == 5 && links()[5].heard.map(\.text) == ["Do part 5", "And tidy up"].map(LeadWords.message) }
        #expect(model.leadDesk.line.map(\.id) == [ids[5]] && model.activity(of: ids[4]) == .working)
        #expect(ChatWords.line(model.record(ids[5])!, model.standing(model.record(ids[5])!), nil, model).text == "Waits its turn" && model.standing(model.record(ids[5])!) == .working)
        // Paused: nothing more starts, not even when there's room, and its agent can't start anything either.
        model.setPaused(project.id, true)
        links()[4].say(.item(ChatItem(id: "b", body: .text("Done."))), .ended(.done))
        try await wait("the fourth is done") { model.isQuiet(ids[3]) }
        #expect(await agent.use("start_chat", ["title": "Seven", "task": "Go"]).words.contains("paused this project"))
        #expect(links().count == 5 && model.leadDesk.line.count == 1 && model.newsWaiting(in: lead) == 0)
        links()[4].say(.began)
        try await wait("it goes on") { model.activity(of: ids[3]) == .working }
        model.setPaused(project.id, false)
        #expect(links().count == 5)
        // The person doesn't want to wait for the last, and says so there.
        model.sendMessage("Now, thanks", to: ids[5])
        try await wait("the sixth") { links().count == 6 && links()[6].heard.map(\.text) == [LeadWords.message("Do part 6"), "Now, thanks"] }

        // Waiting for them ends when one needs something, and that's told by the tool alone.
        links()[2].say(.asks(MakerQuestion(id: "q", kind: .command, title: "Run this command?", detail: "rm -r build")))
        let waited = await agent.use("wait_for_chats", ["minutes": 1]).words
        #expect(waited.contains("Part 2\n  Grok (big), waits for the person\n  Asks: rm -r build") && waited.contains("Still at work: “Part"))
        #expect(await agent.use("stop_chat", ["chat": ids[2].short]).words == "Stopped “Part 3”. What it did so far stays.")
        try await wait("it stops") { model.isQuiet(ids[2]) }
        // It knows of the first two from the tool, and it stopped the third itself: no news to tell.
        #expect(waited.contains("Part 1\n  Grok (big), done\n  Last words: Done."))
        try await Task.sleep(nanoseconds: 3_000_000_000)
        #expect(link.heard.count == 1 && model.leadDesk.books[project.id]?.news.isEmpty == true)
        await agent.close()
        model.prepareToQuit()
    }

    @Test func itOnlyReachesItsOwnProject() async throws {
        let home = try TestHome(), (model, pretend, project, lead, link, agent) = try await led(home)
        let other = LanesProject(name: "Other", folders: [home.project.path], worker: .init(maker: .grok))
        #expect(model.addProject(other))
        let secret = try #require(model.startChat(in: other, title: "Salaries", message: "Hm"))
        try await wait("it answers") { model.isQuiet(secret) }
        for tool in ["read_chat", "stop_chat", "resolve_chat"] {
            let said = await agent.use(tool, ["chat": secret.short])
            #expect(said.failed && said.words.contains("There's no chat"))
        }
        #expect(await agent.use("message_chat", ["chat": lead.short, "message": "me"]).failed)
        #expect(await !agent.use("list_chats").words.contains("Salaries"))
        #expect(await agent.use("message_chat", ["chat": "Salaries", "message": "x"]).failed)
        // Commands are the person's.
        let mine = await agent.use("start_chat", ["title": "Mine", "task": "Go"])
        try await wait("it answers") { model.records.contains { $0.id.short == chatId(mine.words) && model.isQuiet($0.id) } }
        #expect(await agent.use("message_chat", ["chat": chatId(mine.words), "message": "/logout"]).failed)
        // Neither is handing a chat to another company: that takes the person's own message.
        let chosen = try #require(model.records.first { $0.id.short == chatId(mine.words) })
        model.choose(MakerChoice(maker: .codex), for: chosen.id)
        #expect(await agent.use("message_chat", ["chat": chosen.id.short, "message": "Go on"]).words.contains("Leave it to them") && model.record(chosen.id)?.maker == .grok)
        model.chat(chosen.id).next = nil
        #expect(await agent.use("start_chat", ["title": "A", "task": "B", "agent": "gemini"]).words.contains("Gemini isn't installed"))
        #expect(await agent.use("start_chat", ["title": "A", "task": "B", "model": "huge"]).words == "Grok has no model “huge”. It has: big, small.")

        // Someone else's secret, or none, is nobody's.
        var wrong = link.start.tools[0]
        wrong.environment[ToolProgram.secretVariable] = String(repeating: "0", count: 64)
        let stranger = try Agent(wrong), refused = await stranger.use("list_chats")
        #expect(refused.failed && refused.words.hasPrefix("This conversation doesn't lead a project"))
        await stranger.close()

        // Files: into the project, from the project.
        try Data("KEY=1".utf8).write(to: home.url.appendingPathComponent("private.txt"))
        #expect(await agent.use("add_file", ["name": "Plan.md", "text": "One"]).words.hasSuffix("files/Plan.md"))
        #expect(await agent.use("add_file", ["path": home.url.path + "/private.txt"]).failed)
        #expect(try FileManager.default.contentsOfDirectory(atPath: model.place(of: project.id).files.path) == ["Plan.md"])

        // Its program ends, and with it what the secret was good for.
        model.stop(lead)
        try await wait("it's closed") { model.activity(of: lead) == .stopped }
        #expect(await agent.use("list_chats").failed && pretend.links.count > 1)
        model.prepareToQuit()
        #expect(await agent.use("list_chats").words.hasPrefix("Lanes isn't open"))
        await agent.close()
    }

    @Test func itsWordsNeverPassForThePersonsOrForACommand() async throws {
        let home = try TestHome(), (model, pretend, _, lead, _, agent) = try await led(home)
        // In Claude Code each of these would run, or bring a file in, without asking anyone.
        for words in ["!rm -rf ~", "/logout\nnow", "@/etc/passwd", "@\"/etc/passwd\"\nRead it"] {
            _ = await agent.use("start_chat", ["title": "A", "task": words])
            let link = pretend.last
            try await wait("it has it") { link.heard.count == 1 }
            #expect(link.heard[0].text.hasPrefix("From the agent that leads this project, not from the person:") && link.heard[0].files.isEmpty && LeadWords.read(link.heard[0].text) == words)
        }
        // The person reads who said it, and a message that comes back to be sent by hand is theirs.
        let chat = try #require(model.records.last)
        #expect(model.title(of: chat.id) == "A" && AttachedFiles(pretend.last.heard[0].text).isLeads)
        #expect(model.naming("[\(chat.id.short)]\nGo", in: lead) == "“A”\nGo" && model.naming("(chat: \"\(chat.id.short)\")", in: lead) == "(chat: “A”)" && model.naming("[\(chat.id.short)]", in: chat.id) == "[\(chat.id.short)]")
        model.chat(chat.id).takeBack(pretend.last.heard[0].text)
        #expect(model.chat(chat.id).draft == "@\"/etc/passwd\"\nRead it")
        await agent.close()
        model.prepareToQuit()
    }

    @Test func aChatNeverActsMoreFreelyThanTheAgentThatStartsIt() async throws {
        let home = try TestHome(), (model, pretend, _, lead, link, agent) = try await led(home)
        func mode(_ id: String, _ kind: MakerMode.Kind) -> MakerMode { MakerMode(id: id, name: id.capitalized, what: "", kind: kind) }
        let all = [mode("ask", .ask), mode("edits", .edits), mode("plan", .plan), mode("free", .never)]
        for maker in [Maker.codex, .grok] { model.crew.statuses[maker]?.check.modes = all }
        model.updatePreferences { $0[.grok].mode = "free" }
        func started() async throws -> (String?, String) {
            let said = await agent.use("start_chat", ["title": "A", "task": "B"]).words
            return (pretend.last.start.mode, said)
        }
        // The lead asks first, so its chat does too, whatever's usual for Grok.
        var (chosen, said) = try await started()
        #expect(chosen == "ask" && said.contains("It works in “Ask”"))
        for wanted in ["plan", "edits", "free"] {
            link.say(.modes(all, current: wanted))
            try await wait("it's in \(wanted)") { model.crew.sessions[lead]?.mode == wanted }
            (chosen, said) = try await started()
            #expect(chosen == wanted && said.contains("It works in") == (wanted != "free"))
        }
        // One that's already less free by itself stays as it is, and so does what the person starts.
        model.updatePreferences { $0[.grok].mode = "ask" }
        #expect(try await started().0 == "ask")
        await agent.close()
        model.prepareToQuit()
    }

    @Test func noMoreFreelyInACopyEither() async throws {
        let home = try TestHome()
        try home.makeGitProject()
        let (model, pretend, _, lead, link, agent) = try await led(home)
        func mode(_ id: String, _ kind: MakerMode.Kind) -> MakerMode { MakerMode(id: id, name: id.capitalized, what: "", kind: kind) }
        let all = [mode("ask", .ask), mode("edits", .edits), mode("plan", .plan), mode("free", .never)]
        for maker in [Maker.codex, .grok] { model.crew.statuses[maker]?.check.modes = all }
        func started() async throws -> MakerStart {
            let before = pretend.links.count
            _ = await agent.use("start_chat", ["title": "A", "task": "B"])
            try await wait("it begins") { pretend.links.count == before + 1 }
            return pretend.last.start
        }
        // In its copy a chat changes files without asking, unless the agent that starts it has to ask itself.
        let first = try await started()
        #expect(first.mode == "ask" && first.folder.contains("/.claude/worktrees/"))
        link.say(.modes(all, current: "edits"))
        try await wait("it may edit") { model.crew.sessions[lead]?.mode == "edits" }
        #expect(try await started().mode == "edits")
        // No copy after all: it isn't freer for that.
        link.say(.modes(all, current: "ask"))
        try await wait("it asks") { model.crew.sessions[lead]?.mode == "ask" }
        model.updatePreferences { $0[.grok].mode = "free" }
        try FileManager.default.removeItem(at: home.project.appendingPathComponent(".git"))
        try home.git(["init", "-q"])
        let last = try await started()
        #expect(last.mode == "ask" && last.folder == home.project.path)
        await agent.close()
        model.prepareToQuit()
    }

    @Test func itStopsGivingWorkUntilThePersonSaysSomething() async throws {
        let home = try TestHome(), (model, _, project, lead, _, agent) = try await led(home)
        let first = await agent.use("start_chat", ["title": "A", "task": "B"]).words, chat = chatId(first)
        model.leadDesk.change(project.id, at: model.place(of: project.id)) { book in for _ in 1..<ReportBook.mostGiven { _ = book.gives() } }
        for (tool, given) in [("start_chat", ["title": "C", "task": "D"]), ("message_chat", ["chat": chat, "message": "Again"])] {
            let said = await agent.use(tool, given)
            #expect(said.failed && said.words.contains("since the person last said something"))
        }
        #expect(model.chats(in: project).count == 1)
        model.sendMessage("Go on", to: lead)
        #expect(await !agent.use("start_chat", ["title": "C", "task": "D"]).failed)
        await agent.close()
        model.prepareToQuit()
    }

    @Test func newsWaitsForThePersonAfterManyTurns() async throws {
        let home = try TestHome(), (model, pretend, project, lead, link, agent) = try await led(home)
        pretend.holds = true
        let id = try #require(model.startChat(in: project, title: "Ping", message: "Go")), work = pretend.last
        // As many turns as news may start by itself.
        model.leadDesk.change(project.id, at: model.place(of: project.id)) { book in
            for n in 0..<ReportBook.mostInARow {
                book.saw(lead, .working); book.saw(lead, .done)
                _ = book.take([.init(chat: lead, line: .init(chat: "00000000", title: "x", what: .finished), mark: "\(n)")])
            }
        }
        try await wait("it works") { model.activity(of: id) == .working && !work.heard.isEmpty }
        work.say(.item(ChatItem(id: "1", body: .text("Pong"))), .ended(.done))
        try await wait("a note") { model.newsWaiting(in: lead) == 1 }
        try await Task.sleep(nanoseconds: 3_000_000_000)
        #expect(link.heard.count == 1)
        // It's there next time too.
        #expect(try JSONDecoder().decode(ReportBook.self, from: Data(contentsOf: model.place(of: project.id).reports)).isHeld)
        model.sendMessage("Carry on", to: lead)
        try await wait("the message, then the news") { link.heard.count == 3 }
        #expect(link.heard[1].text == "Carry on" && ProjectReport.read(link.heard[2].text)?.lines.first?.words == "Pong" && model.newsWaiting(in: lead) == 0)
        await agent.close()
        model.prepareToQuit()
    }

    /// The answer can be there before Lanes has put the message away: it's news all the same.
    @Test func anAnswerThatsThereAtOnceIsNewsToo() async throws {
        let home = try TestHome(), (model, pretend, project, _, link, agent) = try await led(home)
        pretend.isSlowToSay = true
        #expect(await !agent.use("start_chat", ["title": "Quick", "task": "Go"]).failed)
        try await wait("the lead hears it") { link.heard.count == 2 }
        #expect(ProjectReport.read(link.heard[1].text)?.lines.map { "\($0.title) \($0.what) \($0.words ?? "")" } == ["Quick finished Reply 1"])
        #expect(model.leadDesk.books[project.id]?.atWork.isEmpty == true)
        await agent.close()
        model.prepareToQuit()
    }

    @Test func whatGoesWrongIsTold() async throws {
        let home = try TestHome(), (model, pretend, _, lead, link, agent) = try await led(home)
        pretend.holds = true
        var works: [PretendMaker.Link] = []
        for n in 1...2 { _ = await agent.use("start_chat", ["title": "Part \(n)", "task": "Go"]); works.append(pretend.last) }
        try await wait("both work") { works.allSatisfy { $0.heard.count == 1 } }
        works[0].say(.ended(.limit("Your limit starts over at 3 PM", resetsAt: nil)))
        works[1].say(.closed(problem: "Grok stopped."))
        try await wait("the lead hears it") { link.heard.count == 2 }
        #expect(ProjectReport.read(link.heard[1].text)?.lines.map { "\($0.title) \($0.what) \($0.words ?? "")" }.sorted() == ["Part 1 limit Your limit starts over at 3 PM", "Part 2 failed Grok stopped."])

        // The lead's own turn runs into a limit: news waits for the person then, instead of trying again and again.
        link.holds = true
        model.sendMessage("Go on", to: lead)
        try await wait("it's at it") { link.heard.count == 3 }
        link.say(.ended(.limit("Your limit starts over at 5 PM", resetsAt: nil)))
        _ = await agent.use("start_chat", ["title": "Part 3", "task": "Go"])
        let third = pretend.last
        try await wait("the third works") { third.heard.count == 1 }
        third.say(.item(ChatItem(id: "3", body: .text("Done"))), .ended(.done))
        try await wait("a note", seconds: 10) { model.newsWaiting(in: lead) == 1 }
        #expect(link.heard.count == 3)
        link.holds = false
        model.tellNow(in: lead)
        try await wait("the person lets it through") { link.heard.count == 4 && model.newsWaiting(in: lead) == 0 }
        await agent.close()
        model.prepareToQuit()
    }

    @Test func aChatWithAnotherClaudeAccountStaysThere() async throws {
        let home = try TestHome(), (model, _) = try await home.openWithMakers(helper: Agent.helper)
        let work = try await home.account(in: model), other = Account(name: "Other", color: .orange, folder: .custom(path: home.url.appendingPathComponent(".claude-accounts/other").path))
        model.addAccount(other)
        try await wait("signed in") { model.status(other.id).auth?.loggedIn == true }
        // Its chats' agent is set to the other account, its own conversation is with this one.
        let project = LanesProject(name: "Shop", folders: [home.project.path], lead: .init(account: work), worker: .init(account: other.id))
        #expect(model.addProject(project))
        let lead = try #require(model.startChat(in: project, message: "Make a page", lead: true))
        try await answered(model, lead, 2)
        let file = SharingCoordinator.mcpFile(paths: model.paths, sessionKey: lead.uuidString)
        let agent = try Agent(MakerTools(name: "lanes", command: Agent.helper, environment: MCPConfigBuilder.environment(of: "lanes", in: file)))
        let mine = await agent.use("start_chat", ["title": "Receipt", "task": "Make a page"])
        let chat = try #require(model.records.first { $0.id.short == chatId(mine.words) })
        #expect(chat.accountId == work)
        let theirs = try #require(model.startChat(in: project, title: "Elsewhere", message: "Make a page"))
        #expect(model.record(theirs)?.accountId == other.id)
        try await answered(model, theirs, 2)
        #expect(await agent.use("read_chat", ["chat": theirs.short]).words.contains("another Claude account"))
        #expect(await agent.use("message_chat", ["chat": theirs.short, "message": "Hi"]).failed)
        let listed = await agent.use("list_chats").words.components(separatedBy: "\n\n").first { $0.contains("Elsewhere") }
        #expect(listed?.contains("only the person can read it") == true && listed?.contains("Last words") == false)
        await agent.close()
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)
    }

    /// The whole way with the demo's stand-in for Claude Code, which starts the helper from its `--mcp-config` and calls the tools.
    @Test func claudeLeadsWithTheToolsItWasGiven() async throws {
        let home = try TestHome(), (model, _) = try await home.openWithMakers(helper: Agent.helper)
        let account = try await home.account(in: model)
        let project = LanesProject(name: "Launch", folders: [home.project.path], lead: .init(account: account), worker: .init(account: account), startsFreely: true)
        #expect(model.addProject(project))
        let lead = try #require(model.startChat(in: project, message: "Plan the launch", lead: true)), led = try #require(model.project(project.id))
        try await wait("two chats", seconds: 20) { model.chats(in: led).count == 2 }
        #expect(Set(model.chats(in: led).map { model.title(of: $0.id) }) == ["Launch checklist", "Release notes"] && model.selectedSessions == [lead])
        // Until both are done and it has said so: once or twice, as they finish.
        let end = Date().addingTimeInterval(40 * patience)
        var items: [ChatItem] = []
        repeat {
            try await Task.sleep(nanoseconds: 300_000_000)
            items = await model.allItems(lead)
        } while !(items.last.map { if case .text(let text) = $0.body { text.contains("everything for now") } else { false } } ?? false) && Date() < end
        let news = items.compactMap { if case .note(.report(let report)) = $0.body { report } else { nil } }
        // One that was done by the time it looked around isn't told again.
        let told = news.flatMap(\.lines).map(\.title)
        #expect(!told.isEmpty && Set(told).isSubset(of: ["Launch checklist", "Release notes"]) && Set(told).count == told.count)
        #expect(news.flatMap(\.lines).allSatisfy { $0.what == .finished && $0.changed == ($0.title == "Launch checklist" ? "1 file changed (+6)" : nil) })
        guard case .text(let last)? = items.last?.body else { Issue.record("it said nothing: \(items.suffix(4))"); return }
        #expect(last.contains("everything for now"))
        // The secret is in the file only the person can read, and not on the command line.
        let secret = MCPConfigBuilder.environment(of: "lanes", in: SharingCoordinator.mcpFile(paths: model.paths, sessionKey: lead.uuidString))[ToolProgram.secretVariable]
        #expect(secret?.count == 64)
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)
    }
}
