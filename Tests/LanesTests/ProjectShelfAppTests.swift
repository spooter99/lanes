import AppKit
import Foundation
import Testing
@testable import Lanes
@testable import LanesCore

@MainActor
@Suite("A project's Overview", .serialized) struct ProjectShelfAppTests {
    private func step(_ path: String, _ date: Date) -> ChatItem {
        var call = ToolCall(kind: .write, title: "Wrote it", detail: path)
        (call.path, call.state) = (path, .done)
        return ChatItem(id: UUID().uuidString, date: date, body: .tool(call), maker: .codex)
    }

    /// A project with chats of Codex's that said and made these things.
    private func open(_ home: TestHome, _ chats: [[ChatItem]]) async throws -> (AppModel, LanesProject, [UUID]) {
        let (model, _) = try await home.openWithMakers()
        let project = LanesProject(name: "Shop", folders: [home.project.path], worker: .init(maker: .codex))
        #expect(model.addProject(project))
        var ids: [UUID] = []
        for items in chats {
            let id = try #require(model.startChat(in: project))
            let chat = model.sharedChat(id)
            await chat.load()
            for item in items { chat.put(item) }
            ids.append(id)
        }
        return (model, project, ids)
    }

    private func close(_ model: AppModel) async {
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)
    }

    @Test func whatChatsMadeIsOnTheShelfUntilItsGoneAndNewUntilItsOpened() async throws {
        let home = try TestHome(), plan = home.project.appendingPathComponent("plan.md"), page = home.project.appendingPathComponent("page.html"), gone = home.project.appendingPathComponent("gone.md")
        for file in [plan, page] { try Data("# A plan".utf8).write(to: file) }
        let now = Date()
        let (model, project, ids) = try await open(home, [[step(plan.path, now.addingTimeInterval(-60)), step(gone.path, now)], [step(page.path, now), step(plan.path, now.addingTimeInterval(-30))]])
        // Older files than now, so the chats say which is the newest.
        for file in [plan, page] { try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-600)], ofItemAtPath: file.path) }
        let desk = ShelfDesk()
        await desk.look(project.id, model)
        let shelf = try #require(desk.things[project.id])
        #expect(shelf.map(\.name) == ["page", "plan"] && shelf.map(\.chat) == [ids[1], ids[1]] && shelf.allSatisfy(\.isNew))
        // Each chat has its own last one, also when another made it again since.
        #expect(desk.latest[ids[0]]?.name == "plan" && desk.latest[ids[1]]?.name == "page")

        desk.open(shelf[0].link, in: project.id, model)
        #expect(desk.things[project.id]?.map(\.isNew) == [false, true])
        let file = model.place(of: project.id).opened
        try await wait("it's saved") { FileManager.default.fileExists(atPath: file.path) }
        // Another start knows it too; made again, it's new again; taken away, it's off the shelf.
        let next = ShelfDesk()
        await next.look(project.id, model)
        #expect(next.things[project.id]?.map(\.isNew) == [false, true])
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: page.path)
        try FileManager.default.removeItem(at: plan)
        await next.look(project.id, model)
        #expect(next.things[project.id]?.map(\.name) == ["page"] && next.things[project.id]?.first?.isNew == true && next.latest[ids[0]] == nil)
        await close(model)
    }

    @Test func aChatThatAsksWaitsUntilItsAnsweredOrDone() async throws {
        let home = try TestHome(), says = { (text: String) in ChatItem(id: UUID().uuidString, date: Date(), body: .text(text), maker: .codex) }
        let (model, project, ids) = try await open(home, [[says("It's ready.\n\nShould it go in tonight?")], [says("It's in.")]])
        await ProjectDesk.shared.glances.look(model.chats(in: project), model)
        for id in ids { model.setUnread(id, false) }
        func stands(_ id: UUID) -> ChatStanding { model.stands(model.record(id)!) }
        #expect(stands(ids[0]) == .waiting && stands(ids[1]) == .idle && model.calls(in: project) == 1)
        let words = ChatWords.line(try #require(model.record(ids[0])), .waiting, ProjectDesk.shared.glances[ids[0]], model)
        #expect(words.text == "Should it go in tonight?")
        // Found by what it says, whoever it is.
        #expect(model.matches(model.record(ids[0])!, "tonight codex") && !model.matches(model.record(ids[1])!, "tonight"))
        // The search says where the word was, when neither the name nor the line under it has it.
        #expect(model.reason(model.record(ids[0])!, "ready", shown: words.text) == "It's ready." && model.reason(model.record(ids[0])!, "tonight codex", shown: words.text) == nil)
        model.setResolved(ids[0], true)
        #expect(stands(ids[0]) == .done && model.calls(in: project) == 0)
        await close(model)
    }

    @Test func pinnedProjectsComeFirst() async throws {
        let home = try TestHome(), (model, _) = try await home.openWithMakers(), old = Date().addingTimeInterval(-9_000)
        let first = LanesProject(name: "Old", createdAt: old), second = LanesProject(name: "New")
        #expect(model.addProject(first) && model.addProject(second) && model.projectsInSidebar.map(\.name) == ["New", "Old"])
        model.updateProject(first.id) { $0.pinned = true }
        #expect(model.projectsInSidebar.map(\.name) == ["Old", "New"] && model.projectStore.load()?.first { $0.id == first.id }?.pinned == true)
        await close(model)
    }

    @Test func aLimitSaysWhatAndWhenAndNothingElse() throws {
        let near = try #require(LimitNotice([MakerLimit(id: "w", name: "This week", usedPercent: 88.4, resetsAt: Date().addingTimeInterval(86_400 * 3))]))
        #expect(LimitNote.title(near, .codex) == "Codex is close to its limit" && LimitNote.detail(near, .codex).hasPrefix("This week · 12% left · Starts again "))
        let full = try #require(LimitNotice(UsageReport(sevenDay: .init(usedPercent: 100, resetsAt: nil), updatedAt: Date())))
        #expect(LimitNote.title(full, .claude) == "The weekly limit is used up" && LimitNote.detail(full, .claude) == "")
    }
}
