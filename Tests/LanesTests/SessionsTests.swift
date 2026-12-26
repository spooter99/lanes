import AppKit
import Foundation
import Testing
@testable import Lanes
@testable import LanesCore

/// A home folder with two accounts and a few saved conversations, none of them running, and the
/// demo's stand-ins for Claude Code and GitHub's `gh`.
@MainActor
private final class SavedHome {
    let url: URL
    let work = Account(name: "Work", color: .teal, folder: .custom(path: "")), home = Account(name: "Home", color: .orange, folder: .custom(path: ""))

    init() throws {
        _ = NSApplication.shared
        let fm = FileManager.default
        url = ProjectKey.realPath(fm.temporaryDirectory).appendingPathComponent("lanes-list-\(UUID().uuidString)", isDirectory: true)
        let bin = url.appendingPathComponent(".local/bin", isDirectory: true)
        for folder in [bin, url.appendingPathComponent("projects/shop/.git")] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for program in ["claude", "gh"] { try fm.copyItem(at: root.appendingPathComponent("scripts/demo/\(program)"), to: bin.appendingPathComponent(program)) }
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    var paths: AppPaths { AppPaths.standard(environment: ["LANES_TEST_HOME": url.path]) }
    var shop: URL { url.appendingPathComponent("projects/shop", isDirectory: true) }

    func model(_ titles: [(String, Account)]) throws -> AppModel {
        try SessionRegistry(file: paths.sessionsFile).save(titles.enumerated().map { n, one in
            var record = SessionRecord(accountId: one.1.id, name: "x", folder: shop.path, conversationId: UUID().uuidString.lowercased(), remoteControl: false, browserControl: false,
                                       createdAt: Date(timeIntervalSinceNow: -Double(n) * 3600), lastStartedAt: Date(timeIntervalSinceNow: -Double(n) * 3600), running: false)
            record.autoTitle = one.0
            return record
        })
        let model = AppModel(paths: paths)
        for var account in [work, home] {
            account.folder = .custom(path: url.appendingPathComponent(".claude-accounts/\(account.name)").path)
            model.addAccount(account)
        }
        return model
    }
}

@Suite("Finding, ordering and following conversations")
@MainActor
struct SessionsTests {
    /// Someone who works in worktrees of their own finds them where they always were.
    @Test func aWorktreeOfThePersonsIsAFolderLikeAnyOther() throws {
        let home = try SavedHome(), model = try home.model([("Fix it", home.work)]), id = try #require(model.records.first?.id)
        let mine = home.shop.appendingPathComponent(".claude/worktrees/mine", isDirectory: true)
        try FileManager.default.createDirectory(at: mine, withIntermediateDirectories: true)
        model.updateRecord(id) { $0.folder = mine.path }
        #expect(model.lastFolder(of: home.work.id)?.path == mine.path && model.lastAccount(for: mine) == home.work.id && model.startFolders(limit: 5).map(\.path) == [mine.path])
        // An agent's own copy is its project's.
        model.together.add(TogetherRun(task: "Fix it", folder: home.shop.path, place: .copies, seats: [.init(id: id, pick: AgentPick(), root: mine.path)]))
        #expect(model.lastFolder(of: home.work.id)?.path == home.shop.path && model.startFolders(limit: 5).map(\.path) == [home.shop.path])
    }

    @Test func pinsAndUnreadMarksAreKeptUntilTheyreOpened() throws {
        let home = try SavedHome()
        let model = try home.model([("one", home.work), ("two", home.work), ("three", home.home)])
        let ids = model.records.map(\.id)
        #expect(model.sidebarOrder == ids)
        model.setPinned(ids[2], true)
        model.markUnread(ids[1])
        #expect(model.sidebarOrder == [ids[2], ids[0], ids[1]])
        #expect(model.mark(ids[1]) == .unread && model.mark(ids[0]) == .none)

        // As saved, for the next time Lanes opens.
        let again = AppModel(paths: home.paths)
        #expect(again.record(ids[2])?.pinned == true)
        #expect(again.mark(ids[1]) == .unread)
        again.opened([ids[1]])
        #expect(again.mark(ids[1]) == .none && AppModel(paths: home.paths).record(ids[1])?.unread == false)
    }

    @Test func theOrderFollowsTheListAndOlderWaysOfListingAreTheSame() throws {
        let home = try SavedHome()
        let model = try home.model([("b", home.home), ("a", home.work), ("c", home.home)])
        let ids = model.records.map(\.id)
        model.show(ids[1])
        model.openNeighbour(1)
        #expect(model.selectedSessions == [ids[0]])
        model.updatePreferences { $0.sidebar = .init(grouping: .none, sorting: .name) }
        model.openNeighbour(1)
        #expect(model.selectedSessions == [ids[2]])
    }

