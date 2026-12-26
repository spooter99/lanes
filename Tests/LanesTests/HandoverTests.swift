import Foundation
import Testing
@testable import Lanes
@testable import LanesCore

/// Changing one's mind, stopping, quitting and falling over while a conversation goes from one agent to another.
@MainActor
@Suite("Changing hands, whatever happens meanwhile", .serialized) struct HandoverTests {
    /// Lanes with a conversation that Claude answered in once.
    private func claudes(_ home: TestHome) async throws -> (AppModel, PretendMaker, UUID) {
        let (model, pretend) = try await home.openWithMakers(), account = try await home.account(in: model)
        let id = try #require(model.startSession(accountId: account, folder: home.project, message: "Make a page")?.id)
        try await answered(model, id, 2)
        return (model, pretend, id)
    }

    private func codexs(_ home: TestHome, _ message: String = "Hello") async throws -> (AppModel, PretendMaker, UUID) {
        let (model, pretend) = try await home.openWithMakers()
        let id = try #require(model.startMaker(.codex, folder: home.project, message: message)?.id)
        try await wait("an answer") { model.isQuiet(id) && model.crew.sessions[id]?.chat.items.count == 2 }
        return (model, pretend, id)
    }

    /// As one click on the menu and Return in the box.
    private func send(_ text: String, to maker: Maker? = nil, _ model: AppModel, _ id: UUID) {
        if let maker { model.choose(MakerChoice(maker: maker), for: id) }
        model.chat(id).draft = text
        model.sendWritten(id)
    }

