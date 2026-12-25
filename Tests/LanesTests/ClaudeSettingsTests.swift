import Foundation
import Testing
@testable import Lanes
@testable import LanesCore

@Suite("Claude Code's settings, from Lanes to a session")
@MainActor
struct ClaudeSettingsTests {
    /// What the stand-in for Claude Code was last started with.
    private func given(_ home: TestHome) -> [String: Any] {
        let file = home.url.appendingPathComponent(".claude-accounts/work/last-settings.json")
        return (try? Data(contentsOf: file)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
    }

    @Test func choicesReachSessionsAndNobodysFiles() async throws {
        let home = try TestHome()
        let folder = home.url.appendingPathComponent(".claude-accounts/work")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let own = Data(#"{"model":"haiku","permissions":{"deny":["Read(.env)"]}}"#.utf8)
        try own.write(to: folder.appendingPathComponent("settings.json"))
        let model = await home.open()
        let account = try await home.account(in: model)
        model.changeClaude(for: nil) { ($0.model, $0.effort, $0.remoteControl) = ("opus", .high, false) }
        model.changeClaude(for: account) { $0.model = "sonnet"; $0.rules.allow = ["Bash(npm test *)"] }

        let session = try #require(model.startSession(accountId: account, folder: home.project))
        try await wait("ready") { session.wasReady && !given(home).isEmpty }
        var settings = given(home)
        #expect(settings["model"] as? String == "sonnet")
        #expect(settings["effortLevel"] as? String == "high")
        #expect((settings["permissions"] as? [String: Any])?["allow"] as? [String] == ["Bash(npm test *)"])
        // No Remote Control, by the flag or by Claude Code itself.
        #expect(session.record?.remoteControl == false)
        #expect(settings["remoteControlAtStartup"] as? Bool == false)
        // The account's own file is as it was.
        #expect(try Data(contentsOf: folder.appendingPathComponent("settings.json")) == own)
        let setup = await model.readClaudeSetup(try #require(model.account(account)))
        #expect(setup.says.model == "haiku")

        // Asked for by hand, a session is connected whatever the settings say.
        model.stop(session.id)
        let connected = try #require(model.startSession(accountId: account, folder: home.project, remoteControl: true))
        try await wait("connected") { connected.wasReady && given(home)["remoteControlAtStartup"] == nil }
        settings = given(home)
        #expect(connected.record?.remoteControl == true)
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)
    }

    @Test func quietConversationsCanComeAlong() async throws {
        let home = try TestHome()
        let model = await home.open()
        let account = try await home.account(in: model)
        let session = try #require(model.startSession(accountId: account, folder: home.project, message: "Make a page"))
        let id = session.id
        try await answered(model, id, 2, seconds: 15)
        #expect(model.behindOnChoices(nil).isEmpty)

        // One keeps its own model when it's picked up again, so there's nothing to restart it for.
        model.changeClaude(for: nil) { $0.model = "opus" }
        #expect(model.behindOnChoices(nil).isEmpty)
        model.changeClaude(for: nil) { $0.language = "french" }
        #expect(model.behindOnChoices(nil) == [id])
        #expect(model.behindOnChoices(account) == [id])
        model.becameActive()
        try await wait("its file to be seen", seconds: 20) { model.transcriptSaved[model.records[0].conversationId] != nil }
        // Something is being written to it: not now.
        model.chat(id).draft = "And then"
        #expect(model.restartBehind(nil) == (0, 1))
        model.chat(id).draft = ""
        #expect(model.restartBehind(nil) == (1, 0))
        try await wait("back with it", seconds: 15) { given(home)["language"] as? String == "french" && model.terminals[id]?.wasReady == true }
        #expect(model.behindOnChoices(nil).isEmpty)
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)
    }

    @Test func aConnectionAddedCheckedAndRemoved() async throws {
        let home = try TestHome()
        let model = await home.open()
        let id = try await home.account(in: model)
        let account = try #require(model.account(id))
        var new = ClaudeConnection.New()
        new.name = "tracker"
        new.target = "https://mcp.example.com/mcp"
        new.secrets = [("Authorization", "Bearer sk-secret-1")]
        #expect(await model.addConnection(new, to: id) == nil)
        let found = await model.readConnections(account)
        let tracker = try #require(found.first)
        #expect(found.map(\.name) == ["tracker"])
        #expect(found.map(\.reaches) == ["mcp.example.com"])
        // In Claude Code's file, where it belongs, and in none of Lanes'.
        #expect(home.contents(home.url.appendingPathComponent(".claude-accounts/work"))[".claude.json"].map { String(decoding: $0, as: UTF8.self) }?.contains("sk-secret-1") == true)
        for (file, data) in home.contents(home.url.appendingPathComponent("Library")) { #expect(!String(decoding: data, as: UTF8.self).contains("sk-secret-1"), "\(file)") }

        await model.checkConnections(id, found)
        #expect(model.connectionChecks[id]?.running == false)
        #expect(model.connectionChecks[id]?.state(of: tracker) == .connected)
        #expect(model.connectionChecks[id]?.onClaudeAi.map(\.name) == ["claude.ai Google Drive", "claude.ai Slack"])

        #expect(await model.removeConnection(tracker, from: id) == nil)
        #expect(await model.readConnections(account).isEmpty)

        // A session of someone else's may be using it.
        #expect(await model.addConnection(new, to: id) == nil)
        try Data(#"[{"pid":1,"cwd":"/","kind":"interactive","status":"idle","sessionId":"x"}]"#.utf8).write(to: home.url.appendingPathComponent(".claude-accounts/work/agents.json"))
        #expect(await model.removeConnection(tracker, from: id)?.contains("didn't start") == true)
        #expect(await model.readConnections(account).count == 1)
    }

    @Test func aPreviewChangesNoConnections() async throws {
        let home = try TestHome()
        let model = AppModel(paths: home.previewPaths)
        await model.bootstrap()
        let id = try await home.account(in: model)
        let before = home.contents(home.url.appendingPathComponent(".claude-accounts"))
        var new = ClaudeConnection.New()
        new.name = "tracker"
        new.target = "https://mcp.example.com/mcp"
        #expect(await model.addConnection(new, to: id) == AppModel.previewLeavesAlone)
        #expect(home.contents(home.url.appendingPathComponent(".claude-accounts")) == before)
    }
}
