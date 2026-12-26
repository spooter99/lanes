import AppKit
import Foundation
import Testing
@testable import Lanes
@testable import LanesCore

@MainActor
@Suite("A project in the window", .serialized) struct ProjectPagesTests {
    /// Lanes with a pretend Codex, an account, and a project whose chats are Codex's.
    private func open(_ home: TestHome, _ change: (inout LanesProject) -> Void = { _ in }) async throws -> (AppModel, UUID, UUID) {
        let (model, _) = try await home.openWithMakers(), account = try await home.account(in: model)
        var project = LanesProject(name: "Shop", goal: "A faster checkout", folders: [home.project.path], lead: .init(account: account), worker: .init(maker: .codex))
        change(&project)
        #expect(model.addProject(project))
        return (model, account, project.id)
    }

    private func close(_ model: AppModel) async {
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)
    }

    private func listed(_ model: AppModel) -> [UUID] { model.sidebarGroups.flatMap(\.ids) }

    @Test func withoutAClaudeAccountAnAgentThatsReadyLeads() async throws {
        let home = try TestHome(), (model, _) = try await home.openWithMakers()
        #expect(model.usualAgent.maker == .codex)
        model.makeProject()
        var draft = try #require(ProjectDesk.shared.making)
        ProjectDesk.shared.making = nil
        draft.name = "Garden"
        let id = try #require(model.make(draft)), project = try #require(model.project(id))
        #expect(project.lead.maker == .codex && project.worker.maker == .codex && project.symbol == "folder" && model.isReady(project.lead, in: project))
        // Its chats work in a folder Lanes keeps, which isn't one to start other sessions in.
        let chat = try #require(model.newChat(in: id, message: "Plan the beds"))
        #expect(model.isProjectsOwn(model.record(chat)!.folder) && model.startFolders(limit: 6).isEmpty)
        _ = try await home.account(in: model)
        #expect(model.usualAgent.maker == .claude)
        await close(model)
    }

    @Test func aProjectIsMadeTalkedToAndItsChatsStandBesideIt() async throws {
        let home = try TestHome(), (model, _) = try await home.openWithMakers(), account = try await home.account(in: model)
        let notes = home.url.appendingPathComponent("notes.md")
        try Data("# Notes".utf8).write(to: notes)
        var draft = ProjectDraft(folder: home.project)
        #expect(draft.name == "App" && draft.symbol == "iphone")
        draft.take([notes, home.project])
        #expect(draft.folders == [home.project] && draft.files == [notes])
        (draft.name, draft.lead) = ("Faster checkout", .init(account: account))
        draft.follow()
        let id = try #require(model.make(draft)), place = model.place(of: id)
        #expect(model.project(id)?.symbol == "cart" && place.listFiles().map(\.name) == ["notes.md"] && FileManager.default.fileExists(atPath: notes.path))
        // Before the first message it's a page, and starts nothing.
        #expect(model.page == .project(id) && model.selectedSessions.isEmpty && model.records.isEmpty && model.shownProject?.id == id)

        let lead = try #require(model.beginProject(id, saying: "Make a page"))
        try await answered(model, lead, 2)
        #expect(model.selectedSessions == [lead] && model.shownProject?.id == id && model.title(of: lead) == "Faster checkout" && !listed(model).contains(lead))
        #expect(model.sidebarOrder.first == lead && model.chat(lead).hasOverview)

        // A chat of another agent opens beside the conversation, which stays.
        let chat = try #require(model.newChat(in: id, agent: .init(maker: .codex), message: "Fix the total"))
        // Nobody is at the Mac while tests run, so it counts as finished unseen.
        try await wait("an answer") { model.activity(of: chat) == .unseen && model.crew.sessions[chat]?.chat.items.count == 2 }
        #expect(model.standing(model.record(chat)!) == .ready)
        model.setUnread(chat, false)
        #expect(model.selectedSessions == [lead] && model.chat(lead).panel == .chat(chat) && model.chatsInPanes == [chat] && model.chat(lead).opened.first == .overview)
        let project = try #require(model.project(id)), record = try #require(model.record(chat))
        #expect(model.chats(in: project).map(\.id) == [chat] && !listed(model).contains(chat) && model.standing(record) == .idle)
        #expect(model.title(of: try #require(model.newChat(in: id, agent: .init(maker: .grok)))) == "New chat")
        // What it last said, from where it's kept.
        await ProjectDesk.shared.glances.look([record], model)
        #expect(ProjectDesk.shared.glances[chat]?.said == "Reply 1" && ProjectDesk.shared.glances[chat]?.asked == "Fix the total")

        // Stopped, writing to it there starts it again there: it doesn't take the window.
        model.openChat(chat, in: project)
        model.stop(chat)
        try await wait("it stopped") { !model.isRunning(chat) }
        model.sendMessage("Go on", to: chat)
        try await wait("it goes on") { model.crew.sessions[chat]?.chat.items.count == 4 && model.activity(of: chat) == .unseen }
        #expect(model.selectedSessions == [lead] && model.chat(lead).panel == .chat(chat))

        // Done, until there's more to do in it.
        model.setResolved(chat, true)
        #expect(model.standing(model.record(chat)!) == .done && !model.listedChats(in: project).contains { $0.id == chat })
        model.sendMessage("One more thing", to: chat)
        #expect(model.record(chat)?.resolved == false)
        try await wait("answered again") { model.crew.sessions[chat]?.chat.items.count == 6 && model.activity(of: chat) == .unseen }
        #expect(model.standings(in: project)[.ready] == 1)
        // The conversation's name is the project's.
        model.rename(lead, to: "Quick checkout")
        #expect(model.project(id)?.name == "Quick checkout")
        // A fresh start keeps the old conversation, as one of its chats.
        model.startOver(id)
        #expect(model.project(id)?.conversation == nil && model.page == .project(id) && model.selectedSessions.isEmpty && model.chats(in: model.project(id)!).contains { $0.id == lead })
        await close(model)
    }

    @Test func aConversationMovesIntoAProjectAndHearsAboutItWhenItStarts() async throws {
        let home = try TestHome(), (model, account, id) = try await open(home), desk = ProjectDesk.shared
        let talk = try #require(model.startSession(accountId: account, folder: home.project, message: "Make a page")?.id)
        try await answered(model, talk, 2)
        #expect(listed(model).contains(talk))
        // It runs: that's asked about first.
        model.askToMove(talk, to: id)
        #expect(desk.moving == .init(chat: talk, project: id) && model.record(talk)?.project == nil)
        #expect(model.whenItHears(model.record(talk)!).contains("goes on as it is"))
        desk.moving = nil
        model.move(talk, to: id, restarting: true)
        #expect(model.record(talk)?.project == id && !listed(model).contains(talk) && model.banner?.contains("starts again") == true)
        let started = home.url.appendingPathComponent(".claude-accounts/work/started-with.json")
        try await wait("it starts again with the brief", seconds: 15) {
            (try? JSONDecoder().decode([String].self, from: Data(contentsOf: started))).map { $0.contains("--resume") && $0.contains(model.place(of: id).brief(talk).path) } == true && model.terminals[talk]?.wasReady == true
        }
        #expect(try String(contentsOf: model.place(of: id).brief(talk), encoding: .utf8).contains("A faster checkout"))

        // Stopped, it moves at once, and out again.
        model.stop(talk)
        try await wait("stopped") { !model.isRunning(talk) }
        model.move(talk, to: nil)
        #expect(listed(model).contains(talk))
        model.askToMove(talk, to: id)
        #expect(desk.moving == nil && model.record(talk)?.project == id && model.banner?.contains("when you next write to it") == true)
        // The project's own conversation stays where it is.
        let lead = try #require(model.beginProject(id, saying: "Make a page"))
        #expect(!model.canMove(model.record(lead)!))
        model.move(lead, to: nil)
        #expect(model.project(id)?.conversation == lead && model.record(lead)?.project == id)
        await close(model)
    }

    @Test func pausedOrPutAwayNothingStarts() async throws {
        let home = try TestHome(), (model, _, id) = try await open(home)
        var schedule = model.blankSchedule(in: model.project(id)!)
        schedule.message = "Measure it"
        model.setSchedule(schedule)
        #expect(model.schedules(in: id).count == 1 && schedule.accountId == Maker.codex.lane)
        model.setPaused(id, true)
        #expect(model.newChat(in: id) == nil && model.beginProject(id, saying: "Hello") == nil && model.banner?.contains("is paused") == true)
        model.runSchedule(schedule)
        #expect(model.records.isEmpty)
        model.setPaused(id, false)
        model.openPage(.home)
        model.runSchedule(schedule)
        #expect(model.records.count == 1 && model.records.first?.project == id && model.records.first?.maker == .codex && model.selectedSessions.isEmpty)
        model.openProject(id)
        model.setArchived(id, true)
        #expect(model.page == .projects && model.projectsInSidebar.isEmpty && listed(model).isEmpty && model.openProjects.isEmpty)
        model.runSchedule(schedule)
        #expect(model.records.count == 1)
        model.setArchived(id, false)
        #expect(model.projectsInSidebar.map(\.id) == [id])
        await close(model)
    }

    @Test func deletingSaysWhatGoesAndLeavesTheRest() async throws {
        let home = try TestHome(), (model, _, id) = try await open(home) { $0.folders = [] }, desk = ProjectDesk.shared, usual = desk.trash
        var trashed: [URL] = []
        desk.trash = { trashed.append($0); try FileManager.default.removeItem(at: $0) }
        defer { desk.trash = usual }
        let place = model.place(of: id), chat = try #require(model.newChat(in: id, message: "Write it"))
        try await wait("an answer") { model.crew.sessions[chat]?.chat.items.count == 2 }
        try Data("Be short".utf8).write(to: place.instructions)
        _ = try place.addNote("Dates")
        try Data("x".utf8).write(to: place.files.appendingPathComponent("a.csv"))
        model.setSchedule(model.blankSchedule(in: model.project(id)!))
        // One of its chats is open in the folder that would go.
        #expect(model.record(chat)?.folder == place.work.path && model.deleteBlocker(model.project(id)!)?.contains("Stop it first") == true)
        model.deleteProject(id)
        #expect(trashed.isEmpty && model.project(id) != nil)
        model.stop(chat)
        try await wait("stopped") { !model.isRunning(chat) }
        let says = model.whatGoes(model.project(id)!)
        for words in ["its instructions", "1 note", "1 file", "scheduled session is removed", "conversation stays"] { #expect(says.contains(words), "\(says)") }
        model.deleteProject(id)
        #expect(trashed == [place.folder] && model.project(id) == nil && model.schedules.isEmpty && model.record(chat)?.project == nil && listed(model).contains(chat))
        #expect(model.projectStore.load()?.isEmpty == true)
        await close(model)
    }

    @Test func aFolderOfThePersonsIsOnlyNamedNeverTouched() async throws {
        let home = try TestHome(), (model, _, id) = try await open(home), before = home.contents(home.project)
        let more = home.url.appendingPathComponent("projects/api", isDirectory: true), file = home.url.appendingPathComponent("prices.csv")
        try FileManager.default.createDirectory(at: more, withIntermediateDirectories: true)
        try Data("1".utf8).write(to: file)
        ProjectIntake.add([more, file], to: id, model) { _ in .skip }
        #expect(model.project(id)?.folders == [home.project.path, more.path] && model.place(of: id).listFiles().count == 1)
        try Data("2".utf8).write(to: file)
        var asked: [String] = []
        ProjectIntake.add([file], to: id, model) { asked.append($0); return .skip }
        #expect(asked == ["prices.csv"] && SharedText.read(model.place(of: id).files.appendingPathComponent("prices.csv")) == "1")
        ProjectIntake.add([file], to: id, model) { _ in .replace }
        #expect(SharedText.read(model.place(of: id).files.appendingPathComponent("prices.csv")) == "2" && model.whatGoes(model.project(id)!).contains("app and api on this Mac aren't touched"))
        #expect(home.contents(home.project) == before)
        await close(model)
    }

    @Test func textBeingWrittenKeepsWhatAnAgentAdds() async throws {
        let home = try TestHome(), place = ProjectPlace(folder: home.url.appendingPathComponent("place"))
        try place.make()
        try Data("- One\n- Two\n".utf8).write(to: place.instructions)
        let live = LiveFile(place.instructions, keep: place.others)
        live.look()
        #expect(live.text == "- One\n- Two\n" && !live.unsaved)
        // The person writes; before it's saved, an agent adds a line.
        live.text = "- One, first\n- Two\n"
        try Data("- One\n- Two\n- Three\n".utf8).write(to: place.instructions)
        live.look()
        #expect(live.text == "- One, first\n- Two\n")
        try await wait("saved") { !live.unsaved }
        #expect(live.text == "- One, first\n- Two\n- Three\n" && SharedText.read(place.instructions) == live.text && live.note == .joined)
        // Nothing of the person's waits: the agent's version just shows.
        try await Task.sleep(nanoseconds: 20_000_000)
        try Data("- All new\n".utf8).write(to: place.instructions)
        live.look()
        #expect(live.text == "- All new\n")
        live.text = "- Mine\n"
        try Data("- Theirs\n".utf8).write(to: place.instructions)
        live.save()
        guard case .both(let other)? = live.note else { Issue.record("nothing was kept"); return }
        #expect(SharedText.read(place.instructions) == "- Mine\n" && SharedText.read(other) == "- Theirs\n")
    }

    @Test func theOverviewIsAlwaysThereToGoBackTo() {
        let chat = ChatStore(id: UUID()), file = PanelContent.file(ArtifactLink(title: "a.md", path: "/a.md")), other = PanelContent.chat(UUID()), closed = UserDefaults.standard.object(forKey: "overviewClosed")
        defer { UserDefaults.standard.set(closed, forKey: "overviewClosed") }
        UserDefaults.standard.removeObject(forKey: "overviewClosed")
        chat.becomeProjects()
        #expect(chat.panel == .overview && chat.showsOverview)
        chat.panel = file
        chat.panel = other
        #expect(chat.opened == [.overview, file, other])
        chat.closeTab(other)
        chat.closeTab(file)
        #expect(chat.panel == .overview)
        // Closed, the next project's stays closed too; a file opened then still has the way back.
        chat.toggleOverview()
        #expect(chat.panel == nil && UserDefaults.standard.bool(forKey: "overviewClosed"))
        let second = ChatStore(id: UUID())
        second.becomeProjects()
        second.panel = file
        #expect(second.opened == [.overview, file])
        // Too narrow for both: the conversation shows until the Overview is asked for.
        second.panel = .overview
        second.roomBeside = false
        #expect(second.shownPanel == nil)
        second.toggleOverview()
        #expect(second.shownPanel == .overview)
        second.closePanel()
        #expect(second.shownPanel == nil && second.panel == .overview)
    }

    @Test func sendingToAClaudeProjectIsClaudeCodesOwnCommand() async throws {
        let home = try TestHome(), model = await home.open(), account = try await home.account(in: model)
        let talk = try #require(model.startSession(accountId: account, folder: home.project, message: "Make a page")?.id)
        try await answered(model, talk, 2)
        model.sendToClaudeProject(talk)
        #expect(model.chat(talk).terminalShown && model.chat(talk).screen?.command == "/send-to-project" && model.chat(talk).screen?.about?.contains("Anthropic's cloud") == true)
        try await wait("Claude Code has it") { model.screen(talk).contains { $0.text.contains("/send-to-project") } }
        #expect(model.record(talk)?.project == nil)
        await close(model)
    }
}
