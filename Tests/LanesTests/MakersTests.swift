import AppKit
import Foundation
import Testing
@testable import Lanes
@testable import LanesCore

/// A maker's program that says what the test wants, and keeps what it was told.
final class PretendMaker: MakerEngine, @unchecked Sendable {
    final class Link: MakerLink, @unchecked Sendable {
        let start: MakerStart
        let events: AsyncStream<MakerEvent>
        private let feed: AsyncStream<MakerEvent>.Continuation
        private let lock = NSLock()
        private var told: [MakerMessage] = [], turn = 0
        var pid: Int32? { nil }
        var steers = true, holds: Bool
        /// It doesn't take a message, or doesn't end, until the test says so.
        var isDeaf = false, clings = false
        /// It has answered before it says that it took the message.
        var isSlowToSay = false
        var heard: [MakerMessage] { lock.withLock { told } }
        private(set) var answers: [String] = [], closed = false
        /// Its own, for good: an address is given out again once a link is gone.
        private let name = UUID().uuidString

        init(_ start: MakerStart, holds: Bool, signedOut: Bool = false, waits: Bool = false, forgets: Bool = false) {
            (self.start, self.holds) = (start, holds)
            (events, feed) = AsyncStream.makeStream(of: MakerEvent.self)
            guard !signedOut else { feed.yield(.signInNeeded); return }
            guard !waits else { return }
            begin(forgets ? "thread-new" : start.conversation?.isEmpty == false ? start.conversation! : "thread-1")
        }

        func begin(_ conversation: String = "thread-1") {
            feed.yield(.models([MakerModel(id: "big", name: "Big"), MakerModel(id: "small", name: "Small")], current: start.model ?? "big", effort: nil))
            feed.yield(.started(conversation: conversation))
        }

        func say(_ events: MakerEvent...) { for event in events { feed.yield(event) } }

        func send(_ message: MakerMessage) async -> Bool {
            while isDeaf { try? await Task.sleep(nanoseconds: 5_000_000) }
            guard !closed else { return false }
            let number = lock.withLock { () -> Int? in
                if turn > 0, holds, !steers { return nil }
                // Begun before a test can see that it heard something, and ends the turn.
                feed.yield(.began)
                told.append(message)
                turn += 1
                return turn
            }
            guard let number else { return false }
            guard !holds else { return true }
            say(.words(id: "reply-\(name)-\(number)", "Reply "), .item(ChatItem(id: "reply-\(name)-\(number)", body: .text("Reply \(number)"))), .ended(.done))
            if isSlowToSay { try? await Task.sleep(nanoseconds: 700_000_000) }
            return true
        }

        func interrupt() async { say(.ended(.interrupted)) }
        func answer(_ question: String, _ answer: MakerAnswer) async { lock.withLock { answers.append("\(question): \(answer)") }; say(.settled(question: question)) }
        func set(model: String, effort: String?) async { say(.models([], current: model, effort: effort)) }
        func set(mode: String) async { say(.modes([], current: mode)) }
        func close() async {
            while clings { try? await Task.sleep(nanoseconds: 5_000_000) }
            lock.withLock { closed = true }
            say(.closed(problem: nil))
            feed.finish()
        }
    }

    private(set) var links: [Link] = []
    var holds = false, signedOut = false, waits = false, forgets = false, isSlowToSay = false
    var last: Link { links.last! }

    func open(_ program: MakerProgram, _ start: MakerStart) -> any MakerLink {
        let link = Link(start, holds: holds, signedOut: signedOut, waits: waits, forgets: forgets)
        link.isSlowToSay = isSlowToSay
        links.append(link)
        return link
    }

    func check(_ program: MakerProgram) async -> MakerCheck { MakerCheck(signedIn: true, plan: "Pretend", models: [MakerModel(id: "big", name: "Big")]) }
}

