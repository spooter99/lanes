import AppKit
import Foundation
import Testing
@testable import Lanes
@testable import LanesCore

/// The other makers' agents outside the chat: in the lists, the menus, the schedules and the search.
@MainActor
@Suite("Other makers around the chat", .serialized) struct AgentPlacesTests {
    private func quiet(_ model: AppModel, _ id: UUID) -> Bool { [.idle, .unseen].contains(model.activity(of: id)) }

    @Test func theyHaveLanesOfTheirOwnAndHelpersStandUnderWhatTheyHelp() async throws {
        let home = try TestHome(), (model, _) = try await home.openWithMakers()
        let account = try await home.account(in: model)
        let main = try #require(model.startSession(accountId: account, folder: home.project, message: "Make a page")?.id)
        let codex = try #require(model.startMaker(.codex, folder: home.project, message: "Fix the total")?.id)
        let helper = try #require(model.startMaker(.grok, folder: home.project, message: "Look it over", beside: main)?.id)
        // Grok's only one stands under Claude's, so there's no empty lane for it.
        #expect(model.sidebarGroups.map(\.kind) == [account, Maker.codex.lane!].map(ConversationGroup.Kind.account))
        #expect(model.sidebarGroups.map(\.ids) == [[main, helper], [codex]] && model.sidebarGroups[0].under == [helper])
        #expect(model.whose(codex) == .agent(.codex) && model.whose(main) == model.account(account).map(Whose.account) && model.name(model.whose(helper)) == "Grok")

        // Turned off, it isn't there, and nothing of it runs. What was said stays.
        try await wait("answered") { quiet(model, codex) }
        model.setMaker(.codex, on: false)
        try await wait("closed") { model.crew.open.allSatisfy { $0.maker != .codex } }
        #expect(!model.sidebarGroups.flatMap(\.ids).contains(codex) && model.record(codex) != nil && model.others(for: model.record(main)!).map(\.maker) == [.grok])
        model.setMaker(.codex, on: true)
        #expect(model.sidebarGroups.flatMap(\.ids).contains(codex))
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)
    }

    @Test func aConversationAnotherAgentHasIsItsOwnEverywhere() async throws {
        let home = try TestHome(), (model, pretend) = try await home.openWithMakers()
        let account = try await home.account(in: model)
        let id = try #require(model.startSession(accountId: account, folder: home.project, message: "Make a page")?.id)
        try await answered(model, id, 2)
        #expect(model.showsClaude(id) && model.canChat(id))
        await model.handOver(id, to: MakerChoice(maker: .codex), saying: "Now add a test")
        try await wait("Codex answers") { quiet(model, id) && !pretend.links.isEmpty }
        let record = try #require(model.record(id))
        // No terminal of Claude Code's to switch to, nothing on claude.ai; and back only to its own account.
        #expect(!model.showsClaude(id) && !model.canChat(id) && model.showsChat(id))
        #expect(model.whose(id) == .agent(.codex) && model.whoseInFull(record).contains("belongs to \(model.displayName(account))"))
        #expect(model.others(for: record) == [MakerChoice(maker: .claude, account: account), MakerChoice(maker: .grok)])
        #expect(model.ownId(record) == "thread-1" && model.canSave(record))
        // Still in its account's group, and in reach of the keys that go from one running one to the next.
        #expect(model.sidebarGroups.first { $0.kind == .account(account) }?.ids == [id])
        model.openPage(.home)
        model.focusPane(0)
        #expect(model.selectedSessions == [id])
        #expect(model.liveConversations(in: home.project) == 1)
        // Its program can be open with nothing going on: that keeps nobody from taking it off the list.
        #expect(model.isRunning(id))
        model.removeFromList(id)
        try await wait("it's gone") { model.record(id) == nil }
        #expect(!FileManager.default.fileExists(atPath: home.paths.chatsDirectory.appendingPathComponent("\(id.uuidString).jsonl").path))
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)
    }

    @Test func choosingTheAgentFromTheKeysOpensTheModelList() async throws {
        let home = try TestHome(), (model, _) = try await home.openWithMakers()
        let id = try #require(model.startMaker(.grok, folder: home.project)?.id)
        model.chooseAgent(id)
        #expect(model.chat(id).choosing)
        model.chooseAgent(id)
        #expect(!model.chat(id).choosing)
        #expect(Shortcut.all.contains { $0.keys == "⌥ ⌘ M" })
        model.prepareToQuit()
    }

    @Test func aScheduleCanBeAnyAgents() async throws {
        let home = try TestHome(), (model, pretend) = try await home.openWithMakers()
        var said: [String] = []
        try await nobodyListens()
        Notifier.shared.instead = { title, body in if title == "Scheduled session started" { said.append(body) } }
        defer { Notifier.shared.instead = nil }
        let start = Calendar.current.dateComponents([.hour, .minute], from: Date())
        var schedule = Schedule(accountId: Maker.codex.lane!, folder: home.project.path, message: "Review the commits", days: Set(1...7), hour: start.hour!, minute: start.minute!, createdAt: Date().addingTimeInterval(-3600))
        #expect(schedule.maker == .codex)
        model.setSchedule(schedule)
        let page = model.page
        model.runSchedules()
        let record = try #require(model.records.first)
        #expect(record.maker == .codex && record.accountId == Maker.codex.lane && model.selectedSessions.isEmpty && model.page == page && said == ["Review the commits"])
        try await wait("it has the message") { pretend.links.last?.heard.map(\.text) == ["Review the commits"] }
        model.runSchedules()
        #expect(model.records.count == 1)
        // One that can't start says so, and by name.
        schedule.accountId = Maker.google.lane!
        model.runSchedule(schedule)
        #expect(model.records.count == 1 && model.banner?.contains("Gemini") == true)
        model.prepareToQuit()
    }

    @Test func whatWasSaidWithThemIsFound() async throws {
        let home = try TestHome(), (model, _) = try await home.openWithMakers()
        let id = try #require(model.startMaker(.codex, folder: home.project, message: "Look at the voucher")?.id)
        try await wait("answered") { quiet(model, id) && model.crew.sessions[id]?.chat.items.count == 2 }
        model.crew.sessions[id]?.chat.save()
        model.setSearchInside(true)
        // In the background, behind everything else the Mac does.
        try await wait("read", seconds: 60) { model.searchIndex != nil && !model.indexing }
        let found = await model.search("voucher")
        #expect(found.map(\.id) == [id.uuidString] && found.first?.whose == .agent(.codex) && found.first?.entry.title == "Look at the voucher")
        model.openPage(.home)
        model.open(try #require(found.first))
        #expect(model.selectedSessions == [id])
        let place = home.url.appendingPathComponent("out.md")
        await model.writeMarkdown(title: model.title(of: id), folder: home.project.path, to: place) { await model.allItems(id) }
        #expect(try String(contentsOf: place, encoding: .utf8).contains("## Codex\n\nReply 1"))
        model.prepareToQuit()
    }

    @Test func quittingAsksAboutAnAgentOnlyWhileItWorks() async throws {
        let home = try TestHome(), (model, pretend) = try await home.openWithMakers()
        pretend.holds = true
        let id = try #require(model.startMaker(.codex, folder: home.project, message: "Go")?.id)
        try await wait("it works") { model.agentsWorking.map(\.id) == [id] }
        pretend.last.say(.ended(.done))
        try await wait("it's done") { quiet(model, id) }
        #expect(model.agentsWorking.isEmpty && model.isRunning(id))
        model.prepareToQuit()

        let alone = AppDelegate.quitQuestion(sessions: 0, terminals: 0, agents: [.codex])
        #expect(alone.message == "Quit Lanes while Codex is working?" && alone.information.hasPrefix("It stops in the middle"))
        #expect(AppDelegate.quitQuestion(sessions: 0, terminals: 0, agents: [.codex, .grok]).message == "Quit Lanes while Codex and Grok are working?")
        let both = AppDelegate.quitQuestion(sessions: 2, terminals: 0, agents: [.grok])
        #expect(both.message == "Quit Lanes and stop 2 sessions?" && both.information.hasPrefix("Grok is working too") && both.information.contains("Claude Code saves each conversation"))
        #expect(!AppDelegate.quitQuestion(sessions: 2, terminals: 0).information.contains("working"))
    }

    @Test func troubleShowsInTheListAndIsSaid() async throws {
        let home = try TestHome(), (model, pretend) = try await home.openWithMakers()
        pretend.holds = true
        model.worthSaying = 0
        var said: [String] = []
        try await nobodyListens()
        Notifier.shared.instead = { title, body in if body.hasPrefix("Go ") || body.hasPrefix("Hello ") { said.append("\(title): \(body)") } }
        defer { Notifier.shared.instead = nil }
        let id = try #require(model.startMaker(.codex, folder: home.project, message: "Go")?.id)
        try await wait("it works") { model.activity(of: id) == .working && !pretend.last.heard.isEmpty }
        try await Task.sleep(nanoseconds: 100_000_000)
        pretend.last.say(.closed(problem: "Codex stopped (1)."))
        try await wait("it fell over") { model.activity(of: id) == .stopped }
        #expect(model.mark(id) == .failed && said == ["Codex: Go stopped.\nCodex stopped (1)."])
        let other = try #require(model.startMaker(.grok, folder: home.project, message: "Hello")?.id)
        pretend.last.say(.signInNeeded)
        try await wait("it asks") { model.activity(of: other).needsYou }
        #expect(model.waiting.map(\.id) == [other] && said.last == "Grok: Hello needs you to sign in to Grok Build.")
        model.prepareToQuit()
    }

    @Test func afterSigningInYouAreBackWhereYouWere() async throws {
        let home = try TestHome(), (model, _) = try await home.openWithMakers()
        let id = try #require(model.startMaker(.grok, folder: home.project)?.id)
        model.runMaker(.codex, .signIn)
        let terminal = try #require(model.selectedSessions.first.flatMap { model.terminals[$0] })
        #expect(terminal.isSignIn && terminal.name == "Sign in to Codex" && model.selectedSessions != [id])
        try await wait("it's over") { model.selectedSessions == [id] }
        #expect(model.terminals[terminal.id] == nil)
        // From its settings, back to them. An update stays, to be read.
        model.openSettings(maker: .codex)
        model.runMaker(.codex, .signIn)
        try await wait("settings again") { model.settingsPart == .agents }
        model.settingsPart = nil
        model.runMaker(.codex, .update)
        let update = try #require(model.selectedSessions.first)
        try await wait("it's done") { model.terminals[update]?.isRunning == false }
        try await Task.sleep(nanoseconds: 300_000_000)
        #expect(model.selectedSessions == [update] && model.terminals[update]?.isSignIn == false)
        model.prepareToQuit()
    }

    @Test func whatEachStateOfAProgramMeans() {
        let program = MakerProgram(maker: .codex, path: "/x", environment: [:])
        #expect(AgentState(MakerStatus()) == .looking && AgentState(MakerStatus(looked: true)) == .missing)
        #expect(AgentState(MakerStatus(program: program, looked: true, checking: true)) == .looking)
        #expect(AgentState(MakerStatus(program: program, looked: true, check: MakerCheck(signedIn: false))) == .signedOut)
        #expect(AgentState(MakerStatus(program: program, looked: true, check: MakerCheck(problem: "error: unrecognized subcommand 'app-server'"))) == .tooOld)
        #expect(AgentState(MakerStatus(program: program, looked: true, check: MakerCheck(problem: "Nothing came"))) == .silent("Nothing came"))
        #expect(AgentState(MakerStatus(program: program, looked: true, check: MakerCheck(signedIn: true), checkedAt: Date())) == .ready)
    }

    @Test func itsSettingsOpenAtItsOwnPlace() async throws {
        let home = try TestHome(), model = await home.open()
        #expect(model.isNew && !model.hasAnyone)
        model.openSettings(maker: .grok)
        #expect(model.settingsPart == .agents && model.settingsGoTo == .useGrok)
        model.prepareToQuit()
    }
}
