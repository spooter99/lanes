import Foundation
import Testing
@testable import Lanes
@testable import LanesCore

/// Lanes 0.11.3, as far as its files go: it reads the ones it knows, leaves out what it doesn't, and saves them again.
private struct Lanes011 {
    let paths: AppPaths
    static let record = Set("id kind accountId name folder conversationId remoteControl browserControl createdAt lastStartedAt running remoteSessionId customTitle autoTitle asleep keepAwake pinned unread branchOf".split(separator: " ").map(String.init))
    static let schedule = Set("id accountId folder message days hour minute ownCopy isOn lastRun createdAt".split(separator: " ").map(String.init))

    private func rewrite(_ file: URL, _ change: (Any) -> Any) throws {
        guard let data = try? Data(contentsOf: file) else { return }
        try JSONSerialization.data(withJSONObject: change(try JSONSerialization.jsonObject(with: data))).write(to: file)
    }

    /// Opened, used and closed again. Returns the conversations it shows.
    func use() throws -> [String] {
        var ids: [String] = []
        try rewrite(paths.sessionsFile) { list in
            let list = (list as? [[String: Any]] ?? []).map { $0.filter { Self.record.contains($0.key) } }
            ids = list.compactMap { $0["id"] as? String }
            return list
        }
        try rewrite(paths.schedulesFile) { ($0 as? [[String: Any]] ?? []).map { $0.filter { Self.schedule.contains($0.key) } } }
        try rewrite(paths.accountsFile) { state in
            var state = state as? [String: Any] ?? [:], settings = state["preferences"] as? [String: Any] ?? [:]
            settings["makers"] = nil
            state["preferences"] = settings
            return state
        }
        try rewrite(paths.draftsFile) { book in
            var book = book as? [String: Any] ?? [:]
            book["conversations"] = (book["conversations"] as? [String: Any])?.filter { ids.contains($0.key) }
            return book
        }
        return ids
    }
}

@MainActor
@Suite("Beside older and newer files", .serialized) struct OlderLanesTests {
    @Test func goingBackTo011AndForwardAgainLosesNothing() async throws {
        let home = try TestHome(), (model, _) = try await home.openWithMakers(), account = try await home.account(in: model)
        model.updatePreferences { $0[.grok].on = false; $0[.codex].model = "small" }
        let project = LanesProject(name: "Shop", folders: [home.project.path], lead: .init(maker: .claude, account: account), worker: .init(maker: .codex))
        #expect(model.addProject(project, instructions: "Short answers."))
        let lead = try #require(model.startChat(in: project, message: "Make a page", lead: true)), chat = try #require(model.startChat(in: project, message: "Fix the total"))
        try await answered(model, lead, 2, seconds: 15)
        try await wait("Codex answers") { model.isQuiet(chat) && model.crew.sessions[chat]?.chat.items.count == 2 }
        // One that Claude and Codex both had a part in, and one that's only Claude's.
        await model.handOver(lead, to: MakerChoice(maker: .codex), saying: "Go on")
        try await wait("Codex has it", seconds: 15) { model.maker(of: lead) == .codex && model.isQuiet(lead) }
        let plain = try #require(model.startSession(accountId: account, folder: home.project, message: "Another page", project: project.id, beside: chat)?.id)
        try await answered(model, plain, 2, seconds: 15)
        // It was begun so that it can't change anything.
        model.updateRecord(plain) { $0.onlyLooks = true }
        model.setSchedule(Schedule(accountId: Maker.codex.lane!, folder: home.project.path, message: "Every morning", project: project.id))
        model.chat(chat).draft = "Not sent yet"
        model.chat(plain).draft = "Nor this"
        model.chat(project.id).draft = "Nor what's on its first page"
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)
        let before = model.records.sorted { $0.id.uuidString < $1.id.uuidString }, said = await told(model, lead), files = home.contents(home.paths.chatsDirectory)

        // It sees Claude's own, and none of the others as Claude's.
        #expect(try Lanes011(paths: home.paths).use() == [plain.uuidString])

        let (again, _) = try await home.openWithMakers()
        func comparable(_ record: SessionRecord) -> SessionRecord { var record = record; (record.lastStartedAt, record.createdAt, record.heard, record.since) = (.distantPast, .distantPast, nil, nil); return record }
        #expect(again.records.sorted { $0.id.uuidString < $1.id.uuidString }.map(comparable) == before.map(comparable))
        #expect(again.loadError == nil && again.record(plain)?.project == project.id && again.record(plain)?.beside == chat && again.record(plain)?.onlyLooks == true && again.projectLed(by: lead)?.name == "Shop")
        #expect(again.schedules.map(\.project) == [project.id] && again.schedules.map(\.maker) == [.codex])
        #expect(!again.preferences[.grok].on && again.preferences[.codex].model == "small" && again.makersShown == [.codex])
        #expect(again.chat(chat).draft == "Not sent yet" && again.chat(plain).draft == "Nor this" && again.chat(project.id).draft == "Nor what's on its first page")
        #expect(home.contents(home.paths.chatsDirectory) == files && !files.isEmpty)
        #expect(await told(again, lead) == said && said.contains("Codex: Reply 1"))