extension TestHome {
    /// Lanes with a pretend Codex and Grok.
    func openWithMakers(helper: String? = nil) async throws -> (AppModel, PretendMaker) {
        let pretend = PretendMaker()
        let model = AppModel(paths: paths)
        model.crew.engine = { $0 == .claude ? nil : pretend }
        model.leadDesk.helper = helper
        for name in ["codex", "grok"] {
            let file = url.appendingPathComponent(".local/bin/\(name)")
            if !FileManager.default.fileExists(atPath: file.path) {
                try Data("#!/bin/sh\necho \(name) 1.2.3\n".utf8).write(to: file)
                try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
            }
        }
        await model.bootstrap()
        try await wait("the makers are found") { model.crew.status(.codex).check.plan != nil && model.crew.status(.grok).check.plan != nil }
        return (model, pretend)
    }
}

/// What a chat shows, whoever said it.
@MainActor
func told(_ model: AppModel, _ id: UUID) async -> [String] {
    await model.allItems(id).compactMap { item in
        switch item.body {
        case .user(let text, _): "You: " + text
        case .text(let text): (item.maker ?? .claude).name + ": " + text
        case .note(.handover(let from, let to)): "\(from.name) > \(to.name)"
        case .note(.interrupted): "stopped"
        default: nil
        }
    }
}

/// Done with what it was asked, seen or not.
@MainActor
private func isQuiet(_ model: AppModel, _ id: UUID) -> Bool { [.idle, .unseen].contains(model.activity(of: id)) }

@MainActor
@Suite("Other makers in the app", .serialized) struct MakersTests {
    @Test func aConversationWithAnotherMakerIsKeptAndGoesOn() async throws {
        let home = try TestHome(), (model, pretend) = try await home.openWithMakers()
        #expect(model.crew.status(.google).program == nil && model.makersShown == [.codex, .grok])
        let id = try #require(model.startMaker(.codex, folder: home.project, message: "Fix the total")?.id)
        try await wait("an answer") { isQuiet(model, id) && model.crew.sessions[id]?.chat.items.count == 2 }
        #expect(await told(model, id) == ["You: Fix the total", "Codex: Reply 1"])
        #expect(pretend.last.heard == [MakerMessage("Fix the total")] && model.title(of: id) == "Fix the total")
        model.setMakerMode("plan", of: id)
        model.choose(MakerChoice(maker: .codex, model: "small", effort: "high"), for: id)
        try await wait("its choices kept") { model.record(id)?.model == "small" && model.crew.sessions[id]?.mode == "plan" }
        model.prepareToQuit()
        await model.finishQuitting(limit: 3)
        // An older Lanes doesn't see it at all.
        #expect(SessionRegistry(file: home.paths.sessionsFile).load().isEmpty)

        let (again, second) = try await home.openWithMakers()
        #expect(again.resumable.isEmpty && again.activity(of: id) == .stopped && second.links.isEmpty)
        #expect(await told(again, id) == ["You: Fix the total", "Codex: Reply 1"])
        again.sendMessage("Go on", to: id)
        try await wait("the next answer") { again.crew.sessions[id]?.chat.items.count == 4 && isQuiet(again, id) }
        #expect(second.last.start.conversation == "thread-1" && second.last.start.model == "small" && second.last.start.mode == "plan")
        #expect(second.last.heard == [MakerMessage("Go on")])
        again.prepareToQuit()
    }

