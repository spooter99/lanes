import Foundation
import Testing
@testable import Lanes
@testable import LanesCore

@MainActor
@Suite("Projects", .serialized) struct ProjectsTests {
    @Test func everyConversationInAProjectStartsFromWhatItShares() async throws {
        let home = try TestHome(), (model, pretend) = try await home.openWithMakers()
        let account = try await home.account(in: model)
        let project = LanesProject(name: "Shop", goal: "A faster checkout", folders: [home.project.path], lead: .init(account: account), worker: .init(maker: .codex))
        #expect(model.addProject(project, instructions: "Always target the develop branch."))
        let place = model.place(of: project.id)
        try Data("price,total\n".utf8).write(to: place.files.appendingPathComponent("prices.csv"))
        try Data("- [Rounding](rounding.md): half up\n".utf8).write(to: place.index)

        // A chat, with its usual agent.
        let chat = try #require(model.startChat(in: project, title: "Rounding", message: "Fix it"))
        try await wait("an answer") { model.crew.sessions[chat]?.chat.items.count == 2 }
        let told = try #require(pretend.last.start.instructions)
        for words in ["Shop", "A faster checkout", "Always target the develop branch.", "prices.csv", "half up"] { #expect(told.contains(words)) }
        #expect(!told.contains("you lead this project") && pretend.last.start.folders == [place.files.path, place.memory.path])

        // Its own conversation, with Claude Code: the same, and that it leads.
        let lead = try #require(model.startChat(in: project, message: "Make a page", lead: true))
        try await answered(model, lead, 2)
        let brief = try String(contentsOf: place.brief(lead), encoding: .utf8)
        #expect(brief.contains("you lead this project") && brief.contains("Always target the develop branch."))
        #expect(model.project(project.id)?.conversation == lead && model.chats(in: model.project(project.id)!).map(\.id) == [chat])
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)

        let again = await home.open()
        #expect(again.projects?.count == 1 && again.projects?.first?.conversation == lead && again.record(chat)?.project == project.id)
        again.prepareToQuit()
    }

    @Test func aProjectsFileLanesCantReadIsLeftAlone() async throws {
        let home = try TestHome()
        try AppPaths.ensurePrivateDirectory(home.paths.projectsDirectory)
        let file = home.paths.projectsDirectory.appendingPathComponent("projects.json")
        try Data("{ not json".utf8).write(to: file)
        let model = await home.open()
        #expect(model.projects == nil && !model.addProject(LanesProject(name: "New")) && model.loadError != nil)
        #expect(try String(contentsOf: file, encoding: .utf8) == "{ not json")
        model.prepareToQuit()
    }
}
