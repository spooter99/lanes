import AppKit
import Foundation
import Testing
@testable import Lanes
@testable import LanesCore

/// Writing to a conversation beyond a plain message, with the demo's stand-in for Claude Code.
extension AppModelTests {
    @Test func whatIsWrittenAndNotSentSurvivesQuitting() async throws {
        let home = try TestHome()
        let model = await home.open()
        let account = try await home.account(in: model)
        let id = try #require(model.startSession(accountId: account, folder: home.project, remoteControl: false, message: "Make a page")).id
        try await answered(model, id, 2)
        let picture = home.url.appendingPathComponent("a.png")
        try Data("x".utf8).write(to: picture)
        let change = FileChange(path: "/x/a.ts", isNew: false, lines: [.init(.added, "one", 1)])
        let chat = model.chat(id)
        chat.draft = "Half a thought"
        chat.files = [picture, home.url.appendingPathComponent("gone.png")]
        chat.comments = [LineComment(on: change, at: 0, words: "Why?")]
        // Not on every key: a moment after the last one.
        func isSaved() -> Bool { (try? String(contentsOf: home.paths.draftsFile, encoding: .utf8))?.contains("Half a thought") == true }
        #expect(!isSaved())
        try await wait("saved") { isSaved() }
        chat.draft = "Half a thought, and the rest"
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)