    @Test func anAnswerThatFailedIsMarkedAndCanBeTriedAgain() async throws {
        let home = try TestHome(), (model, pretend) = try await home.openWithMakers()
        pretend.holds = true
        let id = try #require(model.startMaker(.codex, folder: home.project, message: "Fix the total")?.id)
        try await wait("it works") { model.activity(of: id) == .working && pretend.last.heard.count == 1 }
        #expect(model.toTryAgain(id) == nil)
        pretend.last.say(.ended(.failed("Codex couldn't reach OpenAI.")))
        try await wait("it failed") { model.activity(of: id) != .working }
        #expect(model.mark(id) == .failed && model.toTryAgain(id) == "Fix the total")
        model.tryAgain(id)
        try await wait("it works again") { model.activity(of: id) == .working && pretend.last.heard.count == 2 }
        #expect(pretend.last.heard.last == MakerMessage("Fix the total") && model.mark(id) == .working && model.toTryAgain(id) == nil)
        pretend.last.say(.ended(.done))
        try await wait("it's done") { isQuiet(model, id) }
        #expect(model.mark(id) != .failed && model.toTryAgain(id) == nil)
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)
    }

    @Test func oneThatOnlyLookedMayWorkAfterAll() async throws {
        let home = try TestHome(), (model, pretend) = try await home.openWithMakers()
        let id = try #require(model.startMaker(.codex, folder: home.project, message: "Which tests are slow?", onlyLooks: true)?.id)
        try await wait("an answer") { isQuiet(model, id) && model.crew.sessions[id]?.chat.items.count == 2 }
        #expect(pretend.last.start.onlyLooks)
        model.letWork(id)
        try await wait("it's closed") { !model.isRunning(id) }
        model.sendMessage("Make them quicker", to: id)
        try await wait("the next answer") { isQuiet(model, id) && model.crew.sessions[id]?.chat.items.count == 4 }
        #expect(pretend.links.count == 2 && !pretend.last.start.onlyLooks && pretend.last.start.conversation == "thread-1" && pretend.last.heard == [MakerMessage("Make them quicker")])
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)
    }

    @Test func aNewConversationGoesByItsFirstMessage() async throws {
        let home = try TestHome(), (model, _) = try await home.openWithMakers(), account = try await home.account(in: model)
        let id = try #require(model.startSession(accountId: account, folder: home.project, message: "Make the cart remember what was in it")?.id)
        #expect(model.title(of: id) == "Make the cart remember what was in it" && model.record(id)?.autoTitle == nil)
        // Once Claude Code has a name for it, that's the one.
        model.updateRecord(id) { $0.autoTitle = "Remember the cart" }
        #expect(model.title(of: id) == "Remember the cart")
        model.updateRecord(id) { $0.autoTitle = nil }
        let helper = try #require(model.askBeside(.codex, SecondOpinion.words, from: id, name: SecondOpinion.title))
        #expect(model.title(of: helper) == "Second opinion")
        // Closed before Claude Code had one: it isn't called after its folder now.
        try await wait("it's saved") { model.refreshTitles(); return model.record(id)?.autoTitle != nil }
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)
        let (again, _) = try await home.openWithMakers()
        #expect(again.title(of: id) == "Make the cart remember what was in it")
        again.prepareToQuit()
        await again.finishQuitting(limit: 5)
    }

    @Test func aMessageRightAfterOpeningWaitsForTheProgramToBeFound() async throws {
        let home = try TestHome(), (model, _) = try await home.openWithMakers()
        let id = try #require(model.startMaker(.codex, folder: home.project, message: "Fix the total")?.id)
        try await wait("an answer") { isQuiet(model, id) && model.crew.sessions[id]?.chat.items.count == 2 }
        model.prepareToQuit()
        await model.finishQuitting(limit: 3)
        // Open for a moment, and nothing has been looked for yet.
        let again = AppModel(paths: home.paths), pretend = PretendMaker()
        again.crew.engine = { $0 == .claude ? nil : pretend }
        #expect(!again.crew.status(.codex).looked)
        again.sendMessage("Go on", to: id)
        try await wait("the next answer") { isQuiet(again, id) && pretend.links.last?.heard == [MakerMessage("Go on")] && again.crew.sessions[id]?.chat.items.count == 4 }
        #expect(again.banner == nil)
        // Gone since: it says so, and the words are in the box again.
        try FileManager.default.removeItem(at: home.url.appendingPathComponent(".local/bin/codex"))
        again.prepareToQuit()
        await again.finishQuitting(limit: 3)
        let third = AppModel(paths: home.paths)
        third.sendMessage("And now?", to: id)
        try await wait("it says so") { third.banner?.contains("isn't installed") == true && third.chat(id).draft == "And now?" }
        third.prepareToQuit()
    }

    @Test func claudeHandsOverAndComesBack() async throws {
        let home = try TestHome(), (model, pretend) = try await home.openWithMakers()
        let account = try await home.account(in: model)
        let id = try #require(model.startSession(accountId: account, folder: home.project, message: "Make a page")?.id)
        try await answered(model, id, 2)
        let before = await told(model, id), conversation = try #require(model.record(id)?.conversationId)

        // Choosing says nothing to anyone yet.
        model.choose(MakerChoice(maker: .codex, model: "big"), for: id)
        #expect(model.maker(of: id) == .claude && pretend.links.isEmpty && model.chat(id).next?.maker == .codex)
        model.chat(id).draft = "Now add a test"
        model.sendWritten(id)
        #expect(model.chat(id).pending.last?.text == "Now add a test" && model.chat(id).draft.isEmpty)
        try await wait("Codex answers", seconds: 15) { model.maker(of: id) == .codex && isQuiet(model, id) && model.crew.sessions[id]?.chat.items.last?.maker == .codex }
        #expect(model.terminals[id] == nil)
        #expect(await told(model, id) == before + ["Claude > Codex", "You: Now add a test", "Codex: Reply 1"])
        let first = try #require(pretend.last.heard.first?.text)
        #expect(first.contains("taking over a conversation the person had with Claude") && first.contains("Person: Make a page") && first.hasSuffix("Now add a test"))
        model.sendMessage("And the docs", to: id)
        try await wait("its second answer") { pretend.last.heard.count == 2 && isQuiet(model, id) }
        #expect(pretend.last.heard[1].text == "And the docs")

        // Back to Claude: its own thread, with what it missed.
        model.choose(MakerChoice(maker: .claude), for: id)
        model.sendMessage("Check the page", to: id)
        try await wait("Claude has it", seconds: 15) { model.maker(of: id) == .claude && model.terminals[id]?.wasReady == true }
        #expect(model.record(id)?.conversationId == conversation && model.record(id)?.accountId == account && pretend.last.closed)
        let end = Date().addingTimeInterval(12 * patience)
        while await told(model, id).last?.hasPrefix("Claude: ") != true, Date() < end { try await Task.sleep(nanoseconds: 100_000_000) }
        let all = await told(model, id)
        #expect(all.prefix(before.count) == before[...] && all.contains("Codex: Reply 2") && all.contains("Codex > Claude") && all.contains("You: Check the page"))
        #expect(all.last?.hasPrefix("Claude: ") == true && all.filter { $0 == "You: Make a page" }.count == 1)
        let file = try #require(await model.conversationFile(id))
        let raw = try String(contentsOf: file, encoding: .utf8)
        #expect(raw.contains("While you were away from this conversation, Codex carried on with it.") && raw.contains("Codex: Reply 2"))
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)
        #expect(SessionRegistry(file: home.paths.sharedSessionsFile).load().map(\.id) == [id])
    }

    @Test func aChatShowsWhoeverHasIt() async throws {
        let home = try TestHome(), (model, _) = try await home.openWithMakers()
        let id = try #require(model.startMaker(.grok, folder: home.project, message: "Hello")?.id), chat = model.chat(id)
        let looking = Task { await chat.follow({ await model.conversationFile(id) }, shared: { model.sharedPart(id) }, working: { model.activity(of: id) == .working }, visible: { true }, opensArtifacts: { false }) }
        defer { looking.cancel() }
        try await wait("it shows") { chat.entries.count == 2 && chat.pending.isEmpty }
        model.choose(MakerChoice(maker: .codex), for: id)
        model.sendMessage("Your turn", to: id)
        try await wait("both show") { chat.entries.count == 5 && chat.pending.isEmpty && chat.live == nil }
        let whose = chat.entries.compactMap { entry -> Maker? in if case .message(let item) = entry { return item.maker } else { return nil } }
        #expect(whose == [.grok, .codex])
        model.prepareToQuit()
    }

    @Test func messagesWaitTheirTurnAndQuestionsReachThePerson() async throws {
        let home = try TestHome(), (model, pretend) = try await home.openWithMakers()
        pretend.holds = true
        let id = try #require(model.startMaker(.codex, folder: home.project, message: "One")?.id)
        try await wait("it works") { model.activity(of: id) == .working && !pretend.last.heard.isEmpty }
        pretend.last.steers = false
        model.sendMessage("Two", to: id)
        try await Task.sleep(nanoseconds: 200_000_000)
        #expect(model.chat(id).outbox == ["Two"] && pretend.last.heard.count == 1)
        pretend.last.say(.asks(MakerQuestion(id: "q", kind: .command, title: "Run this command?", detail: "rm -r build", options: [.init(id: "yes", name: "Allow", kind: .allowOnce)])))
        try await wait("it asks") { model.activity(of: id) == .needsYou("Needs permission") }
        #expect(model.waiting.map(\.id) == [id] && model.waitingFor(id) == "rm -r build")
        model.answer(model.crew.sessions[id]!.asked[0], .option("yes"), in: id)
        try await wait("answered") { model.activity(of: id) == .working && pretend.last.answers.count == 1 }
        pretend.last.steers = true
        pretend.last.say(.ended(.done))
        try await wait("the second goes") { pretend.last.heard.count == 2 && model.chat(id).outbox.isEmpty }
        // It dies in the middle: what wasn't sent is in the box again, and writing opens it anew.
        pretend.last.steers = false
        model.sendMessage("Three", to: id)
        pretend.last.say(.closed(problem: "Codex stopped."))
        try await wait("it's over") { model.activity(of: id) == .stopped && model.chat(id).draft == "Three" }
        #expect(model.crew.sessions[id]?.problem == "Codex stopped." && !model.isRunning(id))
        model.prepareToQuit()
    }

    @Test func whyAProgramStoppedIsSaidOnceAndInTheChat() async throws {
        let home = try TestHome(), (model, pretend) = try await home.openWithMakers()
        pretend.holds = true
        let id = try #require(model.startMaker(.codex, folder: home.project, message: "One")?.id)
        try await wait("it's at it") { pretend.links.count == 1 && pretend.last.heard.count == 1 && model.activity(of: id) == .working }
        pretend.last.say(.ended(.failed("Codex stopped in the middle of its work.")), .closed(problem: "Codex stopped (101): out of room"))
        try await wait("it's over") { model.activity(of: id) == .stopped }
        let notes = await model.allItems(id).compactMap { if case .note(.error(let words)) = $0.body { words } else { nil } }
        #expect(notes == ["Codex stopped in the middle of its work.\nCodex stopped (101): out of room"])
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)
    }

    @Test func onlyWhatThePersonSawCanBeAllowed() async throws {
        let home = try TestHome(), (model, pretend) = try await home.openWithMakers()
        pretend.holds = true
        let id = try #require(model.startMaker(.codex, folder: home.project, message: "One")?.id)
        let options = [MakerQuestion.Option(id: "yes", name: "Allow", kind: .allowOnce)]
        pretend.last.say(.began, .asks(MakerQuestion(id: "q", kind: .command, title: "Run this command?", detail: "npm test", options: options)))
        try await wait("it asks") { model.crew.sessions[id]?.asked.first?.detail == "npm test" }
        let seen = try #require(model.crew.sessions[id]?.asked.first)
        // Another command took its place under the same name, just before the click.
        pretend.last.say(.asks(MakerQuestion(id: "q", kind: .command, title: "Run this command?", detail: "npm test; rm -rf ~", options: options)))
        try await wait("it changed") { model.crew.sessions[id]?.asked.first?.detail != "npm test" }
        model.answer(seen, .option("yes"), in: id)
        try await Task.sleep(nanoseconds: 200_000_000)
        #expect(pretend.last.answers.isEmpty && model.crew.sessions[id]?.asked.count == 1)
        model.answer(try #require(model.crew.sessions[id]?.asked.first), .option("yes"), in: id)
        try await wait("answered") { pretend.last.answers.count == 1 }
        // A file that would start something is shown in the Finder, whatever it's called and wherever a link leads.
        let evil = home.project.appendingPathComponent("report.command"), link = home.project.appendingPathComponent("notes.txt"), plain = home.project.appendingPathComponent("plain.txt")
        for file in [evil, plain] { try Data("open -a Calculator".utf8).write(to: file) }
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: evil)
        #expect(OpenIn.starts(evil) && OpenIn.starts(link) && !OpenIn.starts(plain) && !OpenIn.starts(home.project) && OpenIn.starts(URL(fileURLWithPath: "/bin/ls")))
        // Neither is an app that's named like a folder of papers: it's pointed at, not opened.
        let app = home.project.appendingPathComponent("Report.app"), papers = home.project.appendingPathComponent("papers")
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: papers, withDestinationURL: app)
        #expect(OpenIn.isPackage(app) && OpenIn.isPackage(papers) && !OpenIn.isPackage(home.project))
        // What hides or turns text round is shown for what it is.
        #expect(TextSafety.shown("echo hi \u{202E}fr- mr\u{200B}\n\tمی\u{200C}خواهم") == "echo hi ⟨202E⟩fr- mr⟨200B⟩\n\tمی\u{200C}خواهم")
        model.prepareToQuit()
    }

    @Test func aKeyMeantForSomethingElseIsntAnAnswer() async throws {
        let home = try TestHome(), (model, _) = try await home.openWithMakers()
        let asks = try #require(model.startMaker(.codex, folder: home.project, message: "One")?.id), other = try #require(model.startMaker(.grok, folder: home.project, message: "Two")?.id)
        let own = NSTextView(), elsewhere = NSTextView(), read = NSTextView()
        read.isEditable = false
        model.chat(asks).field = own
        model.selectedSessions = [asks]
        #expect(model.keysAnswer(asks, cursor: own) && model.keysAnswer(asks, cursor: nil) && model.keysAnswer(asks, cursor: read) && !model.keysAnswer(asks, cursor: elsewhere))
        // Beside another: with the cursor nowhere, only the one in front.
        (model.selectedSessions, model.focusedPane) = ([asks, other], other)
        #expect(model.keysAnswer(asks, cursor: own) && !model.keysAnswer(asks, cursor: nil) && model.keysAnswer(other, cursor: nil))
        // Not on screen at all, say in a project's panel, and nobody's cursor there.
        model.selectedSessions = [other]
        #expect(!model.keysAnswer(asks, cursor: nil))
        model.prepareToQuit()
    }

    @Test func whatOneConversationMayDoStaysWithIt() async throws {
        let home = try TestHome(), (model, pretend) = try await home.openWithMakers()
        let ask = MakerMode(id: "ask", name: "Ask first", what: "", kind: .ask), edits = MakerMode(id: "edits", name: "Accept edits", what: "", kind: .edits), look = MakerMode(id: "look", name: "Look only", what: "", kind: .never)
        model.crew.statuses[.codex]?.check.modes = [ask, edits]
        model.updatePreferences { $0[.codex].mode = "edits" }
        let looks = try #require(model.startMaker(.codex, folder: home.project, message: "Which is best?", onlyLooks: true)?.id)
        pretend.last.say(.modes([look], current: "look"))
        try await wait("it only looks") { model.crew.sessions[looks]?.mode == "look" }
        #expect(model.crew.status(.codex).check.modes == [ask, edits])
        // One that helps beside another asks first, whatever's usual, also before its modes are known.
        for (modes, wanted) in [([ask, edits], "ask"), ([], "default")] {
            model.crew.statuses[.codex]?.check.modes = modes
            let origin = try #require(model.startMaker(.grok, folder: home.project, message: "One")?.id)
            _ = try #require(model.askBeside(.codex, "Look at it", from: origin))
            #expect(pretend.last.start.mode == wanted)
        }
        model.prepareToQuit()
    }

    @Test func aConversationStaysWithItsOwnClaudeAccount() async throws {
        let home = try TestHome(), (model, _) = try await home.openWithMakers()
        let work = try await home.account(in: model)
        let other = Account(name: "Other", color: .orange, folder: .custom(path: home.url.appendingPathComponent(".claude-accounts/other").path))
        model.addAccount(other)
        let id = try #require(model.startMaker(.grok, folder: home.project, message: "Hello")?.id)
        try await wait("an answer") { isQuiet(model, id) && model.crew.sessions[id]?.chat.items.count == 2 }
        // Claude never had it: it goes to the account the person picks.
        await model.handOver(id, to: MakerChoice(maker: .claude, account: work), saying: "Go on with the page")
        #expect(model.record(id)?.accountId == work && model.maker(of: id) == .claude && model.terminals[id]?.accountId == work)
        try await wait("Claude is ready", seconds: 15) { model.terminals[id]?.wasReady == true }
        // By way of Codex it can't end up in the other one.
        await model.handOver(id, to: MakerChoice(maker: .codex), saying: "You now")
        try await wait("Codex has it") { model.maker(of: id) == .codex && isQuiet(model, id) }
        model.choose(MakerChoice(maker: .claude, account: other.id), for: id)
        #expect(model.chat(id).next == nil && model.banner?.contains("stays with its own Claude account") == true)
        await model.handOver(id, to: MakerChoice(maker: .claude, account: other.id), saying: "Go on")
        #expect(model.record(id)?.accountId == work && model.maker(of: id) == .codex)
        model.prepareToQuit()
    }

    /// What a helper is asked comes with what was said in the conversation beside it: that's one account's too.
    @Test func aHelperIsntAWayToAnotherClaudeAccount() async throws {
        let home = try TestHome(), (model, _) = try await home.openWithMakers()
        let work = try await home.account(in: model), other = Account(name: "Other", color: .orange, folder: .custom(path: home.url.appendingPathComponent(".claude-accounts/other").path))
        model.addAccount(other)
        let id = try #require(model.startSession(accountId: work, folder: home.project, message: "Make a page")?.id)
        try await answered(model, id, 2)
        let helper = try #require(model.askBeside(.codex, "Check it", from: id))
        try await wait("it answers") { isQuiet(model, helper) && model.crew.sessions[helper]?.chat.items.count == 2 }
        let record = try #require(model.record(helper))
        #expect(model.claudeHome(record) == work && model.makerSections(for: record).compactMap(\.account?.id) == [work])
        model.choose(MakerChoice(maker: .claude, account: other.id), for: helper)
        #expect(model.chat(helper).next == nil && model.banner?.contains("stays with that Claude account") == true)
        await model.handOver(helper, to: MakerChoice(maker: .claude, account: other.id), saying: "Go on")
        #expect(model.maker(of: helper) == .codex && model.record(helper)?.hasClaude == false)
        // The other way round: Claude helped a conversation of Grok's, which can then only go to that account.
        let grok = try #require(model.startMaker(.grok, folder: home.project, message: "Hello")?.id)
        try await wait("Grok answers") { isQuiet(model, grok) && model.crew.sessions[grok]?.chat.items.count == 2 }
        #expect(model.record(grok).flatMap(model.claudeHome) == nil)
        _ = try #require(model.askBeside(.claude, "Look at the page", from: grok))
        #expect(model.record(grok).flatMap(model.claudeHome) == work)
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)
    }

    @Test func anotherAgentHelpsBesideAConversation() async throws {
        let home = try TestHome(), (model, pretend) = try await home.openWithMakers()
        let account = try await home.account(in: model)
        let id = try #require(model.startSession(accountId: account, folder: home.project, message: "Make a page")?.id)
        try await answered(model, id, 2)
        #expect(model.helpers(for: id) == [.codex, .grok])
        model.chat(id).draft = "@codex check the page"
        model.sendWritten(id)
        let helper = try #require(model.records.first { $0.beside == id }?.id)
        try await wait("it answers") { pretend.last.heard.count == 1 && isQuiet(model, helper) }
        // The conversation it was asked from goes on as it was, with both on screen.
        #expect(model.maker(of: id) == .claude && model.terminals[id]?.isRunning == true && model.selectedSessions == [id, helper] && model.chat(id).draft.isEmpty)
        let first = pretend.last.heard[0].text
        #expect(first.hasPrefix("The person works with Claude in the folder") && first.contains("Person: Make a page") && first.hasSuffix("check the page"))
        #expect(await told(model, helper) == ["You: check the page", "Codex: Reply 1"])
        // Asked again, the same one hears only what's new there: nothing, this time.
        #expect(model.askBeside(.codex, "And the footer?", from: id) == helper)
        try await wait("it answers again") { pretend.last.heard.count == 2 && isQuiet(model, helper) }
        #expect(pretend.last.heard[1].text == "And the footer?")
        model.sendMessage("Make a page again", to: id)
        try await answered(model, id, 4)
        model.sendMessage("Now?", to: helper)
        try await wait("and a third time") { pretend.last.heard.count == 3 && isQuiet(model, helper) }
        let third = pretend.last.heard[2].text
        #expect(third.hasPrefix("Since you were last asked, the conversation the person has with Claude went on.") && third.contains("Person: Make a page again") && !third.contains("Person: Make a page\n"))
        model.giveBack("The footer is missing.", from: helper)
        #expect(model.chat(id).draft == "Codex says:\n\nThe footer is missing.")
        // The other way round: Claude helps beside Codex, in the account that has the conversation.
        let other = try #require(model.startMaker(.grok, folder: home.project, message: "Hello")?.id)
        try await wait("Grok answers") { isQuiet(model, other) && model.crew.sessions[other]?.chat.items.count == 2 }
        let claude = try #require(model.askBeside(.claude, "Look at the page", from: other))
        try await answered(model, claude, 2, seconds: 15)
        #expect(model.record(claude)?.accountId == account && model.record(claude)?.maker == .claude)
        let chat = model.chat(claude), looking = Task { await chat.follow({ await model.conversationFile(claude) }, visible: { true }, opensArtifacts: { false }) }
        defer { looking.cancel() }
        try await wait("only the person's words show") { chat.entries.contains { if case .message(let item) = $0, case .user("Look at the page", _) = item.body { true } else { false } } }
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)
    }

    @Test func whoIsMeantByAMention() {
        #expect(Mention.begun("@codex ") == .codex && Mention.begun(" @Gemini, why") == .google && Mention.begun("@codex") == nil && Mention.begun("ask @codex ") == nil)
        #expect(Mention.read("@codex check it").map { "\($0.maker) \($0.words)" } == "codex check it")
        #expect(Mention.read("  @Gemini: which is faster?\nand why").map { "\($0.maker) \($0.words)" } == "google which is faster?\nand why")
        #expect(Mention.read("@codex، افحص الصفحة").map { "\($0.maker) \($0.words)" } == "codex افحص الصفحة")
        #expect(Mention.read("@codex") == nil && Mention.read("@codex.md is wrong") == nil && Mention.read("ask @codex about it") == nil && Mention.read("@src/a.swift fix it") == nil)
        #expect(Mention.matching("", in: [.codex, .grok]) == [.codex, .grok] && Mention.matching("g", in: Maker.allCases) == [.grok, .google])
    }
}