        // What's changed here afterwards stays changed, also the next time: what was kept apart doesn't bring it back.
        again.updateRecord(plain) { ($0.project, $0.beside) = (nil, nil) }
        again.updatePreferences { $0.makers = [:] }
        again.chat(chat).draft = ""
        again.prepareToQuit()
        await again.finishQuitting(limit: 5)
        let last = AppModel(paths: home.paths)
        #expect(last.record(plain)?.project == nil && last.preferences.makers.isEmpty && last.chat(chat).draft.isEmpty && last.record(lead)?.project == project.id)
    }

    @Test func aListThatCantBeReadCostsNothing() async throws {
        let home = try TestHome(), (model, _) = try await home.openWithMakers(), account = try await home.account(in: model)
        let codex = try #require(model.startMaker(.codex, folder: home.project, message: "Fix it")?.id)
        try await wait("an answer") { model.isQuiet(codex) && model.crew.sessions[codex]?.chat.items.count == 2 }
        model.chat(codex).draft = "Not sent yet"
        model.prepareToQuit()
        await model.finishQuitting(limit: 3)
        // From a Lanes of the future.
        let list = home.paths.sharedSessionsFile, newer = Data(#"{"version":9,"sessions":[{"what":"ever"}]}"#.utf8), mine = try Data(contentsOf: list)
        try newer.write(to: list)
        let (again, _) = try await home.openWithMakers()
        #expect(again.records.isEmpty && again.loadError?.contains("other agents") == true)
        // What's done meanwhile is kept in the other list rather than nowhere: a new one, and one of Claude's that Codex takes over.
        let new = try #require(again.startMaker(.codex, folder: home.project, message: "Hello")?.id)
        let claude = try #require(again.startSession(accountId: account, folder: home.project, message: "Make a page")?.id)
        try await answered(again, claude, 2, seconds: 15)
        await again.handOver(claude, to: MakerChoice(maker: .codex), saying: "Go on")
        try await wait("Codex has it", seconds: 15) { again.maker(of: claude) == .codex && again.isQuiet(claude) }
        again.prepareToQuit()
        await again.finishQuitting(limit: 5)
        #expect(try Data(contentsOf: list) == newer)
        // It can be read again: everything is there.
        try mine.write(to: list)
        let last = AppModel(paths: home.paths)
        #expect(Set(last.records.map(\.id)) == [codex, new, claude] && last.records.allSatisfy { $0.maker == .codex } && last.chat(codex).draft == "Not sent yet" && last.loadError == nil)

        // The projects' list, too.
        let place = home.paths.projectsDirectory.appendingPathComponent("projects.json")
        try FileManager.default.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"version":2,"projects":[]}"#.utf8).write(to: place)
        #expect(AppModel(paths: home.paths).projects == nil)
        try Data(#"{"version":1,"projects":[]}"#.utf8).write(to: place)
        #expect(AppModel(paths: home.paths).projects?.isEmpty == true)
    }

    /// `sessions.json` as Lanes 0.10 and 0.11.3 leave it: a list, without anything about other makers.
    @Test func filesFromBeforeOtherMakersOpenAsTheyWere() async throws {
        let home = try TestHome(), id = UUID(), terminal = UUID(), account = UUID()
        try FileManager.default.createDirectory(at: home.paths.appSupport, withIntermediateDirectories: true)
        func record(_ id: UUID, _ kind: String, _ more: String = "") -> String {
            #"{"id":"\#(id)","kind":"\#(kind)","accountId":"\#(account)","name":"app","folder":"\#(home.project.path)","conversationId":"\#(kind == "claude" ? UUID().uuidString.lowercased() : "")","remoteControl":true,"browserControl":false,"createdAt":"2026-12-01T09:00:00Z","lastStartedAt":"2026-12-02T09:00:00Z","running":true\#(more)}"#
        }
        try Data("[\(record(id, "claude", #","autoTitle":"The cart","pinned":true,"keepAwake":true"#)),\(record(terminal, "terminal"))]".utf8).write(to: home.paths.sessionsFile)
        try Data(#"{"version":1,"accounts":[{"id":"\#(account)","name":"Work","color":"teal","folder":{"custom":{"path":"\#(home.url.path)/.claude-accounts/work"}}}],"preferences":{}}"#.utf8).write(to: home.paths.accountsFile)
        let model = AppModel(paths: home.paths)
        #expect(model.loadError == nil && model.records.map(\.id) == [id, terminal] && model.accounts.map(\.id) == [account])
        #expect(model.records.allSatisfy { $0.maker == .claude && !$0.isShared && $0.hasClaude && $0.running } && model.record(id)?.pinned == true && model.title(of: id) == "The cart")
        // Saved again, there's still only the file it had.
        model.updateRecord(id) { $0.unread = true }
        #expect(!FileManager.default.fileExists(atPath: home.paths.sharedSessionsFile.path))
        #expect(try JSONSerialization.jsonObject(with: Data(contentsOf: home.paths.sessionsFile)) is [[String: Any]])
    }
}
