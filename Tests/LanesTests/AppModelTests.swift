import AppKit
import Foundation
import Testing
@testable import Lanes
@testable import LanesCore

/// A home folder with one account, and the demo's stand-in for Claude Code (scripts/demo/claude): it
/// saves conversations and reports how it's doing as the real one does, and never goes online.
@MainActor
final class TestHome {
    let url: URL
    let project: URL

    init() throws {
        _ = NSApplication.shared
        let fm = FileManager.default
        url = ProjectKey.realPath(fm.temporaryDirectory).appendingPathComponent("lanes-app-\(UUID().uuidString)", isDirectory: true)
        project = url.appendingPathComponent("projects/app", isDirectory: true)
        let bin = url.appendingPathComponent(".local/bin", isDirectory: true)
        for folder in [project, bin] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        try fm.copyItem(at: root.appendingPathComponent("scripts/demo/claude"), to: bin.appendingPathComponent("claude"))
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    var paths: AppPaths { AppPaths.standard(environment: ["LANES_TEST_HOME": url.path]) }
    var previewPaths: AppPaths { AppPaths.standard(environment: ["LANES_TEST_HOME": url.path], preview: true) }

    /// Every file under a folder with what's in it, to see whether anything changed.
    func contents(_ folder: URL) -> [String: Data] {
        var out: [String: Data] = [:]
        guard let files = FileManager.default.enumerator(atPath: folder.path) else { return out }
        for case let file as String in files { out[file] = (try? Data(contentsOf: folder.appendingPathComponent(file))) ?? Data() }
        return out
    }

    /// Lanes as it opens on this home.
    func open(_ change: (inout Preferences) -> Void = { _ in }) async -> AppModel {
        let model = AppModel(paths: paths)
        model.updatePreferences(change)
        await model.bootstrap()
        return model
    }

    func account(in model: AppModel) async throws -> UUID {
        let account = Account(name: "Work", color: .teal, folder: .custom(path: url.appendingPathComponent(".claude-accounts/work").path))
        model.addAccount(account)
        try await wait("signed in") { model.status(account.id).auth?.loggedIn == true }
        return account.id
    }
}

/// GitHub's Macs have three cores and run every test at once: what takes a second here can take ten there.
/// So can it on a Mac that's busy with other builds.
let patience: Double = {
    guard ProcessInfo.processInfo.environment["CI"] == nil else { return 8 }
    var load = [0.0]
    return getloadavg(&load, 1) == 1 && load[0] > 1.5 * Double(ProcessInfo.processInfo.activeProcessorCount) ? 4 : 1
}()

/// What Lanes would tell the person can be heard by one test at a time.
@MainActor
func nobodyListens() async throws { try await wait("the other test to stop listening", seconds: 40) { Notifier.shared.instead == nil } }

@MainActor
func wait(_ what: String, seconds: Double = 8, _ done: () -> Bool) async throws {
    let end = Date().addingTimeInterval(seconds * patience)
    while !done() {
        guard Date() < end else { Issue.record("waited too long: \(what)"); throw CancellationError() }
        try await Task.sleep(nanoseconds: 40_000_000)
    }
}

/// A key on Claude Code's own screen. On a busy Mac that can be drawn before it listens: then the key is pressed again.
@MainActor
func press(_ key: String, in model: AppModel, _ id: UUID, until what: String, _ done: () -> Bool) async throws {
    for _ in 0..<5 {
        model.terminals[id]?.terminal.send(txt: key)
        for _ in 0..<100 where !done() { try await Task.sleep(nanoseconds: 40_000_000) }
        if done() { return }
    }
    try await wait(what, done)
}

@MainActor
func words(_ model: AppModel, _ id: UUID) async -> [String] {
    guard let file = await model.conversationFile(id) else { return [] }
    return ChatTranscript().updated(from: file).items.compactMap {
        switch $0.body { case .user(let text, _): return "You: " + text; case .text(let text): return "Claude: " + text; default: return nil }
    }
}

/// Waits until the conversation holds this many messages, and Claude is done.
@MainActor
func answered(_ model: AppModel, _ id: UUID, _ count: Int, seconds: Double = 8) async throws {
    let end = Date().addingTimeInterval(seconds * patience)
    while true {
        if model.isQuiet(id), await words(model, id).count >= count { return }
        guard Date() < end else { Issue.record("no answer: \(await words(model, id))"); throw CancellationError() }
        try await Task.sleep(nanoseconds: 60_000_000)
    }
}

@Suite("The app, from start to quit")
@MainActor
struct AppModelTests {
    /// Lanes ended before anything was said in it. It has only just opened again, and doesn't know that yet.
    @Test func oneThatWasNeverSavedStartsInsteadOfFailingToResume() async throws {
        let home = try TestHome(), model = await home.open(), account = try await home.account(in: model)
        let record = SessionRecord(accountId: account, name: "app", folder: home.project.path, conversationId: UUID().uuidString.lowercased(), remoteControl: false, browserControl: false, running: true)
        model.addRecord(record)
        #expect(!model.isEmpty(record))
        model.sendMessage("Make a page", to: record.id)
        try await answered(model, record.id, 2)
        #expect(model.banner == nil && model.records.count == 1)
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)
    }

