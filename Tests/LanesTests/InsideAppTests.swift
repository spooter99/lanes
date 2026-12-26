import Foundation
import Testing
@testable import Lanes
@testable import LanesCore

/// What belongs to a chat, beside it: Remote Control switched in the running session.
@MainActor
@Suite("In this chat", .serialized) struct InsideAppTests {
    private func file(_ home: TestHome, _ session: TerminalSession) -> String? {
        ClaudeSessionFiles.remoteSessionId(configFolder: home.url.appendingPathComponent(".claude-accounts/work"), pid: session.pid ?? 0)
    }

    @Test func remoteControlIsSwitchedWhileTheSessionRuns() async throws {
        let home = try TestHome(), model = await home.open(), account = try await home.account(in: model)
        let session = try #require(model.startSession(accountId: account, folder: home.project, remoteControl: true, message: "Make a page")), id = session.id
        try await answered(model, id, 2)
        try await wait("connected") { file(home, session) != nil }
        // Words half-written in Claude Code's own prompt don't go with the command.
        let program = session.pid
        model.switchRemote(id, on: false)
        #expect(RemoteDesk.shared.switching[id] == false)
        try await wait("off") { RemoteDesk.shared.switching[id] == nil }
        #expect(model.record(id)?.remoteControl == false && file(home, session) == nil && model.remotePage(id) == nil && model.banner == nil, "\(model.banner ?? "") \(model.screen(id).map(\.text))")
        // The same program, and the chat goes on.
        #expect(session.pid == program && session.isRunning && model.activity(of: id) != .working)
        model.switchRemote(id, on: true)
        try await wait("on again") { RemoteDesk.shared.switching[id] == nil }
        #expect(model.record(id)?.remoteControl == true && file(home, session) != nil && model.remotePage(id)?.absoluteString.hasPrefix("https://claude.ai/code/session_") == true && session.pid == program)
        model.sendMessage("Make a page again", to: id)
        try await answered(model, id, 4)
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)
    }

    @Test func oneThatIsntRunningHasItNextTime() async throws {
        let home = try TestHome(), model = await home.open(), account = try await home.account(in: model)
        let id = try #require(model.startSession(accountId: account, folder: home.project, remoteControl: false, message: "Make a page")).id
        try await answered(model, id, 2)
        model.stop(id)
        try await wait("stopped") { !model.isRunning(id) }
        model.switchRemote(id, on: true)
        #expect(model.record(id)?.remoteControl == true && RemoteDesk.shared.switching[id] == nil && model.remotePage(id) == nil)
        model.prepareToQuit()
    }
}