    @Test func controlTabStepsThroughWhatWasUsedLast() throws {
        let home = try SavedHome()
        let model = try home.model([("one", home.work), ("two", home.work), ("three", home.home)])
        let ids = model.records.map(\.id), switcher = Switcher()
        for id in [ids[2], ids[0], ids[1]] { model.show(id); switcher.follow(model) }
        // Quickly: back to the one before, and back again.
        switcher.step(1, model); switcher.finish(model); switcher.follow(model)
        #expect(model.selectedSessions == [ids[0]])
        switcher.step(1, model); switcher.finish(model); switcher.follow(model)
        #expect(model.selectedSessions == [ids[1]])
        // Further with each press, and round the other way.
        switcher.step(1, model); switcher.step(1, model)
        #expect(switcher.ids == [ids[1], ids[0], ids[2]] && switcher.at == 2)
        switcher.step(1, model); switcher.step(-1, model)
        switcher.finish(model); switcher.follow(model)
        #expect(model.selectedSessions == [ids[2]])
        // Let go of with Escape, nothing changes.
        switcher.step(1, model); switcher.cancel()
        #expect(model.selectedSessions == [ids[2]] && !switcher.isStepping)
        // From a page, it goes to the last one used.
        model.openPage(.home)
        switcher.step(1, model); switcher.finish(model)
        #expect(model.selectedSessions == [ids[2]])
        // Of several panes, the cursor moves and none closes.
        model.showBeside(ids[0])
        model.focusedPane = ids[0]
        switcher.follow(model)
        switcher.step(1, model); switcher.finish(model)
        #expect(model.selectedSessions == [ids[2], ids[0]] && model.focusedPane == ids[2])
    }

    @Test func choicesGoToTheNewSessionAsFlags() async throws {
        let home = try SavedHome()
        let model = try home.model([])
        await model.bootstrap()
        try await wait("signed in") { model.status(home.work.id).auth?.loggedIn == true }
        var choices = StartChoices(model: .sonnet, effort: .low)
        choices.mode = .plan
        let id = try #require(model.startSession(accountId: home.work.id, folder: home.shop, remoteControl: false, message: "Make a page", ownCopy: true, copyFrom: .head, choices: choices)).id
        let file = home.url.appendingPathComponent(".claude-accounts/Work/started-with.json")
        func args() -> [String] { (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? [] }
        try await wait("started") { args().contains("--session-id") }
        let first = args(), flags = try #require(first.firstIndex(of: "--model"))
        #expect(first[flags...].starts(with: ["--model", "sonnet", "--effort", "low", "--permission-mode", "plan"]))
        let settings = try #require(first.firstIndex(of: "--settings").map { first[$0 + 1] })
        #expect(settings.contains(#""worktree":{"baseRef":"head"}"#))

        // Remote Control is for a session's start, so changing it starts it again, with the same conversation.
        try await wait("ready") { model.isQuiet(id) && model.terminals[id]?.wasReady == true && model.chat(id).outbox.isEmpty }
        // Claude Code has nothing to go on with before it has saved something.
        try await wait("saved") { model.record(id).map(model.hasSaved) == true }
        model.setRemoteControl(id, true)
        model.restart(id)
        try await wait("started again") { args().first == "--resume" }
        #expect(args().last == "--remote-control" && !args().contains("--model"))
        model.sendMessage("Another page", to: id)

        // It finished while nobody looked: still marked after it's put to sleep, and when Lanes opens again.
        model.openPage(.home)
        try await wait("finished") { model.mark(id) == .finished }
        model.sleep(id)
        try await wait("asleep") { model.terminals[id] == nil }
        #expect(model.mark(id) == .finished)
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)
        #expect(AppModel(paths: home.paths).mark(id) == .unread)
    }

    @Test func aConversationSavedAsMarkdown() async throws {
        let home = try SavedHome()
        let model = try home.model([("Fix it", home.work)])
        let source = home.url.appendingPathComponent("a.jsonl"), place = home.url.appendingPathComponent("Fix it.md")
        try Data(#"{"type":"user","uuid":"1","message":{"role":"user","content":"Fix it"}}"# .appending("\n").utf8).write(to: source)
        await model.writeMarkdown(title: "Fix it", folder: home.shop.path, to: place) { ChatTranscript().updated(from: source).items }
        let text = try String(contentsOf: place, encoding: .utf8)
        #expect(text.hasPrefix("# Fix it\n") && text.hasSuffix("## You\n\nFix it\n") && text.contains("`~/projects/shop`"))
        #expect(model.banner == nil)
        await model.writeMarkdown(title: "Fix it", folder: home.shop.path, to: home.url.appendingPathComponent("no/such/place.md")) { ChatTranscript().updated(from: source).items }
        #expect(model.banner?.hasPrefix("Lanes couldn't save") == true)
    }

    @Test func checksAreAskedForAtMostOnceAMinute() async throws {
        let home = try SavedHome()
        let watch = ChecksWatch(), url = URL(string: "https://github.com/acme/shop/pull/128")!
        let environment = ["PATH": "/nowhere:" + home.url.appendingPathComponent(".local/bin").path, "HOME": home.url.path]
        await watch.look(at: url, folder: home.shop, environment: environment)
        let first = try #require(watch.answers[url])
        #expect(try first.result.get().summary == "1 of 5 checks failed, 1 still running")
        await watch.look(at: url, folder: home.shop, environment: environment)
        #expect(watch.answers[url]?.at == first.at)
        // Without `gh` there's nothing to ask, and nothing to show.
        let without = ChecksWatch()
        await without.look(at: url, folder: nil, environment: ["PATH": "/nowhere"])
        #expect(without.isPossible == false && without.answers.isEmpty)
    }
}