        let again = await home.open()
        #expect(again.chat(id).draft == "Half a thought, and the rest")
        #expect(again.chat(id).files == [picture], "a file that's gone isn't offered")
        #expect(again.chat(id).comments.map(\.words) == ["Why?"])
        // The daily copies hold none of it.
        let copies = home.contents(home.paths.copiesDirectory)
        #expect(!copies.isEmpty && !copies.values.contains { String(decoding: $0, as: UTF8.self).contains("Half a thought") })
        // Removed with its conversation.
        again.forget(id)
        again.drafts.save()
        #expect(!FileManager.default.fileExists(atPath: home.paths.draftsFile.path))
        again.prepareToQuit()
    }

    @Test func theNewSessionPagesDraftIsKeptToo() throws {
        let home = try TestHome(), file = home.paths.draftsFile, start = StartDraft.shared
        let keeper = DraftKeeper(file: file)
        start.text = "Begin with this"
        start.files = [home.project]
        keeper.save()
        start.text = "something else"
        let next = DraftKeeper(file: file)
        #expect(start.text == "Begin with this" && start.files.map(\.path) == [home.project.path])
        (start.text, start.files) = ("", [])
        next.save()
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func aMessageStillWaitingWhenLanesQuitsIsThereNextTime() async throws {
        let home = try TestHome()
        let model = await home.open()
        let account = try await home.account(in: model)
        let session = try #require(model.startSession(accountId: account, folder: home.project, remoteControl: false, message: "Run the tests"))
        try await wait("a permission") { model.activity(of: session.id).needsYou }
        model.sendMessage("And then the footer", to: session.id)
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)
        #expect(await home.open().chat(session.id).draft == "And then the footer")
    }

    @Test func commentsGoTogetherAndWithTheWordsInTheBox() async throws {
        let home = try TestHome()
        let model = await home.open()
        let account = try await home.account(in: model)
        let id = try #require(model.startSession(accountId: account, folder: home.project, remoteControl: false, message: "Make a page")).id
        try await answered(model, id, 2)
        let chat = model.chat(id), change = FileChange(path: home.project.path + "/a.ts", isNew: false, lines: [.init(.added, "one", 1), .init(.added, "two", 2)])
        chat.comments = [LineComment(on: change, at: 0, words: "Why this page?"), LineComment(on: change, at: 1, words: "Page this")]
        model.sendComments(id)
        #expect(chat.comments.isEmpty)
        try await answered(model, id, 4)
        chat.draft = "On another page"
        chat.comments = [LineComment(on: change, at: 1, words: "Better")]
        model.sendWritten(id)
        #expect(chat.comments.isEmpty && chat.draft.isEmpty)
        try await answered(model, id, 6)
        #expect(await words(model, id).filter { $0.hasPrefix("You") }.dropFirst() == [
            "You: 2 comments on the changes:\n\n1. a.ts, line 1:\n   > one\n   Why this page?\n\n2. a.ts, line 2:\n   > two\n   Page this",
            "You: On another page\n\nA comment on a.ts, line 2:\n> two\nBetter"])
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)
    }

    @Test func aBranchCarriesOnAndTheOriginalStaysAsItIs() async throws {
        let home = try TestHome()
        let model = await home.open()
        let account = try await home.account(in: model)
        let id = try #require(model.startSession(accountId: account, folder: home.project, remoteControl: false, message: "Make a page")).id
        try await answered(model, id, 2)
        let original = try #require(await model.conversationFile(id)), before = try Data(contentsOf: original)

        let branch = try #require(model.branchOff(id)).id
        let record = try #require(model.records.first { $0.id == branch })
        #expect(record.accountId == account && record.folder == home.project.path && record.customTitle?.hasSuffix("(branch)") == true)
        #expect(record.conversationId != model.records.first { $0.id == id }?.conversationId)
        try await answered(model, branch, 2)
        model.sendMessage("Another page", to: branch)
        try await answered(model, branch, 4)
        #expect(try Data(contentsOf: original) == before)

        // Stopped before Claude Code saved a copy: it still shows the conversation, and is made again.
        model.stop(branch)
        try await wait("stopped") { model.terminals[branch]?.isRunning != true }
        let copy = try #require(await model.conversationFile(branch))
        #expect(copy != original)
        try FileManager.default.removeItem(at: copy)
        let shown = await model.conversationFile(branch)
        #expect(shown.map { ProjectKey.realPath($0).path } == ProjectKey.realPath(original).path)
        #expect(!model.isEmpty(record))
        model.sendMessage("One more page", to: branch)
        try await answered(model, branch, 4)
        #expect(await words(model, branch).filter { $0.hasPrefix("You") } == ["You: Make a page", "You: One more page"])
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)
    }

    @Test func aQuestionOnTheSideIsAnsweredBesideTheConversation() async throws {
        let home = try TestHome()
        let model = await home.open()
        let account = try await home.account(in: model)
        let id = try #require(model.startSession(accountId: account, folder: home.project, remoteControl: false, message: "Make a page")).id
        try await answered(model, id, 2)
        let chat = model.chat(id)
        // The same box, whichever way it's asked for.
        chat.draft = "/btw"
        model.sendWritten(id)
        #expect(chat.sideShown && chat.side.isEmpty && chat.draft.isEmpty)
        chat.draft = "/btw is the rounding right?"
        model.sendWritten(id)
        #expect(chat.side.map(\.question) == ["is the rounding right?"])
        // Something said meanwhile waits: its letters would be keys on that screen.
        try await Task.sleep(nanoseconds: 900_000_000)
        model.sendMessage("Another page", to: id)
        try await wait("the answer") { if case .answered? = chat.side.first?.state { return true } else { return false } }
        guard case .answered(let answer)? = chat.side.first?.state else { return }
        #expect(answer.hasPrefix("The totals are rounded once, at the end, in `src/cart.ts`.") && answer.hasSuffix("never needed it"))
        #expect(!chat.terminalShown)
        try await answered(model, id, 4)
        #expect(await words(model, id).filter { $0.hasPrefix("You") } == ["You: Make a page", "You: Another page"])

        // An answer that scrolls is read on Claude Code's own screen, which closes by itself after.
        model.askOnTheSide("everything about it?", in: id)
        try await wait("its screen") { chat.terminalShown }
        #expect(chat.side.last?.state == .onScreen && chat.screen?.command == "/btw")
        // As long as reading it takes at least: Lanes looks at that screen now and then, and on a busy Mac less often.
        try await Task.sleep(nanoseconds: 3_000_000_000)
        try await press("\u{1b}", in: model, id, until: "the card to close") { !chat.terminalShown }

        // Said right behind a question: it doesn't land on the answer's screen.
        model.askOnTheSide("and the tax?", in: id)
        model.sendMessage("A page about tax", to: id)
        try await answered(model, id, 6)
        if case .answered? = chat.side.last?.state {} else { Issue.record("no answer: \(String(describing: chat.side.last?.state))") }
        #expect(await words(model, id).filter { $0.hasPrefix("You") }.last == "You: A page about tax")
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)
    }

    @Test func goingBackPutsTheMessageInTheBoxAndTheNextOneGoesOnFromThere() async throws {
        let home = try TestHome()
        let model = await home.open()
        let account = try await home.account(in: model)
        let id = try #require(model.startSession(accountId: account, folder: home.project, remoteControl: false, message: "Make a page")).id
        try await answered(model, id, 2)
        model.sendMessage("Make it a longer page\nwith a footer", to: id)
        try await answered(model, id, 4)
        let chat = model.chat(id)
        let reading = Task { await chat.follow({ await model.conversationFile(id) }, visible: { true }, opensArtifacts: { false }) }
        defer { reading.cancel() }
        try await wait("the chat") { chat.entries.filter(\.isMessage).count == 2 }

        // The empty prompt's faint example isn't something typed.
        #expect(model.typedInPrompt(id) == "")
        model.goBack(to: "Make it a longer page", in: id)
        #expect(chat.terminalShown && chat.screen?.about?.contains("Make it a longer page") == true)
        let terminal = try #require(model.terminals[id]?.terminal)
        try await wait("the list") { model.screen(id).contains { $0.text.contains("Enter to continue") } }
        // As long as choosing takes: Lanes looks at that screen now and then, and on a busy Mac less often.
        try await Task.sleep(nanoseconds: 2_500_000_000)
        try await press("\r", in: model, id, until: "the choices") { model.screen(id).contains { $0.text.contains("Restore conversation") } }
        terminal.send(txt: "\r")
        // The card closes by itself, and the words are in Lanes' box, not in Claude Code's.
        try await wait("back in the chat", seconds: 25) { !chat.terminalShown }
        #expect(chat.draft == "Make it a longer page\nwith a footer")
        #expect(chat.wentBackTo == chat.entries.filter(\.isMessage).last?.id)
        try await wait("an empty prompt") { model.typedInPrompt(id) == "" }
        chat.draft = "Make it a shorter page"
        model.sendWritten(id)
        try await wait("its place") { chat.entries.filter(\.isMessage).count == 2 && chat.pending.isEmpty && chat.wentBackTo == nil }
        try await answered(model, id, 4)
        #expect(await words(model, id).filter { $0.hasPrefix("You") } == ["You: Make a page", "You: Make it a shorter page"])
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)
    }

    @Test func aMessageClaudeHasntReadCanBeTakenBack() async throws {
        let home = try TestHome()
        let model = await home.open()
        let account = try await home.account(in: model)
        let id = try #require(model.startSession(accountId: account, folder: home.project, remoteControl: false, message: "Go through the orders slowly")).id
        let chat = model.chat(id)
        try await wait("at work") { model.activity(of: id) == .working }
        model.sendMessage("Skip the old ones", to: id)
        try await wait("typed") { chat.inPrompt == nil && chat.outbox.isEmpty }
        try await Task.sleep(nanoseconds: 300_000_000)
        model.takeBack(try #require(chat.pending.last), in: id)
        try await wait("back in the box") { chat.draft == "Skip the old ones" }
        #expect(!chat.pending.contains { $0.text == "Skip the old ones" })
        try await wait("an empty prompt") { model.typedInPrompt(id) == "" }
        model.stop(id)
        try await wait("stopped") { model.terminals[id]?.isRunning != true }
        #expect(await words(model, id).filter { $0.hasPrefix("You") } == ["You: Go through the orders slowly"])

        // One Lanes still has goes straight back.
        chat.draft = ""
        chat.sent("Later")
        chat.outbox = ["Later"]
        model.takeBack(try #require(chat.pending.last), in: id)
        #expect(chat.draft == "Later" && chat.outbox.isEmpty)
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)
    }
}