    @Test func aConversationFromFirstMessageToQuitAndBack() async throws {
        let home = try TestHome()
        let model = await home.open()
        let account = try await home.account(in: model)
        let session = try #require(model.startSession(accountId: account, folder: home.project, remoteControl: false, message: "Run the tests"))
        let id = session.id

        // The first message waits for Claude Code, then a permission waits for the person.
        try await wait("a permission") { model.activity(of: id).needsYou }
        #expect(model.waiting.map(\.id) == [id])
        // Something sent meanwhile mustn't answer the question: it's held back.
        model.sendMessage("And then the footer", to: id)
        #expect(model.chat(id).outbox == ["And then the footer"])
        session.terminal.send(txt: "1")
        try await wait("the next message to go") { model.chat(id).outbox.isEmpty }
        try await wait("a second permission") { model.activity(of: id).needsYou }
        session.terminal.send(txt: "1")
        try await wait("the answer") { model.isQuiet(id) }
        #expect(await words(model, id) == ["You: Run the tests", "Claude: Done. All 12 tests pass.", "You: And then the footer", "Claude: Done. All 12 tests pass."])

        // Quitting waits for the program to end, and the conversation is offered next time.
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)
        #expect(!session.isRunning)
        let again = await home.open()
        #expect(again.resumable.map(\.id) == [id])
        await again.resumeAll()
        try await wait("resumed") { again.activity(of: id) == .idle && again.terminals[id]?.wasReady == true }
        #expect(again.resumable.isEmpty)
        #expect(await words(again, id).count == 4)
        again.prepareToQuit()
        await again.finishQuitting(limit: 5)
    }

    @Test func stopSleepAndWakeByWriting() async throws {
        let home = try TestHome()
        let model = await home.open()
        let account = try await home.account(in: model)
        let id = try #require(model.startSession(accountId: account, folder: home.project, remoteControl: false, message: "Make a page")).id
        try await answered(model, id, 2)

        model.stop(id)
        try await wait("stopped") { model.terminals[id]?.isRunning != true }
        #expect(model.activity(of: id) == .stopped)
        #expect(model.records.first?.running == false)

        // Writing to it is all it takes to continue.
        model.sendMessage("Another page", to: id)
        try await answered(model, id, 4)

        model.sleep(id)
        try await wait("asleep") { model.terminals[id] == nil }
        #expect(model.records.first?.asleep == true)
        model.sendMessage("One more page", to: id)
        #expect(model.records.first?.asleep == false)
        try await answered(model, id, 6)
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)
    }

    @Test func everythingInTheListCanBeRemovedAndNothingElseIs() async throws {
        let home = try TestHome()
        let model = await home.open()
        let account = try await home.account(in: model)
        let first = try #require(model.startSession(accountId: account, folder: home.project, remoteControl: false, message: "Make a page")).id
        try await answered(model, first, 2)
        let file = try #require(await model.conversationFile(first))
        // Not while it runs.
        model.forget(first)
        #expect(model.records.count == 1)
        model.stop(first)
        try await wait("stopped") { model.terminals[first]?.isRunning != true }
        model.forget(first)
        #expect(model.records.isEmpty && model.selectedSessions.isEmpty)
        #expect(FileManager.default.fileExists(atPath: file.path))

        // Lanes forgot it; Claude Code didn't, so it's in the account's history and opens again.
        model.readHistory()
        try await wait("found again") { !model.earlier(account).isEmpty }
        let entry = try #require(model.earlier(account).first)
        model.openEarlier(entry, accountId: account)
        #expect(model.records.count == 1 && model.earlier(account).isEmpty)
        #expect(model.terminals.isEmpty)
    }

    @Test func aScheduledSessionStartsOnceAndLeavesTheScreenAlone() async throws {
        let home = try TestHome()
        let model = await home.open()
        let account = try await home.account(in: model)
        let now = Calendar.current.dateComponents([.hour, .minute], from: Date())
        model.setSchedule(Schedule(accountId: account, folder: home.project.path, message: "Make a page", days: Set(1...7), hour: now.hour!, minute: now.minute!,
                                   createdAt: Date().addingTimeInterval(-600)))
        model.openPage(.home)
        model.openSettings(.look)
        model.runSchedules()
        model.runSchedules()
        #expect(model.records.count == 1)
        #expect(model.selectedSessions.isEmpty && model.page == .home && model.settingsPart == .look)
        try await wait("its message to go") { model.records.first.map { model.chat($0.id).outbox.isEmpty } == true }
        #expect(AppModel(paths: home.paths).schedules.first?.lastRun != nil)

        // Its folder has gone: it says so, and leaves nothing dead in the list. Settings stays open.
        var gone = try #require(model.schedules.first)
        (gone.id, gone.folder, gone.lastRun) = (UUID(), home.url.appendingPathComponent("gone").path, nil)
        model.setSchedule(gone)
        model.openSettings(.look)
        // Not known yet whether the account is signed in: it waits.
        let auth = model.statuses[account]?.auth
        model.statuses[account]?.auth = nil
        model.runSchedules()
        #expect(model.schedules.last?.lastRun == nil && model.banner == nil)
        model.statuses[account]?.auth = auth
        model.runSchedules()
        #expect(model.schedules.last?.lastRun != nil && model.banner?.contains("isn't there any more") == true)
        #expect(model.records.count == 1 && model.settingsPart == .look)
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)
    }

    /// A question can come between a message's words and its Return, which would then be the answer.
    @Test func returnNeverAnswersAQuestionThatCameMeanwhile() async throws {
        let home = try TestHome()
        let model = await home.open()
        let account = try await home.account(in: model)
        let session = try #require(model.startSession(accountId: account, folder: home.project, remoteControl: false, message: "Run the tests"))
        let id = session.id
        try await wait("at work") { model.activity(of: id) == .working }
        try await Task.sleep(nanoseconds: 500_000_000)
        // Long enough that its Return is due after the question.
        let long = String(repeating: "and the footer too, ", count: 1_200) + "please"
        model.sendMessage(long, to: id)
        model.sendMessage("Then the header", to: id)
        try await wait("a permission") { model.activity(of: id).needsYou }
        try await Task.sleep(nanoseconds: 1_600_000_000)
        #expect(model.activity(of: id).needsYou)
        session.terminal.send(txt: "1")
        // Then each goes, as a message of its own.
        for next in 1...2 {
            try await wait("the answer to \(next)") { !model.activity(of: id).needsYou }
            try await wait("question \(next + 1)", seconds: 12) { model.activity(of: id).needsYou }
            try await Task.sleep(nanoseconds: 300_000_000)
            session.terminal.send(txt: "1")
        }
        try await answered(model, id, 6)
        #expect(await words(model, id).filter { $0.hasPrefix("You") } == ["You: Run the tests", "You: " + long, "You: Then the header"])
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)
    }

    @Test func nothingWrittenIsLostWhenTheConversationCantTakeIt() async throws {
        let home = try TestHome()
        let model = await home.open()
        let account = try await home.account(in: model)
        let id = try #require(model.startSession(accountId: account, folder: home.project, remoteControl: false, message: "Make a page")).id
        try await answered(model, id, 2)

        // A menu left open would take the words as a choice.
        model.sendCommand("/model", to: id)
        try await wait("the menu") { model.chat(id).terminalShown }
        try await Task.sleep(nanoseconds: 600_000_000)
        model.chat(id).terminalShown = false
        model.sendMessage("Another page", to: id)
        #expect(model.chat(id).draft == "Another page" && model.chat(id).terminalShown && model.chat(id).outbox.isEmpty)
        model.terminals[id]?.terminal.send(txt: "\u{1b}")
        try await Task.sleep(nanoseconds: 400_000_000)
        model.chat(id).draft = ""

        // While it's stopping: it's picked up again, beside what else is open.
        let other = try #require(model.startTerminal(accountId: account, folder: home.project)).id
        model.selectedSessions = [id, other]
        model.stop(id)
        model.sendMessage("Another page", to: id)
        try await answered(model, id, 4)
        #expect(model.selectedSessions == [id, other])

        // Open in another program since Lanes last asked: no second copy, and the words come back.
        model.stop(id)
        try await wait("stopped") { model.terminals[id]?.isRunning != true }
        let conversation = try #require(model.records.first { $0.id == id }?.conversationId)
        let agents = home.url.appendingPathComponent(".claude-accounts/work/agents.json")
        try Data(#"[{"pid":1,"kind":"interactive","sessionId":"\#(conversation)","cwd":"/"}]"#.utf8).write(to: agents)
        model.statuses[account]?.agentsCheckedAt = Date(timeIntervalSinceNow: -60)
        model.statuses[account]?.agents = []
        model.sendMessage("One more page", to: id)
        try await wait("the words back") { model.chat(id).draft == "One more page" }
        #expect(model.terminals[id]?.isRunning != true && model.chat(id).outbox.isEmpty && !model.chat(id).pending.contains { $0.text == "One more page" })
        try FileManager.default.removeItem(at: agents)
        await model.refreshSessions(account)

        // Its folder is gone.
        model.chat(id).draft = ""
        try FileManager.default.moveItem(at: home.project, to: home.url.appendingPathComponent("moved"))
        model.sendMessage("/tmp/a.png", to: id)
        #expect(model.chat(id).draft == "/tmp/a.png" && model.chat(id).outbox.isEmpty)
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)
    }

    /// Claude Code's last answer about what's open still names a session that has just gone to sleep.
    @Test func writingWakesOneThatFellAsleepAMomentAgo() async throws {
        let home = try TestHome()
        let model = await home.open()
        let account = try await home.account(in: model)
        let session = try #require(model.startSession(accountId: account, folder: home.project, remoteControl: false, message: "Make a page")), id = session.id
        try await answered(model, id, 2)
        let pid = try #require(session.pid), record = try #require(model.records.first)
        let agents = home.url.appendingPathComponent(".claude-accounts/work/agents.json")
        try Data(#"[{"pid":\#(pid),"kind":"interactive","sessionId":"\#(record.conversationId)","cwd":"/"}]"#.utf8).write(to: agents)
        await model.refreshSessions(account)
        model.sleep(id)
        try await wait("asleep") { model.terminals[id] == nil }
        #expect(!model.openElsewhere(try #require(model.records.first)))
        // Asked again, and it's still there: somebody else has it.
        await model.refreshSessions(account)
        #expect(model.openElsewhere(try #require(model.records.first)))
        try FileManager.default.removeItem(at: agents)
        await model.refreshSessions(account)
        model.sendMessage("Another page", to: id)
        try await answered(model, id, 4)
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)
    }

    /// Claude Code crashes, or is quit, under a chat: the chat stays, with what was waiting back in its box.
    @Test func aChatStaysWhenClaudeCodeEnds() async throws {
        let home = try TestHome()
        let model = await home.open()
        let account = try await home.account(in: model)
        let session = try #require(model.startSession(accountId: account, folder: home.project, remoteControl: false, message: "Run the tests")), id = session.id
        try await wait("a permission") { model.activity(of: id).needsYou }
        model.sendMessage("Then the footer", to: id)
        kill(try #require(session.pid), SIGKILL)
        try await wait("its end") { !session.isRunning }
        try await Task.sleep(nanoseconds: 200_000_000)
        #expect(model.showsChat(id) && model.terminals[id]?.isRunning == false && model.banner?.contains("Claude Code quit") == true)
        #expect(model.chat(id).draft == "Then the footer" && model.chat(id).outbox.isEmpty && !model.chat(id).pending.contains { $0.text == "Then the footer" })
        model.chat(id).draft = ""
        model.sendMessage("Make a page", to: id)
        try await wait("carrying on") { model.isQuiet(id) && model.chat(id).outbox.isEmpty }

        // In its terminal, a shell takes over there, as before.
        model.toggleChat(id)
        #expect(!model.showsChat(id))
        kill(try #require(model.terminals[id]?.pid), SIGKILL)
        try await wait("a shell") { model.isShellAfterClaude(id) }
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)
    }

    /// What's learnt about an account while its sign-in is being checked isn't written over.
    @Test func checkingTheSignInLeavesTheRestAlone() async throws {
        let home = try TestHome()
        let model = await home.open()
        let account = try await home.account(in: model)
        let check = Task { await model.refreshAuth(account) }
        // It lasts only a moment: looked for without a pause.
        while !model.status(account).checkingAuth { await Task.yield() }
        var last = 0
        while model.status(account).checkingAuth { last += 1; model.statuses[account]?.browsersError = "\(last)"; try await Task.sleep(nanoseconds: 2_000_000) }
        await check.value
        #expect(model.status(account).browsersError == "\(last)" && model.status(account).auth?.planName == "Max")
        model.prepareToQuit()
    }

    /// Asking what runs in an account starts Claude Code: often only for the one you're looking at.
    @Test func onlyTheAccountOnScreenIsAskedAboutAllTheTime() async throws {
        let home = try TestHome()
        let model = await home.open()
        let account = try await home.account(in: model), other = UUID()
        #expect(model.looksOften(account), "its page is open")
        let terminal = try #require(model.startTerminal(accountId: account, folder: home.project))
        model.openPage(.home)
        #expect(!model.looksOften(account) && !model.looksOften(other))
        model.show(terminal.id)
        #expect(model.looksOften(account) && !model.looksOften(other))
        // Never so rarely that what's on screen would be out of date, and hardly at all while nobody sees it.
        #expect(await model.refreshSessions(account))
        let now = Date(), later = now.addingTimeInterval(60)
        #expect(model.asksAgain(account, isSeen: true, now: later) == 15 && model.asksAgain(account, isSeen: false, now: later) == 240 && model.asksAgain(other, isSeen: true, now: later) == 60)
        // Something ended there: that's known sooner, whoever looks.
        model.stop(terminal.id)
        try await wait("it ended") { !model.isRunning(terminal.id) }
        let claude = try #require(model.startSession(accountId: account, folder: home.project, remoteControl: false))
        model.stop(claude.id)
        try await wait("Claude ended") { !claude.isRunning }
        // Unless it was asked since, as it may have been just now.
        model.statuses[account]?.agentsCheckedAt = now
        #expect(model.asksAgain(account, isSeen: true) == 5 && model.asksAgain(account, isSeen: false) == 60)
        model.openPage(.home)
        #expect(model.asksAgain(account, isSeen: true) == 18)
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)
    }

    @Test func claudeStartedByHandStaysInItsTerminal() async throws {
        let home = try TestHome()
        let model = await home.open { $0.openAsChat = true }
        let account = try await home.account(in: model)
        let terminal = try #require(model.startTerminal(accountId: account, folder: home.project))
        terminal.terminal.send(txt: "'\(home.url.path)/.local/bin/claude' --session-id \(UUID().uuidString.lowercased())\r")
        try await wait("Claude inside") { model.showsClaude(terminal.id) }
        #expect(!model.showsChat(terminal.id))
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)
    }

    @Test func aMessageSaidBeforeWaitsForItsOwnPlace() async throws {
        let home = try TestHome()
        let file = home.url.appendingPathComponent("a.jsonl")
        func line(_ text: String) -> String { #"{"type":"user","uuid":"\#(UUID().uuidString)","message":{"role":"user","content":"\#(text)"}}"# + "\n" }
        try Data(line("continue").utf8).write(to: file)
        let chat = ChatStore(id: UUID())
        let reading = Task { await chat.follow({ file }, visible: { true }, opensArtifacts: { false }) }
        defer { reading.cancel() }
        try await wait("the first") { chat.entries.count == 1 }
        chat.sent("continue")
        func add(_ text: String) throws { let h = try FileHandle(forWritingTo: file); try h.seekToEnd(); try h.write(contentsOf: Data(line(text).utf8)); try h.close() }
        try add("something else")
        try await wait("the next") { chat.entries.count == 2 }
        #expect(chat.pending.count == 1)
        try add("continue")
        try await wait("its own") { chat.pending.isEmpty }
        #expect(chat.entries.count == 3)
        // A command, with the words after it written down or not.
        chat.sent("/plan fix the footer")
        #expect(chat.pending.map(\.text) == ["/plan fix the footer"])
        try add("<command-name>/plan</command-name><command-args>fix the footer</command-args>")
        try await wait("the command") { chat.pending.isEmpty }
        chat.sent("/plan the header")
        try add("<command-name>/plan</command-name>")
        try await wait("the command by its name") { chat.pending.isEmpty }
    }

    /// Return after a backslash is only a new line in Claude Code: the message would stay in its prompt, and the next one join it.
    @Test func aMessageThatEndsInABackslashGoes() async throws {
        let home = try TestHome()
        let model = await home.open()
        let account = try await home.account(in: model)
        let id = try #require(model.startSession(accountId: account, folder: home.project, remoteControl: false, message: #"Make a page about C:\"#)).id
        try await answered(model, id, 2)
        model.sendMessage("Another page", to: id)
        try await answered(model, id, 4)
        #expect(await words(model, id).filter { $0.hasPrefix("You") } == [#"You: Make a page about C:\"#, "You: Another page"])
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)
    }

    /// Quitting, or a crash, with something written and something still waiting to go: it's all in the box next time.
    @Test func whatWasntSentIsThereNextTime() async throws {
        let home = try TestHome()
        let model = await home.open()
        let account = try await home.account(in: model)
        let id = try #require(model.startSession(accountId: account, folder: home.project, remoteControl: false, message: "Run the tests")).id
        try await wait("a permission") { model.activity(of: id).needsYou }
        let picture = home.project.appendingPathComponent("صورة 1.png")
        try Data("x".utf8).write(to: picture)
        model.sendMessage("Then the footer", to: id)
        model.chat(id).draft = "And one more thing"
        model.chat(id).files = [picture]
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)
        let mode = try FileManager.default.attributesOfItem(atPath: home.paths.draftsFile.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)

        let again = await home.open()
        #expect(again.chat(id).draft == "Then the footer\n\nAnd one more thing" && again.chat(id).outbox.isEmpty)
        #expect(again.chat(id).files.map(\.lastPathComponent) == ["صورة 1.png"])
        // Not opened this time: it's still kept. Sent or cleared: it goes.
        again.chats = [:]
        again.drafts.save()
        #expect(AppModel(paths: home.paths).drafts.has(id))
        again.chat(id).draft = ""
        again.chat(id).files = []
        again.drafts.save()
        #expect(!FileManager.default.fileExists(atPath: home.paths.draftsFile.path))
        again.prepareToQuit()
    }

    /// Dozens of sessions come back a few at a time, and what's on screen stays there.
    @Test func resumeAllStartsAFewAtATime() async throws {
        let home = try TestHome()
        let model = await home.open()
        let account = try await home.account(in: model)
        let ids = (0..<7).compactMap { _ in model.startSession(accountId: account, folder: home.project, remoteControl: false, message: "Make a page")?.id }
        for id in ids { try await answered(model, id, 2, seconds: 20) }
        let terminal = try #require(model.startTerminal(accountId: account, folder: home.project)).id
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)

        // Opened and quit again without an answer to the offer: it's still there the next time.
        let between = await home.open()
        #expect(between.resumable.count == 8)
        between.prepareToQuit()
        await between.finishQuitting(limit: 5)
        let again = await home.open()
        #expect(Set(again.resumable.map(\.id)) == Set(ids + [terminal]))
        again.openSettings(.look)
        var most = 0
        let all = Task { await again.resumeAll() }
        // Asked twice, it still starts each once.
        Task { await again.resumeAll() }
        try await wait("all of them", seconds: 30) {
            most = max(most, again.terminals.values.filter { $0.kind == .claude && $0.runState == .running && !$0.wasReady }.count)
            return again.resumable.isEmpty
        }
        await all.value
        #expect(most <= 3 && !again.resumingAll)
        #expect(again.selectedSessions.isEmpty && again.settingsPart == .look)
        try await wait("ready") { ids.allSatisfy { again.activity(of: $0) == .idle } && again.terminals[terminal]?.isRunning == true }
        again.prepareToQuit()
        await again.finishQuitting(limit: 5)
        #expect(again.terminals.values.filter(\.isRunning).isEmpty)
        // Asked to quit once more while they were ending.
        again.prepareToQuit()
        #expect(again.records.filter(\.running).count == 8)
    }

    /// A long conversation nobody looks at gives its memory back, and reads the same when it's opened again.
    @Test func aConversationLeftAloneIsLetGo() async throws {
        let home = try TestHome()
        let file = home.url.appendingPathComponent("a.jsonl")
        try Data((#"{"type":"user","uuid":"1","message":{"role":"user","content":"hello"}}"# + "\n").utf8).write(to: file)
        let chat = ChatStore(id: UUID())
        func look() -> Task<Void, Never> { Task { await chat.follow({ file }, visible: { true }, opensArtifacts: { false }) } }
        var reading = look()
        try await wait("read") { chat.entries.count == 1 }
        chat.draft = "half a thought"
        chat.rest(after: 0)
        #expect(chat.entries.count == 1, "not while it's on screen")
        reading.cancel()
        await reading.value
        chat.rest()
        #expect(chat.entries.count == 1, "not right away")
        chat.rest(after: 0)
        #expect(chat.entries.isEmpty && !chat.loaded && chat.draft == "half a thought")
        reading = look()
        try await wait("read again") { chat.entries.count == 1 }
        reading.cancel()
    }

    @Test func repliesLeftByEndedSessionsAreCleanedUp() async throws {
        let home = try TestHome()
        try AppPaths.ensurePrivateDirectory(home.paths.liveDirectory)
        let left = home.paths.liveDirectory.appendingPathComponent("\(UUID().uuidString).jsonl")
        try Data("{}".utf8).write(to: left)
        let model = await home.open()
        #expect(!FileManager.default.fileExists(atPath: left.path))
        model.prepareToQuit()
    }

    /// The one an owner tries beside their real Lanes: it sees the accounts, and changes nothing of theirs.
    @Test func aPreviewLeavesTheRealLanesAndTheAccountsAlone() async throws {
        let home = try TestHome(), fm = FileManager.default
        let main = home.url.appendingPathComponent(".claude"), folder = home.url.appendingPathComponent(".claude-accounts/work")
        try fm.createDirectory(at: main.appendingPathComponent("skills/x"), withIntermediateDirectories: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("Be brief.".utf8).write(to: main.appendingPathComponent("CLAUDE.md"))
        try Data("x".utf8).write(to: main.appendingPathComponent("skills/x/SKILL.md"))

        let real = AppModel(paths: home.paths)
        var account = Account(name: "Work", color: .teal, folder: .custom(path: folder.path))
        account.sharing = .all
        real.addAccount(account)
        real.prepareToQuit()
        let support = home.paths.appSupport
        #expect(fm.fileExists(atPath: home.paths.accountsFile.path))
        let before = home.contents(support), accountBefore = home.contents(folder), mainBefore = home.contents(main)

        let preview = AppModel(paths: home.previewPaths)
        await preview.bootstrap()
        #expect(preview.accounts.map(\.id) == [account.id] && preview.banner?.contains("preview") == true)
        #expect(preview.paths.appSupport.lastPathComponent == "Lanes Preview")
        try await wait("signed in") { preview.status(account.id).auth?.loggedIn == true }
        try await wait("asked what's open") { preview.knowsWhatsOpen(account.id) }
        #expect(preview.applySharingIfSafe(account.id))
        await preview.signOut(account.id)
        #expect(preview.banner == AppModel.previewLeavesAlone && preview.trashBlocker(account) == AppModel.previewLeavesAlone)
        await preview.removeAccount(account, signOutAndTrash: true)
        #expect(preview.accounts.isEmpty && fm.fileExists(atPath: folder.path))
        preview.prepareToQuit()
        #expect(home.contents(support) == before, "the real Lanes' own data")
        #expect(home.contents(folder) == accountBefore, "the account's folder")
        #expect(home.contents(main) == mainBefore, "the main folder")

        // The same in the real one does change the folder, so the checks above mean something.
        let again = AppModel(paths: home.paths)
        await again.bootstrap()
        try await wait("asked what's open") { again.knowsWhatsOpen(account.id) }
        #expect(again.applySharingIfSafe(account.id))
        #expect(home.contents(folder) != accountBefore)
        again.prepareToQuit()
    }
}

extension Process {
    /// Not `waitUntilExit`: for a program that ends quickly it can wait for ever, and all the other tests with it.
    func waitForEnd() { while isRunning { usleep(2_000) } }
}