    private func close(_ model: AppModel) async {
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)
    }

    /// What Claude Code has in its own file, word for word.
    private func claudesFile(_ model: AppModel, _ id: UUID) async throws -> String {
        let record = try #require(model.record(id)), file = await model.claudeFile(record)
        return try String(contentsOf: #require(file), encoding: .utf8)
    }

    // MARK: Quickly, one after the other

    @Test func whatsSaidWhileClaudeStopsGoesToTheNextOne() async throws {
        let home = try TestHome(), (model, pretend, id) = try await claudes(home)
        send("Add a test", to: .codex, model, id)
        try await wait("it changes hands") { model.crew.handing.contains(id) }
        // Claude Code hasn't ended yet. This used to start it again, beside Codex, with these words.
        send("And the docs", model, id)
        try await wait("Codex has both", seconds: 15) { pretend.links.last?.heard.count == 2 && model.isQuiet(id) && !model.chat(id).hasWaiting }
        #expect(pretend.links.count == 1 && pretend.last.heard[0].text.hasSuffix("Add a test") && pretend.last.heard[1].text == "And the docs")
        #expect(model.terminals.values.allSatisfy { !$0.isRunning } && model.maker(of: id) == .codex && model.chat(id).draft.isEmpty)
        // It has heard both; its second answer can still be on its way.
        try await wait("both answers") { model.crew.sessions[id]?.chat.items.filter { if case .text = $0.body { $0.maker == .codex } else { false } }.count == 2 }
        // (The second joined the turn, so it comes where that was by then.)
        let all = await told(model, id)
        #expect(all.suffix(5).prefix(2) == ["Claude > Codex", "You: Add a test"] && Set(all.suffix(3)) == ["You: And the docs", "Codex: Reply 1", "Codex: Reply 2"], "\(all)")
        #expect(try await !claudesFile(model, id).contains("And the docs"))
        await close(model)
    }

    @Test func choosingAgainAtOnceLosesNothing() async throws {
        let home = try TestHome(), (model, pretend, id) = try await claudes(home)
        send("One", to: .codex, model, id)
        send("Two", to: .grok, model, id)
        #expect(model.holder(of: id) == .grok)
        try await wait("Grok has it", seconds: 15) { model.maker(of: id) == .grok && model.isQuiet(id) && model.crew.sessions[id]?.chat.items.last?.maker == .grok }
        // Codex never came to it: what was said to it is there for Grok to read.
        let heard = try #require(pretend.last.heard.first?.text)
        #expect(heard.contains("Person: Make a page") && heard.contains("Person: One") && heard.hasSuffix("message:\n\nTwo"))
        let all = await told(model, id)
        #expect(all.filter { $0 == "You: One" }.count == 1 && all.suffix(3).first?.hasSuffix("> Grok") == true && all.suffix(2) == ["You: Two", "Grok: Reply 1"])
        #expect(model.crew.open.count == 1 && model.terminals[id] == nil && model.chat(id).draft.isEmpty)

        // And back again before Codex has begun: it's Claude's, who hears both, and nobody else runs.
        send("Three", to: .codex, model, id)
        send("Four pages", to: .claude, model, id)
        try await wait("Claude has it", seconds: 20) { model.maker(of: id) == .claude && model.terminals[id]?.wasReady == true && model.isQuiet(id) }
        let end = Date().addingTimeInterval(12 * patience)
        while await told(model, id).last?.hasPrefix("Claude: ") != true, Date() < end { try await Task.sleep(nanoseconds: 100_000_000) }
        let file = try await claudesFile(model, id), now = await told(model, id)
        #expect(file.contains("Person: Three") && file.contains("message:\\n\\nFour pages") && model.crew.open.isEmpty)
        #expect(now.filter { $0 == "You: Three" }.count == 1 && now.filter { $0 == "You: Four pages" }.count == 1 && now.last?.hasPrefix("Claude: ") == true)
        await close(model)
    }

    @Test func aMessageClaudeHadntComeToIsntLost() async throws {
        let home = try TestHome(), (model, pretend, id) = try await claudes(home)
        // At work, with one more typed in: Claude Code has it, and hasn't written it down.
        send("Now do everything", model, id)
        try await wait("it works") { model.activity(of: id) == .working && !model.chat(id).hasWaiting }
        send("And the footer", model, id)
        try await wait("it has that too") { !model.chat(id).hasWaiting }
        send("You do it", to: .codex, model, id)
        try await wait("Codex has it", seconds: 20) { model.maker(of: id) == .codex && model.isQuiet(id) && pretend.links.last?.heard.count == 1 }
        #expect(pretend.last.heard[0].text.contains("Person: And the footer") && pretend.last.heard[0].text.hasSuffix("You do it"))
        let all = await told(model, id)
        #expect(all.filter { $0 == "You: And the footer" }.count == 1 && all.filter { $0 == "You: Now do everything" }.count == 1 && all.filter { $0 == "You: Make a page" }.count == 1)
        // What it left unfinished doesn't look as if it still went on.
        #expect(model.sharedChat(id).items.allSatisfy { $0.ended == $0 })
        await close(model)
    }

    /// The same when nobody takes over: it's stopped, or Lanes quits, and what Claude Code had in mind goes with it.
    @Test func whatClaudeHadntComeToComesBackWhenItEnds() async throws {
        let home = try TestHome(), (model, _, id) = try await claudes(home), chat = model.chat(id)
        send("Now do everything", model, id)
        try await wait("it works") { model.activity(of: id) == .working && !chat.hasWaiting }
        send("And the footer", model, id)
        send("And the header", model, id)
        try await wait("it has them too") { !chat.hasWaiting && chat.onTheWay.map(\.text) == ["Now do everything", "And the footer", "And the header"] }
        model.stop(id)
        try await wait("they're back") { chat.draft == "And the footer\n\nAnd the header" }
        #expect(chat.onTheWay.isEmpty && !chat.pending.contains { $0.text.hasPrefix("And the") })
        #expect(await told(model, id).filter { $0 == "You: Now do everything" }.count == 1)

        // Sent again, and Lanes quits in the middle of that one.
        chat.draft = ""
        send("Once more, everything", model, id)
        try await wait("it works again", seconds: 15) { model.activity(of: id) == .working && !chat.hasWaiting }
        send("And the menu", model, id)
        try await wait("it has that") { !chat.hasWaiting && chat.onTheWay.count == 2 }
        await close(model)
        let (again, _) = try await home.openWithMakers()
        #expect(again.chat(id).draft == "And the menu")
        await close(again)
    }

    /// What it came to before it ended isn't in the box a second time.
    @Test func whatClaudeCameToStaysWhereItIs() async throws {
        let home = try TestHome(), (model, _, id) = try await claudes(home), chat = model.chat(id)
        send("Go slowly", model, id)
        try await wait("it works") { model.activity(of: id) == .working && !chat.hasWaiting }
        send("And the footer", model, id)
        try await wait("it has that too") { !chat.hasWaiting && chat.onTheWay.count == 2 }
        let end = Date().addingTimeInterval(15 * patience)
        while await !told(model, id).contains("You: And the footer"), Date() < end { try await Task.sleep(nanoseconds: 100_000_000) }
        #expect(model.activity(of: id) == .working)
        model.stop(id)
        try await wait("it stopped") { !model.isRunning(id) && model.takingBack.isEmpty }
        #expect(chat.draft.isEmpty && chat.onTheWay.isEmpty)
        // Done with it all, there's nothing left to come back.
        send("Edit the page", model, id)
        try await wait("it has that", seconds: 15) { !chat.hasWaiting && chat.onTheWay.count == 1 }
        try await wait("it's done", seconds: 20) {
            if model.activity(of: id).needsYou { model.terminals[id]?.terminal.send(txt: "\r") }
            return chat.onTheWay.isEmpty
        }
        await close(model)
        #expect(chat.draft.isEmpty)
    }

    @Test func stoppingWhileItChangesHandsPutsTheWordsBack() async throws {
        let home = try TestHome(), (model, pretend, id) = try await claudes(home)
        send("Add a test", to: .codex, model, id)
        try await wait("it changes hands") { model.crew.handing.contains(id) }
        model.interrupt(id)
        #expect(model.chat(id).draft == "Add a test" && model.chat(id).next?.maker == .codex && !model.chat(id).pending.contains { $0.text == "Add a test" })
        try await wait("it's over") { !model.crew.handing.contains(id) }
        #expect(model.maker(of: id) == .claude && pretend.links.isEmpty && model.record(id)?.isShared == false)
        // Claude goes on with it as if nothing had been.
        model.chat(id).next = nil
        model.chat(id).draft = ""
        send("Another page", model, id)
        try await answered(model, id, 4, seconds: 15)

        // Its program only starting: nobody has read it yet either.
        pretend.waits = true
        let other = try #require(model.startMaker(.codex, folder: home.project, message: "Fix it")?.id)
        #expect(model.activity(of: other) == .working)
        model.interrupt(other)
        #expect(model.chat(other).draft == "Fix it" && model.activity(of: other) == .idle)
        pretend.last.begin()
        try await wait("it's ready") { model.crew.sessions[other]?.state == .ready }
        #expect(pretend.last.heard.isEmpty)
        await close(model)
    }

    @Test func aMessageIsTakenBackOnlyWhileNobodyHasIt() async throws {
        let home = try TestHome(), (model, pretend, id) = try await codexs(home)
        pretend.last.isDeaf = true
        send("Fix it", model, id)
        try await Task.sleep(nanoseconds: 150_000_000)
        // On its way into the program: it can't be both there and in the box.
        model.takeBack(try #require(model.chat(id).pending.last), in: id)
        #expect(model.chat(id).draft.isEmpty && model.banner == "Codex has that message already.")
        pretend.last.isDeaf = false
        try await wait("it answers") { model.isQuiet(id) && pretend.last.heard.count == 2 }
        // One that goes with a handover can be, and then nothing is handed over.
        send("You do it", to: .grok, model, id)
        model.takeBack(try #require(model.chat(id).pending.last { $0.text == "You do it" }), in: id)
        try await wait("it's over") { !model.crew.handing.contains(id) }
        #expect(model.maker(of: id) == .codex && model.chat(id).draft == "You do it" && model.chat(id).next?.maker == .grok && pretend.links.count == 1)
        await close(model)
    }

    @Test func writingToOneThatIsClosingOpensItAgain() async throws {
        let home = try TestHome(), (model, pretend, id) = try await codexs(home), first = pretend.last
        first.clings = true
        model.stop(id)
        try await wait("it closes") { model.crew.sessions[id]?.closing == true }
        send("One more", model, id)
        first.clings = false
        try await wait("it goes on") { pretend.links.count == 2 && model.isQuiet(id) && pretend.last.heard.count == 1 }
        #expect(pretend.last.heard[0].text == "One more" && pretend.last.start.conversation == "thread-1" && model.chat(id).draft.isEmpty)
        await close(model)
    }

    @Test func aModelThatIsStillChangingDoesntHoldAMessageForEver() async throws {
        let home = try TestHome(), (model, pretend, id) = try await codexs(home)
        // It says no although it has nothing to do, as Grok's does while it changes models.
        pretend.last.holds = true
        pretend.last.steers = false
        send("Fix it", model, id)
        try await Task.sleep(nanoseconds: 300_000_000)
        #expect(pretend.last.heard.count == 1 && model.chat(id).hasWaiting)
        pretend.last.steers = true
        try await wait("it goes") { pretend.last.heard.count == 2 && !model.chat(id).hasWaiting }
        #expect(await told(model, id).filter { $0 == "You: Fix it" }.count == 1)
        await close(model)
    }

    @Test func onlyThePersonHandsItOver() async throws {
        let home = try TestHome(), (model, pretend, id) = try await claudes(home)
        // Codex is chosen, and nothing was sent yet. What a project's agent writes there goes to Claude, who has it.
        model.choose(MakerChoice(maker: .codex), for: id)
        model.passMessage("Another page", to: id)
        try await answered(model, id, 4, seconds: 15)
        #expect(model.maker(of: id) == .claude && model.chat(id).next?.maker == .codex && pretend.links.isEmpty)
        await close(model)
    }

    @Test func aChatKeepsItsNameAndLetsGoOfItsWords() async throws {
        let home = try TestHome(), (model, _, id) = try await codexs(home, "Fix the total"), account = try await home.account(in: model)
        await model.handOver(id, to: MakerChoice(maker: .claude, account: account), saying: "Check the page")
        try await answered(model, id, 2, seconds: 15)
        // Claude Code has no name for it: that used to take away the one it had.
        for _ in 0..<2 { model.startStatusLoop(); try await Task.sleep(nanoseconds: 1_500_000_000) }
        #expect(model.title(of: id) == "Fix the total")
        let chat = model.sharedChat(id)
        #expect(!chat.isResting(for: 600) && chat.isResting(for: -1))
        await close(model)
    }

    // MARK: When it can't

    @Test func claudeKeepsWhatTheNextOneCantTake() async throws {
        let home = try TestHome(), (model, pretend, id) = try await claudes(home), claude = try #require(model.terminals[id])
        func refused(_ what: String) async throws {
            send("Add a test", to: .codex, model, id)
            try await wait("it says why: \(what)") { model.banner?.contains(what) == true && !model.crew.handing.contains(id) }
            #expect(claude.isRunning && model.maker(of: id) == .claude && model.chat(id).draft == "Add a test" && model.chat(id).next?.maker == .codex && pretend.links.isEmpty)
            #expect(!model.chat(id).pending.contains { $0.text == "Add a test" } && model.record(id)?.isShared == false)
            (model.banner, model.chat(id).draft, model.chat(id).next) = (nil, "", nil)
        }
        let codex = home.url.appendingPathComponent(".local/bin/codex"), away = home.url.appendingPathComponent("away")
        try FileManager.default.moveItem(at: codex, to: away)
        try await refused("isn't on this Mac any more")
        try FileManager.default.moveItem(at: away, to: codex)
        model.updatePreferences { $0[.codex].on = false }
        try await refused("turned off")
        model.updatePreferences { $0[.codex].on = true }
        try FileManager.default.moveItem(at: home.project, to: away)
        try await refused("isn't there any more")
        try FileManager.default.moveItem(at: away, to: home.project)
        // Put right, it goes.
        send("Add a test", to: .codex, model, id)
        try await wait("Codex has it", seconds: 15) { model.maker(of: id) == .codex && model.isQuiet(id) && pretend.links.last?.heard.count == 1 }
        await close(model)
    }

    @Test func oneThatTurnsOutToBeSignedOutLeavesNoTrace() async throws {
        let home = try TestHome(), (model, pretend, id) = try await claudes(home), before = await told(model, id)
        pretend.signedOut = true
        send("Add a test", to: .codex, model, id)
        try await wait("it says so", seconds: 15) { model.activity(of: id) == .needsYou("Needs sign-in") && model.chat(id).draft == "Add a test" }
        // Claude instead. It missed nothing, so it's told nothing.
        send("Add a test", to: .claude, model, id)
        try await answered(model, id, before.count + 2, seconds: 20)
        #expect(await told(model, id).prefix(before.count + 1) == before + ["You: Add a test"])
        #expect(try await !claudesFile(model, id).contains("While you were away"))
        // Signed in since, Codex hears all of it: it hasn't had a word yet.
        pretend.signedOut = false
        model.crew.statuses[.codex]?.check.signedIn = true
        send("And the docs", to: .codex, model, id)
        try await wait("Codex answers", seconds: 15) { model.maker(of: id) == .codex && model.isQuiet(id) && pretend.links.last?.heard.count == 1 }
        let heard = pretend.last.heard[0].text
        #expect(heard.hasPrefix("You are taking over a conversation the person had with Claude,") && heard.contains("Person: Make a page") && heard.contains("Person: Add a test") && heard.hasSuffix("And the docs"))
        await close(model)
    }

    @Test func oneThatDiesAtOnceIsToldEverythingTheNextTime() async throws {
        let home = try TestHome(), (model, pretend, id) = try await claudes(home)
        pretend.waits = true
        send("Add a test", to: .codex, model, id)
        try await wait("it starts", seconds: 15) { pretend.links.count == 1 && !model.crew.handing.contains(id) }
        pretend.last.say(.closed(problem: "Codex stopped."))
        try await wait("the words are back") { model.activity(of: id) == .stopped && model.chat(id).draft == "Add a test" }
        // Its first try at an answer fails, too.
        (pretend.waits, pretend.holds) = (false, true)
        model.sendWritten(id)
        try await wait("it hears it") { pretend.last.heard.count == 1 }
        #expect(pretend.last.heard[0].text.contains("Person: Make a page"))
        pretend.last.say(.ended(.failed("The connection was lost.")))
        try await wait("it says so") { model.isQuiet(id) }
        send("Try again", model, id)
        try await wait("it hears that") { pretend.last.heard.count == 2 }
        #expect(pretend.last.heard[1].text.contains("Person: Make a page") && pretend.last.heard[1].text.contains("Person: Add a test") && pretend.last.heard[1].text.hasSuffix("Try again"))
        pretend.last.say(.item(ChatItem(id: "a", body: .text("Done."))), .ended(.done))
        try await wait("done") { model.isQuiet(id) }
        send("Thanks", model, id)
        try await wait("the third") { pretend.last.heard.count == 3 }
        #expect(pretend.last.heard[2].text == "Thanks")
        await close(model)
    }

    @Test func oneThatLostItsThreadIsToldEverythingAgain() async throws {
        let home = try TestHome(), (model, _, id) = try await codexs(home, "Fix the total")
        await close(model)
        let (again, pretend) = try await home.openWithMakers()
        pretend.forgets = true
        send("Go on", again, id)
        try await wait("it goes on") { pretend.links.last?.heard.count == 1 && again.isQuiet(id) }
        #expect(pretend.last.heard[0].text.hasPrefix("The person had this conversation with you before") && pretend.last.heard[0].text.contains("Person: Fix the total") && pretend.last.heard[0].text.hasSuffix("Go on"))
        #expect(await told(again, id) == ["You: Fix the total", "Codex: Reply 1", "You: Go on", "Codex: Reply 1"])
        send("More", again, id)
        try await wait("the next") { pretend.last.heard.count == 2 }
        #expect(pretend.last.heard[1].text == "More")
        await close(again)
    }

    @Test func claudeThatNeverSavedAnythingStillTakesIt() async throws {
        let home = try TestHome(), (model, _, id) = try await codexs(home, "Fix the total")
        let account = try await home.account(in: model)
        // It falls over before it has written a word.
        await model.handOver(id, to: MakerChoice(maker: .claude, account: account), saying: "Check the page")
        let session = try #require(model.terminals[id])
        try await wait("it runs") { session.pid != nil }
        kill(try #require(session.pid), SIGKILL)
        try await wait("the words are back") { !session.isRunning && model.chat(id).draft == "Check the page" }
        // There's nothing to resume, and that used to be the end of the conversation.
        model.sendWritten(id)
        try await answered(model, id, 2, seconds: 20)
        let file = try await claudesFile(model, id)
        #expect(file.contains("You are taking over a conversation the person had with Codex") && file.contains("Person: Fix the total"))
        #expect(await told(model, id).prefix(4) == ["You: Fix the total", "Codex: Reply 1", "Codex > Claude", "You: Check the page"])
        // Told once.
        send("And another page", model, id)
        try await answered(model, id, 4, seconds: 15)
        #expect(try await claudesFile(model, id).components(separatedBy: "Here is what happened").count == 2)
        await close(model)
    }

    @Test func anAgentThatCantBeAskedLeavesTheWords() async throws {
        let home = try TestHome(), (model, pretend, id) = try await claudes(home)
        let away = home.url.appendingPathComponent("away")
        try FileManager.default.moveItem(at: home.project, to: away)
        send("@codex check the page", model, id)
        #expect(model.chat(id).draft == "@codex check the page" && model.records.count == 1 && pretend.links.isEmpty)
        try FileManager.default.moveItem(at: away, to: home.project)
        // Signed out: it isn't for Claude either.
        model.crew.statuses[.codex]?.check.signedIn = false
        model.sendWritten(id)
        #expect(model.chat(id).draft == "@codex check the page" && model.banner?.contains("signed out") == true && model.chat(id).pending.count == 1)
        // One that isn't here at all is only a word, as it always was.
        send("@gemini is a word on the page", model, id)
        try await answered(model, id, 4, seconds: 15)
        await close(model)
    }

    // MARK: Closing and falling over

    @Test func quittingInTheMiddleKeepsTheWords() async throws {
        let home = try TestHome(), (model, pretend, id) = try await claudes(home)
        send("Add a test", to: .codex, model, id)
        try await wait("it changes hands") { model.crew.handing.contains(id) }
        send("And the docs", model, id)
        await close(model)
        #expect(pretend.links.isEmpty && model.terminals.values.allSatisfy { !$0.isRunning } && model.crew.open.isEmpty)
        let (again, _) = try await home.openWithMakers()
        #expect(again.records.map(\.id) == [id] && again.maker(of: id) == .claude && again.chat(id).draft == "Add a test\n\nAnd the docs")
        await close(again)

        // Claude was about to be told what happened, with a file: only the person's words are theirs.
        let (third, _) = try await home.openWithMakers()
        try await wait("signed in") { !third.signedInAccounts.isEmpty }
        let file = home.project.appendingPathComponent("notes.txt")
        try Data("a".utf8).write(to: file)
        let other = try #require(third.startMaker(.codex, folder: home.project, message: "Hello")?.id)
        try await wait("an answer") { third.isQuiet(other) && third.crew.sessions[other]?.chat.items.count == 2 }
        await third.handOver(other, to: MakerChoice(maker: .claude), saying: MessageFiles.join("Look", files: [file.path]))
        #expect(third.maker(of: other) == .claude && third.chat(other).hasWaiting)
        await close(third)
        let last = AppModel(paths: home.paths)
        #expect(last.chat(other).draft == MessageFiles.join("Look", files: [file.path]))
    }

    /// The lists and the boxes as they were a moment ago, with the chat as it is now: what's left when Lanes falls over
    /// after writing a change of hands down in the chat.
    private func lists(_ home: TestHome) -> [(URL, Data?)] {
        [home.paths.sessionsFile, home.paths.sharedSessionsFile, home.paths.draftsFile, home.paths.otherDraftsFile].map { ($0, try? Data(contentsOf: $0)) }
    }

    @Test func fallingOverAsItChangesHandsLeavesItWithTheOneThatHadIt() async throws {
        let home = try TestHome(), (model, _, id) = try await claudes(home)
        func crash(_ model: AppModel, _ to: Maker, _ words: String) async throws -> (AppModel, PretendMaker, [String]) {
            let before = await told(model, id), had = model.maker(of: id)
            // With words nobody has got to yet.
            model.chat(id).outbox = ["Wait"]
            model.chat(id).passing = [.init(text: words, to: nil)]
            try await Task.sleep(nanoseconds: 1_200_000_000)
            let then = lists(home)
            model.chat(id).passing = []
            await model.handOver(id, to: MakerChoice(maker: to), saying: words)
            #expect(model.maker(of: id) == to)
            await close(model)
            for (file, data) in then { if let data { try data.write(to: file) } else { try? FileManager.default.removeItem(at: file) } }
            let (again, pretend) = try await home.openWithMakers()
            #expect(again.maker(of: id) == had && again.chat(id).draft == "Wait\n\n" + words)
            return (again, pretend, before)
        }
        var (now, pretend, before) = try await crash(model, .codex, "Codex now")
        #expect(await told(now, id) == before && now.record(id)?.isShared == false)
        now.chat(id).draft = ""
        // Really Codex's this time, and it hears each thing once.
        send("You do it", to: .codex, now, id)
        try await wait("Codex has it", seconds: 20) { now.maker(of: id) == .codex && now.isQuiet(id) && pretend.links.last?.heard.count == 1 }
        #expect(pretend.last.heard[0].text.components(separatedBy: "Person: Make a page").count == 2 && !pretend.last.heard[0].text.contains("Wait"))
        #expect(await told(now, id).suffix(3) == ["Claude > Codex", "You: You do it", "Codex: Reply 1"])

        (now, pretend, before) = try await crash(now, .grok, "Grok now")
        // What Codex hadn't heard is in the chat and in the box: twice rather than not at all.
        #expect(await told(now, id) == before + ["You: Wait"] && now.sharedChat(id).log.load().contains { if case .note(.handover(_, .grok)) = $0.body { true } else { false } })
        now.sharedChat(id).save()
        #expect(!now.sharedChat(id).log.load().contains { if case .note(.handover(_, .grok)) = $0.body { true } else { false } })
        now.chat(id).draft = ""
        send("Another page", to: .claude, now, id)
        try await wait("Claude has it", seconds: 20) { now.maker(of: id) == .claude && now.terminals[id]?.wasReady == true && now.isQuiet(id) }
        let end = Date().addingTimeInterval(12 * patience)
        while await told(now, id).last?.hasPrefix("Claude: ") != true, Date() < end { try await Task.sleep(nanoseconds: 100_000_000) }

        (now, pretend, before) = try await crash(now, .codex, "Codex again")
        let after = await told(now, id)
        #expect(after == before, "\(after)\n\(before)")
        #expect(before.filter { $0 == "You: Another page" }.count == 1 && before.filter { $0 == "Codex > Claude" }.count == 1, "\(before)")
        await close(now)
    }

    /// The agent that had it has ended, and the chat is being written down: too late to leave it where it was.
    @Test func stoppingAtTheVeryEndGivesItToTheNextOneWithoutTheMessage() async throws {
        let home = try TestHome(), (model, pretend, id) = try await codexs(home)
        let shared = model.sharedChat(id)
        for n in 0..<60 { shared.put(ChatItem(id: "picture-\(n)", body: .user(text: "Sheet \(n)", images: [Data(repeating: 7, count: 400_000)]))) }
        pretend.last.holds = true
        pretend.last.steers = false
        model.chat(id).outbox = ["First this"]
        send("You do it", to: .grok, model, id)
        try await wait("it's written down", seconds: 15) { shared.items.contains { if case .note(.handover) = $0.body { true } else { false } } }
        #expect(model.crew.handing.contains(id) && model.maker(of: id) == .codex)
        model.interrupt(id)
        #expect(model.chat(id).draft == "You do it")
        try await wait("it's over", seconds: 15) { !model.crew.handing.contains(id) }
        // It used to stay with Codex, with a line that said Grok had it, and "First this" was in neither place.
        #expect(model.maker(of: id) == .grok && model.chat(id).draft == "You do it" && model.chat(id).next == nil && model.crew.open.isEmpty)
        #expect(await told(model, id).suffix(2) == ["You: First this", "Codex > Grok"])
        model.sendWritten(id)
        try await wait("Grok has it") { model.isQuiet(id) && pretend.links.last?.heard.count == 1 && pretend.links.count == 2 }
        #expect(pretend.last.heard[0].text.contains("Person: First this") && pretend.last.heard[0].text.hasSuffix("You do it"))
        await close(model)
    }

    /// Claude never had it, and the person stops it as it takes over: the conversation has an account all the same.
    @Test func claudeHasItInAnAccountFromTheStart() async throws {
        let home = try TestHome(), (model, _, id) = try await codexs(home), account = try await home.account(in: model), shared = model.sharedChat(id)
        for n in 0..<60 { shared.put(ChatItem(id: "picture-\(n)", body: .user(text: "Sheet \(n)", images: [Data(repeating: 7, count: 400_000)]))) }
        // Stopped in that very moment: a test that looks now and then can miss it.
        var stopped = false
        shared.onNews = {
            guard !stopped, shared.items.contains(where: { if case .note(.handover) = $0.body { true } else { false } }) else { return }
            stopped = true
            Task { model.interrupt(id) }
        }
        send("Make the page", to: .claude, model, id)
        try await wait("it's written down, and stopped", seconds: 15) { stopped }
        try await wait("it's over", seconds: 15) { !model.crew.handing.contains(id) }
        #expect(model.maker(of: id) == .claude && model.record(id)?.accountId == account && model.record(id)?.hasConversation == true && model.terminals[id] == nil && model.chat(id).draft == "Make the page")
        model.sendWritten(id)
        try await answered(model, id, 2, seconds: 20)
        #expect(try await claudesFile(model, id).contains("You are taking over a conversation the person had with Codex"))
        await close(model)
    }

    @Test func nobodyElseOpensInOneThatChangesHands() async throws {
        let home = try TestHome(), (model, pretend, id) = try await codexs(home)
        model.stop(id)
        try await wait("it closed") { model.crew.open.isEmpty }
        model.crew.handing.insert(id)
        #expect(!model.openMaker(id) && pretend.links.count == 1)
        model.crew.handing.remove(id)
        // Lanes is still looking for its program: the words can be taken back, and then nothing opens.
        let codex = home.url.appendingPathComponent(".local/bin/codex")
        model.crew.statuses[.codex] = MakerStatus()
        send("Go on", model, id)
        #expect(model.activity(of: id) == .working && FileManager.default.isExecutableFile(atPath: codex.path))
        model.interrupt(id)
        #expect(model.chat(id).draft == "Go on" && model.activity(of: id) == .stopped)
        try await wait("it's found") { model.crew.status(.codex).program != nil && !model.crew.opening.contains(id) }
        #expect(pretend.links.count == 1 && model.crew.open.isEmpty)
        model.sendWritten(id)
        try await wait("it goes") { pretend.links.count == 2 && pretend.last.heard.map(\.text) == ["Go on"] && model.isQuiet(id) }
        await close(model)
    }

    /// What was made for Claude to read about the conversation it helps beside, and never got there.
    @Test func claudeHearsAboutTheOtherConversationTheNextTime() async throws {
        let home = try TestHome(), (model, _, id) = try await codexs(home, "Fix the total")
        _ = try await home.account(in: model)
        // (What's saved has whole seconds.)
        try await Task.sleep(nanoseconds: 1_100_000_000)
        let helper = try #require(model.askBeside(.claude, "Look at the page", from: id))
        try await wait("it's made") { model.record(helper)?.heard != nil }
        // Lanes is closed before Claude Code has started.
        await close(model)
        let (again, _) = try await home.openWithMakers()
        try await wait("signed in") { !again.signedInAccounts.isEmpty }
        #expect(again.chat(helper).draft == "Look at the page")
        again.sendWritten(helper)
        try await answered(again, helper, 2, seconds: 20)
        #expect(try await claudesFile(again, helper).contains("Person: Fix the total"))
        // It knows that now.
        again.sendMessage("And the page after it", to: helper)
        try await answered(again, helper, 4, seconds: 20)
        #expect(try await claudesFile(again, helper).components(separatedBy: "Person: Fix the total").count == 2)
        await close(again)
    }

    /// Claude Code takes a message while it's at work, and forgets it when it ends before it came to it.
    @Test func whatClaudeCodeHadntComeToIsBackInTheBox() async throws {
        let home = try TestHome(), (model, _, id) = try await claudes(home)
        func atWork(_ model: AppModel, _ words: String) async throws {
            send("Now do everything", model, id)
            try await wait("it works", seconds: 15) { model.activity(of: id) == .working && !model.chat(id).hasWaiting }
            // (With a mark no one sees, which Claude Code doesn't get.)
            send(words + "\u{200F}", model, id)
            try await wait("it has that too") { !model.chat(id).hasWaiting }
        }
        try await atWork(model, "And the footer")
        model.stop(id)
        try await wait("it's back") { model.terminals[id]?.isRunning != true && model.chat(id).draft == "And the footer\u{200F}" }
        #expect(await told(model, id).filter { $0 == "You: Now do everything" }.count == 1 && !model.chat(id).pending.contains { $0.text.hasPrefix("And the") })
        // The same when Lanes quits.
        model.chat(id).draft = ""
        try await atWork(model, "And the header")
        try await Task.sleep(nanoseconds: 1_000_000_000)
        let then = lists(home)
        await close(model)
        #expect(AppModel(paths: home.paths).chat(id).draft == "And the header\u{200F}")
        // And when Lanes fell over instead: it opens with what it knew at that moment.
        for (file, data) in then { if let data { try data.write(to: file) } else { try? FileManager.default.removeItem(at: file) } }
        #expect(DraftBook.load(home.paths.draftsFile)[id].isEmpty && DraftBook.load(home.paths.draftsFile)[sent: id].map(\.text).contains("And the header\u{200F}"))
        let again = await home.open()
        try await wait("it's in the box") { again.chat(id).draft == "And the header\u{200F}" }
        await close(again)
        #expect(DraftBook.load(home.paths.draftsFile)[sent: id].isEmpty && DraftBook.load(home.paths.draftsFile)[id].text == "And the header\u{200F}")
    }

    /// Lanes falls over right after something was asked: it's in the box when it opens again, whoever it was for.
    @Test func whatWasJustAskedIsOnTheDisk() async throws {
        let home = try TestHome(), (model, _, id) = try await claudes(home), account = try #require(model.record(id)?.accountId)
        func onDisk(_ id: UUID) -> String { DraftBook.load(home.paths.draftsFile)[id].text }
        let new = try #require(model.startSession(accountId: account, folder: home.project, message: "Make another page")?.id)
        #expect(onDisk(new) == "Make another page")
        let codex = try #require(model.startMaker(.codex, folder: home.project, message: "Fix it")?.id)
        #expect(onDisk(codex) == "Fix it")
        send("And a page after it", model, id)
        #expect(onDisk(id) == "And a page after it")
        // Once its program has it, it's in the chat's file and not in the box.
        try await wait("Codex has it") { !model.chat(codex).hasWaiting }
        #expect(onDisk(codex).isEmpty && model.sharedChat(codex).log.load().contains { if case .user("Fix it", _) = $0.body { true } else { false } })
        await close(model)
    }

    @Test func whatWasTakenBackOrUnderWayDoesntComeBackAfterACrash() async throws {
        let home = try TestHome(), file = home.url.appendingPathComponent("chat.jsonl"), chat = SharedChat(file: file)
        await chat.load()
        chat.put(ChatItem(id: "1", body: .user(text: "Fix it", images: [])))
        chat.put(ChatItem(id: "2", body: .user(text: "Never went", images: [])))
        chat.put(ChatItem(id: "3", body: .tool(ToolCall(kind: .command, title: "Run the tests", detail: "make test")), maker: .codex))
        chat.save()
        chat.remove("2")
        chat.save()
        #expect(chat.log.load().map(\.id) == ["1", "3"])
        // Lanes is gone at once: nobody told it how the step ended.
        let again = SharedChat(file: file)
        await again.load()
        guard case .tool(let call) = again.items.last?.body else { Issue.record("no step"); return }
        #expect(call.state == .failed && again.items.count == 2)
        again.put(ChatItem(id: "2", body: .user(text: "Now it went", images: [])))
        again.save()
        #expect(again.log.load().map(\.id) == ["1", "3", "2"])
    }

    @Test func aStepThatPrintsForLongDoesntFillTheDisk() async throws {
        let home = try TestHome(), file = home.url.appendingPathComponent("chat.jsonl"), chat = SharedChat(file: file)
        await chat.load()
        chat.put(ChatItem(id: "1", body: .tool(ToolCall(kind: .command, title: "Build", detail: "make")), maker: .codex))
        let line = String(repeating: "x", count: 4_000) + "\n"
        for _ in 0..<11 {
            for _ in 0..<5 { chat.add(output: line, to: "1") }
            try await Task.sleep(nanoseconds: 750_000_000 / 3)
        }
        try await Task.sleep(nanoseconds: 800_000_000)
        let size = (try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0
        #expect(size < 200_000)
        chat.save()
        guard case .tool(let call) = chat.log.load().last?.body else { Issue.record("no step"); return }
        #expect(call.output.count == 55 * line.count)
    }

    @Test func anAgentsProgramEndsWithLanesAlsoBesideATerminal() async throws {
        let program = LineProcess("/bin/cat", [], environment: [:], folder: "/")
        try program.start()
        // Whatever a terminal runs must not hold the agent's input open: it would outlive a Lanes that falls over.
        let shell = TerminalSession(kind: .shell, accountId: UUID(), name: "Sleep", folder: URL(fileURLWithPath: "/"), preferences: Preferences())
        shell.start(executable: "/bin/sleep", arguments: ["20"], environment: [])
        try await wait("it runs") { shell.pid != nil }
        let began = Date()
        await program.close(patience: 3)
        #expect(Date().timeIntervalSince(began) < 1.5)
        for _ in 0..<20 where program.exitCode == nil { try await Task.sleep(nanoseconds: 50_000_000) }
        #expect(program.exitCode == 0)
        shell.stop()
        try await wait("it stops") { !shell.isRunning }
    }

    // MARK: In any order

    private struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 { state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407; return (state ^ (state >> 33)) &* 0xff51_afd7_ed55_8ccd }
    }

    /// Someone in a great hurry: writes, chooses, stops, takes back and closes in any order. Whatever they wrote is in the
    /// chat or in the box, once, also on the disk at any moment, and no agent is given it twice.
    /// `LANES_TEST_HURRY=1-300` tries more of them, and with `LANES_TEST_HURRY_CLAUDE=1` Claude is one of the agents (slower).
    @Test(arguments: hurries) func whateverThePersonDoesNothingIsLostOrDoubled(seed: UInt64) async throws {
        try await hurry(seed, steps: 60, with: [.codex, .grok] + (Self.withClaude ? [.claude] : []))
    }

    /// The same with Lanes falling over now and then. What was written is still somewhere, and everything goes on.
    @Test(arguments: hurries) func fallingOverInAHurryLosesNothing(seed: UInt64) async throws {
        try await hurry(seed &+ 1_000, steps: 60, with: [.codex, .grok] + (Self.withClaude ? [.claude] : []), falls: true)
    }

    private static let withClaude = ProcessInfo.processInfo.environment["LANES_TEST_HURRY_CLAUDE"] != nil

    private static let hurries: [UInt64] = {
        let ends = (ProcessInfo.processInfo.environment["LANES_TEST_HURRY"] ?? "1-4").split(separator: "-").compactMap { UInt64($0) }
        return Array((ends.first ?? 1)...max(ends.first ?? 1, ends.last ?? 4))
    }()

    private func hurry(_ seed: UInt64, steps: Int, with makers: [Maker], falls: Bool = false) async throws {
        var dice = Dice(state: seed), log: [String] = [], sent: [String] = []
        let home = try TestHome(), first = try await codexs(home), id = first.2
        var (model, pretend) = (first.0, first.1), chat = model.chat(id), before = 0
        if makers.contains(.claude) { _ = try await home.account(in: model) }
        func onDisk() -> String {
            let box = DraftBook.load(home.paths.draftsFile)[id].text, said = model.sharedChat(id).log.load().map { item in if case .user(let text, _) = item.body { text } else { "" } }
            let claudes = FileManager.default.enumerator(atPath: home.url.path + "/.claude-accounts").map { all in all.compactMap { $0 as? String }.filter { $0.hasSuffix(".jsonl") }.compactMap { try? String(contentsOfFile: home.url.path + "/.claude-accounts/" + $0, encoding: .utf8) } } ?? []
            return ([box] + said + claudes).joined(separator: "\n")
        }
        for step in 0..<steps {
            if falls, Int.random(in: 0..<12, using: &dice) == 0 {
                log.append("LANES FALLS OVER")
                // Its files as they are this very moment, whatever the old one still writes.
                let files = home.contents(home.paths.appSupport).filter { !$0.key.hasSuffix(".sock") }
                await close(model)
                for name in home.contents(home.paths.appSupport).keys where files[name] == nil && name.hasSuffix(".json") { try? FileManager.default.removeItem(at: home.paths.appSupport.appendingPathComponent(name)) }
                for (name, data) in files where !data.isEmpty { try data.write(to: home.paths.appSupport.appendingPathComponent(name)) }
                (model, pretend) = try await home.openWithMakers()
                (chat, before) = (model.chat(id), sent.count)
                #expect(model.records.map(\.id) == [id] && model.loadError == nil)
                let all = await told(model, id).joined(separator: "\n") + chat.draft
                for one in sent where !all.contains(one) { Issue.record("\(one) is gone after: \(log.suffix(12)), seed \(seed)"); return }
                continue
            }
            switch Int.random(in: 0..<14, using: &dice) {
            case 0...4:
                let to = Bool.random(using: &dice) ? makers.randomElement(using: &dice) : nil
                sent.append("page-\(step);")
                log.append("\(sent.last!) to \(to?.name ?? "whoever")")
                if let to { model.choose(MakerChoice(maker: to), for: id) }
                chat.draft = (chat.draft.isEmpty ? "" : chat.draft + "\n\n") + sent.last!
                model.sendWritten(id)
            case 5: log.append("stop"); model.interrupt(id)
            case 6: if let one = chat.pending.randomElement(using: &dice) { log.append("take back \(one.text)"); model.takeBack(one, in: id) }
            case 7: log.append("close"); model.stop(id)
            case 8: pretend.holds.toggle(); pretend.links.last?.holds = pretend.holds; log.append("holds \(pretend.holds)")
            case 9: log.append("it's done"); pretend.links.last?.say(.ended(.done))
            case 10: if pretend.links.count > 1 { log.append("falls over"); pretend.last.say(.closed(problem: "It stopped.")) }
            default: try await Task.sleep(nanoseconds: UInt64.random(in: 0..<90_000_000, using: &dice))
            }
            let kept = onDisk()
            for one in sent where !kept.contains(one) { Issue.record("\(one) is nowhere on the disk after: \(log.suffix(12)), seed \(seed)"); return }
        }
        pretend.holds = false
        for link in pretend.links { link.holds = false }
        pretend.links.last?.say(.ended(.done))
        try await wait("it's quiet, seed \(seed): \(log.suffix(12))", seconds: 25) { !model.crew.handing.contains(id) && !model.activity(of: id).needsYou && model.activity(of: id) != .working && !chat.hasWaiting }
        try await Task.sleep(nanoseconds: makers.contains(.claude) ? 2_000_000_000 : 100_000_000)
        let said = await told(model, id).filter { $0.hasPrefix("You: ") }.joined(separator: "\n"), given = pretend.links.flatMap(\.heard).map { Handover.words(in: $0.text) }.joined(separator: "\n")
        for (n, one) in sent.enumerated() {
            let inChat = said.components(separatedBy: one).count - 1, inBox = chat.draft.components(separatedBy: one).count - 1
            // (From before Lanes fell over it can be in both places: twice rather than not at all.)
            #expect(n < before ? inChat + inBox > 0 : inChat + inBox == 1 && given.components(separatedBy: one).count <= 2, "\(one) is \(inChat) times in the chat, \(inBox) in the box, given \(given.components(separatedBy: one).count - 1) times, seed \(seed): \(log)")
        }
        #expect(model.crew.open.count <= 1 && (model.maker(of: id) == .claude ? model.crew.open.isEmpty : model.terminals[id]?.isRunning != true))
        await close(model)
    }

    // MARK: Long and in other scripts

    @Test func aLongConversationInArabicChangesHands() async throws {
        let home = try TestHome(), (model, pretend, id) = try await codexs(home, "أصلح مجموع السلة")
        let shared = model.sharedChat(id), words = "جُرِّب المجموع مرةً أخرى بعد التقريب، والنتيجة صحيحة الآن. "
        for n in 0..<6_000 { shared.put(ChatItem(id: "long-\(n)", body: n.isMultiple(of: 2) ? .user(text: "\(n) " + words, images: []) : .text("\(n) " + String(repeating: words, count: 6)), maker: n.isMultiple(of: 2) ? nil : .codex)) }
        let picture = Data(repeating: 7, count: 400_000)
        for n in 0..<60 { shared.put(ChatItem(id: "picture-\(n)", body: .user(text: "\(n) " + words, images: [picture]))) }
        // The window goes on meanwhile.
        var longest = 0.0, last = Date()
        let watching = Task { while !Task.isCancelled { longest = max(longest, Date().timeIntervalSince(last)); last = Date(); try? await Task.sleep(nanoseconds: 5_000_000) } }
        send("تابع من هنا", to: .grok, model, id)
        try await wait("Grok has it", seconds: 20) { model.maker(of: id) == .grok && model.isQuiet(id) && pretend.last.heard.count == 1 }
        watching.cancel()
        let heard = pretend.last.heard[0].text
        #expect(heard.contains("Person: أصلح مجموع السلة") && heard.contains("Person: 59 \(words.trimmingCharacters(in: .whitespaces))") && heard.contains("[with a picture]") && heard.hasSuffix("\n\nتابع من هنا") && heard.count < 30_000)
        #expect(Handover.words(in: heard) == "تابع من هنا" && model.title(of: id) == "أصلح مجموع السلة")
        #expect(longest < 1 * patience, "The app stood still for \(longest) s")
        shared.save()
        #expect(shared.log.load().count == shared.items.count)
        await close(model)
    }
}
