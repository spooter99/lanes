import Foundation
import Testing
@testable import Lanes
@testable import LanesCore

/// A project whose folder is a git project: its chats have copies of their own.
@MainActor
@Suite("A project's chats in their own copies", .serialized) struct ProjectCopiesTests {
    private func open(_ home: TestHome, git: Bool = true, _ change: (inout LanesProject) -> Void = { _ in }) async throws -> (AppModel, PretendMaker, UUID) {
        if git { try home.makeGitProject() }
        let (model, pretend) = try await home.openWithMakers()
        var project = LanesProject(name: "Shop", folders: [home.project.path], lead: .init(maker: .codex), worker: .init(maker: .codex))
        change(&project)
        #expect(model.addProject(project))
        return (model, pretend, project.id)
    }

    private func close(_ model: AppModel) async {
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)
    }

    private func copy(_ model: AppModel, _ id: UUID) throws -> ProjectCopy { try #require(model.together.run(of: id)?[seat: id]?.copy) }
    private func standing(_ model: AppModel, _ id: UUID) -> ChatStanding? { model.record(id).map(model.standing) }

    /// A chat that was given something, changed a file in its copy and is done.
    private func done(_ model: AppModel, _ pretend: PretendMaker, _ home: TestHome, in project: UUID, _ message: String = "Fix the total", files: [String: String] = ["cart.ts": "export const total = 2\n"], from: UUID? = nil) async throws -> UUID {
        pretend.holds = true
        let before = pretend.links.count, id = try #require(model.newChat(in: project, message: message, from: from), "\(model.banner ?? "")")
        try await wait("it has its task") { pretend.links.count == before + 1 && pretend.last.heard.count == 1 && model.activity(of: id) == .working }
        let place = try copy(model, id)
        for (name, text) in files { try home.write(name, text, in: place.root) }
        pretend.last.say(.item(ChatItem(id: "said-\(id)", body: .text("Done with it."))), .ended(.done))
        try await wait("its work is known") { model.isQuiet(id) && model.together.run(of: id)?[seat: id]?.sum?.files == files.count }
        pretend.holds = false
        return id
    }

    @Test func aChatWorksInACopyAndItsWorkGoesInWithAClick() async throws {
        let home = try TestHome(), (model, pretend, project) = try await open(home)
        // Nothing is made before there's something to do.
        let id = try #require(model.newChat(in: project))
        #expect(pretend.links.isEmpty && !model.isRunning(id) && model.work(of: id) == .toCopy && model.workNotice(id)?.words == "Gets its own copy of app with your first message.")
        #expect(try home.git(["worktree", "list"]).split(separator: "\n").count == 1)
        #expect(ChatWords.line(try #require(model.record(id)), .idle, nil, model).text == "Ready for its first message")
        pretend.holds = true
        model.sendMessage("Fix the total", to: id)
        #expect(model.activity(of: id) == .working && model.isMakingCopy(id) && model.workNotice(id)?.kind == .busy)
        // More, before its copy is there: both go, in order.
        model.sendMessage("And the tax", to: id)
        try await wait("it has both") { pretend.links.first?.heard.map(\.text) == ["Fix the total", "And the tax"] }
        let place = try copy(model, id)
        #expect(pretend.links.count == 1 && pretend.last.start.folder == place.folder && model.folder(of: id)?.path == place.folder && model.record(id)?.folder == place.folder && place.name.hasPrefix("codex-fix-the-total"))
        #expect(pretend.last.start.instructions?.contains("You work in your own copy") == true && pretend.last.start.instructions?.contains(place.root) == true)
        #expect(model.workNotice(id) == nil && model.chats(in: model.project(project)!).map(\.id) == [id])

        try home.write("cart.ts", "export const total = 2\n", in: place.root)
        try home.write("tax.ts", "export const tax = 1\n", in: place.root)
        pretend.last.say(.item(ChatItem(id: "a", body: .text("Both done."))), .ended(.done), .ended(.done))
        try await wait("its work waits") { model.work(of: id)?.isWaiting == true }
        #expect(home.read("cart.ts") == "export const total = 1\n" && standing(model, id) == .ready)
        model.setUnread(id, false)
        // Looked at, and still not done with: its work isn't in.
        #expect(standing(model, id) == .ready && model.workNotice(id)?.actions == [.bringIn(more: false), .see] && model.workNotice(id)?.sum?.files == 2)
        await model.act(.bringIn(more: false), on: id)
        #expect(model.together.trouble.isEmpty && model.together.leaving.isEmpty, "\(model.together.trouble) \(model.together.leaving)")
        #expect(home.read("cart.ts") == "export const total = 2\n" && home.read("tax.ts") != nil && standing(model, id) == .done && model.record(id)?.resolved == false)
        #expect(ProjectDesk.shared.brought[project] == id && model.workNotice(id)?.kind == .good && !model.listedChats(in: model.project(project)!).contains { $0.id == id })
        await model.act(.undo, on: id)
        #expect(home.read("cart.ts") == "export const total = 1\n" && home.read("tax.ts") == nil && standing(model, id) == .ready)

        // It goes on after its work went in: only what's new is said to be missing, and only when there is something.
        await model.act(.bringIn(more: false), on: id)
        pretend.last.holds = false
        model.sendMessage("Is that all?", to: id)
        try await wait("it answered, and there's nothing new") { model.isQuiet(id) && pretend.last.heard.count == 3 && model.together.run(of: id)?.isIn(id) == true }
        try home.write("tax.ts", "export const tax = 2\n", in: place.root)
        await model.readSeat(id)
        #expect(model.workNotice(id)?.actions.first == .bringIn(more: true) && standing(model, id) == .ready)
        await model.act(.bringIn(more: true), on: id)
        #expect(home.read("tax.ts") == "export const tax = 2\n")

        // The copy goes with a click, and the chat never goes on in the project itself instead.
        await model.act(.removeCopy, on: id)
        #expect(model.together.trouble.isEmpty && model.together.leaving.isEmpty, "\(model.together.trouble) \(model.together.leaving)")
        #expect(!FileManager.default.fileExists(atPath: place.root) && model.work(of: id) == .isIn(nil) && standing(model, id) == .done)
        let said = pretend.last.heard.count
        model.sendMessage("One more thing", to: id)
        #expect(model.banner?.contains("was removed") == true && pretend.links.count == 1 && pretend.last.heard.count == said && model.chat(id).draft == "One more thing")
        // What was brought in can still be taken out, as it came: first the second time.
        await model.act(.undo, on: id)
        #expect(home.read("cart.ts") == "export const total = 2\n" && home.read("tax.ts") == "export const tax = 1\n" && model.workNotice(id)?.actions == [.undo])
        await model.act(.undo, on: id)
        #expect(home.read("cart.ts") == "export const total = 1\n")
        await close(model)
    }

    @Test func whatDoesntFitIsSortedOutFromTheProject() async throws {
        let home = try TestHome(), (model, pretend, project) = try await open(home), id = try await done(model, pretend, home, in: project)
        try home.write("cart.ts", "export const total = 9 // mine\n")
        model.openProject(project)
        await model.act(.bringIn(more: false), on: id)
        #expect(model.workNotice(id)?.kind == .caution && model.workNotice(id)?.actions == [.sortOut, .tryAgain, .close] && home.read("cart.ts") == "export const total = 9 // mine\n")
        await model.act(.see, on: id)
        #expect(ProjectDesk.shared.results.contains(id) && model.chatsInPanes == [id])
        await model.act(.sortOut, on: id)
        // In its box, beside the project: the window is still the project's.
        #expect(model.chat(id).draft.contains("don't fit into the project") && model.shownProject?.id == project && model.chatsInPanes == [id] && !ProjectDesk.shared.results.contains(id) && model.workNotice(id)?.kind == .waiting)
        // It gets the project's version, which isn't the one in its copy, and nothing to write on in the project itself.
        let place = try copy(model, id), before = pretend.last.heard.count
        pretend.last.holds = true
        model.sendWritten(id)
        try await wait("it has it") { pretend.last.heard.count == before + 1 }
        let given = try #require(pretend.last.heard.last?.files.first)
        #expect(try String(contentsOfFile: given, encoding: .utf8) == "export const total = 9 // mine\n" && !given.hasPrefix(home.project.path))
        try home.write("cart.ts", "export const total = 2 // mine\n", in: place.root)
        pretend.last.say(.item(ChatItem(id: "b", body: .text("Both are in."))), .ended(.done))
        try await wait("it's done") { model.isQuiet(id) && model.workNotice(id)?.kind == .waiting }
        await model.act(.bringIn(more: false), on: id)
        #expect(home.read("cart.ts") == "export const total = 2 // mine\n" && standing(model, id) == .done, "\(model.together.trouble)")
        // And a file of the project that the person adds goes as the copy has it.
        model.chat(id).files = [home.project.appendingPathComponent("cart.ts")]
        model.chat(id).draft = "Is this right?"
        model.sendWritten(id)
        try await wait("it has that too") { pretend.last.heard.count == before + 2 }
        #expect(pretend.last.heard.last?.files == [place.root + "/cart.ts"])
        await close(model)
    }

    @Test func theNextChatHasWhatWasBroughtInOrBeginsFromAnothersWork() async throws {
        let home = try TestHome(), (model, pretend, project) = try await open(home), first = try await done(model, pretend, home, in: project)
        #expect(model.whyNotFrom(first, for: .init(maker: .grok), in: model.project(project)!) == nil)
        // It begins with work that isn't in the project, and adds its own.
        let second = try await done(model, pretend, home, in: project, "Add the tax", files: ["cart.ts": "export const total = 2\nexport const tax = 1\n"], from: first)
        #expect(pretend.last.start.instructions?.contains("“Fix the total”") == true && model.workNotice(second)?.detail?.contains("goes in with it") == true)
        #expect(home.read("cart.ts") == "export const total = 1\n")
        // Where the first one's doesn't fit, the second's doesn't either, and says where to go.
        try home.write("cart.ts", "mine\n")
        await model.act(.bringIn(more: false), on: second)
        #expect(model.workNotice(second)?.actions == [.open(first), .close] && model.workNotice(first)?.actions.first == .sortOut && home.read("cart.ts") == "mine\n")
        try home.write("cart.ts", "export const total = 1\n")
        await model.act(.bringIn(more: false), on: second)
        #expect(home.read("cart.ts") == "export const total = 2\nexport const tax = 1\n" && standing(model, first) == .done && standing(model, second) == .done)
        // Neither is committed, and the next one has both.
        let third = try await done(model, pretend, home, in: project, "Round it", files: ["round.ts": "export const round = 1\n"])
        #expect(try home.read("cart.ts", in: copy(model, third).root) == "export const total = 2\nexport const tax = 1\n" && copy(model, third).madeOf == .changes)
        #expect(model.together.run(of: third)?[seat: third]?.sum?.files == 1)
        await close(model)
    }

    @Test func workItBeganFromComesAlongWhenItCantGoInByItself() async throws {
        let home = try TestHome(), (model, pretend, project) = try await open(home), first = try await done(model, pretend, home, in: project)
        let second = try await done(model, pretend, home, in: project, "Add the tax", files: ["tax.ts": "export const tax = 1\n"], from: first)
        // The first one's copy goes, with its work.
        await model.act(.removeCopy, on: first)
        #expect(model.workNotice(first)?.actions == [.removeNow, .keepCopy])
        await model.act(.removeNow, on: first)
        #expect(model.work(of: first) == .removed(hadWork: true))
        await model.act(.bringIn(more: false), on: second)
        #expect(home.read("cart.ts") == "export const total = 2\n" && home.read("tax.ts") != nil)
        await close(model)
    }

    @Test func workOfAClaudeAccountStaysWithThatAccount() async throws {
        let home = try TestHome(), (model, pretend, project) = try await open(home), first = try await done(model, pretend, home, in: project)
        let mine = try await home.account(in: model), other = Account(name: "Other", color: .orange, folder: .custom(path: home.url.appendingPathComponent(".claude-accounts/other").path))
        model.addAccount(other)
        model.together.change(model.together.run(of: first)!.id) { $0.seats[0].from = .init(chat: UUID(), title: "Before", account: other.id) }
        let shop = model.project(project)!
        #expect(model.whyNotFrom(first, for: .init(maker: .claude, account: mine), in: shop)?.contains("another Claude account") == true)
        #expect(model.whyNotFrom(first, for: .init(maker: .claude, account: other.id), in: shop) == nil && model.whyNotFrom(first, for: .init(maker: .grok), in: shop) == nil)
        model.choose(MakerChoice(maker: .claude, account: mine), for: first)
        #expect(model.chat(first).next == nil && model.banner?.contains("stays with its own Claude account") == true)
        // Asked beside it, Claude reads what was said there: that's for the same account.
        try await wait("signed in") { model.signedInAccounts.count == 2 }
        #expect(model.askBeside(.claude, "Look at the page", from: first).flatMap(model.record)?.accountId == other.id)
        await close(model)
    }

    @Test func withoutGitItWorksInTheFolderAndSaysSo() async throws {
        let home = try TestHome(), (model, pretend, project) = try await open(home, git: false)
        let id = try #require(model.newChat(in: project, message: "Fix the total"))
        try await wait("it answers") { model.isQuiet(id) && pretend.last.heard.count == 1 }
        #expect(pretend.last.start.folder == home.project.path && model.together.runs.isEmpty && model.work(of: id) == .folder(.notGit))
        #expect(model.workNotice(id)?.words == "Works in app itself, not in a copy: it doesn't use git.")
        // Git, and nothing to begin from yet.
        try home.git(["init", "-q"])
        var schedule = model.blankSchedule(in: model.project(project)!)
        schedule.message = "Measure it"
        model.runSchedule(schedule)
        let second = try #require(model.records.last?.id)
        try await wait("it works there too") { model.isQuiet(second) && pretend.links.count == 2 && pretend.last.heard.count == 1 }
        #expect(pretend.last.start.folder == home.project.path && model.work(of: second) == .folder(.noCommits) && model.record(second)?.together == nil && model.together.runs.isEmpty)
        // It says so the next time as well, and one that wasn't to have a copy says nothing.
        await close(model)
        let (again, _) = try await home.openWithMakers()
        #expect(again.work(of: second) == .folder(.noCommits))
        again.updateProject(project) { $0.ownCopies = false }
        let plain = try #require(again.newChat(in: project))
        #expect(again.work(of: plain) == nil)
        await close(again)
    }

    @Test func aScheduledChatHasItsCopyAndKeepsItThroughEverything() async throws {
        let home = try TestHome(), (model, pretend, project) = try await open(home)
        var schedule = model.blankSchedule(in: model.project(project)!)
        schedule.message = "Update the packages"
        pretend.holds = true
        model.runSchedule(schedule)
        let id = try #require(model.records.last?.id)
        try await wait("it's at it") { pretend.links.count == 1 && pretend.last.heard.count == 1 }
        let place = try copy(model, id)
        try home.write("cart.ts", "export const total = 2\n", in: place.root)
        // Paused and put away, then Lanes quits in the middle of it.
        model.setPaused(project, true)
        model.setArchived(project, true)
        await close(model)

        let (again, other) = try await home.openWithMakers()
        try await wait("what's in its copy is known") { again.work(of: id)?.isWaiting == true }
        #expect(try copy(again, id) == place)
        again.setArchived(project, false)
        again.setPaused(project, false)
        #expect(standing(again, id) == .ready)
        again.sendMessage("Carry on", to: id)
        try await wait("it goes on where it was") { other.links.count == 1 && other.last.heard.count == 1 && again.isQuiet(id) }
        #expect(other.last.start.folder == place.folder && other.last.start.conversation == "thread-1")
        await again.act(.bringIn(more: false), on: id)
        #expect(home.read("cart.ts") == "export const total = 2\n")
        await close(again)
        let (third, _) = try await home.openWithMakers()
        #expect(standing(third, id) == .done && third.workNotice(id)?.actions.contains(.undo) == true)
        await close(third)
    }

    @Test func oneThatNeverBeganGetsItsCopyLater() async throws {
        let home = try TestHome(), (model, _, project) = try await open(home), id = UUID()
        // In line behind the others when Lanes is closed.
        #expect(model.startChat(in: model.project(project)!, title: "Totals", message: "Fix them", ownCopy: true, id: id, waits: true) == id)
        await close(model)
        let (again, other) = try await home.openWithMakers()
        #expect(again.work(of: id) == .toCopy)
        again.sendMessage("Fix them", to: id)
        try await wait("it begins in a copy") { other.links.count == 1 && other.last.heard.count == 1 }
        #expect(try other.last.start.folder == copy(again, id).folder && copy(again, id).name.hasPrefix("codex-totals"))
        await close(again)
    }

    /// Nobody can go on where there's nothing to work in, so it stays with the one that has it.
    @Test func aChatWhoseCopyIsGoneDoesntChangeHands() async throws {
        let home = try TestHome(), (model, pretend, project) = try await open(home), id = try await done(model, pretend, home, in: project)
        try FileManager.default.removeItem(atPath: copy(model, id).root)
        model.choose(MakerChoice(maker: .grok), for: id)
        model.sendMessage("Go on", to: id)
        try await wait("it says why") { model.banner?.contains("isn't there any more") == true && !model.crew.handing.contains(id) }
        #expect(model.maker(of: id) == .codex && model.chat(id).draft == "Go on" && model.chat(id).next?.maker == .grok && pretend.links.count == 1)
        await close(model)
    }

    @Test func anotherAgentCanTakeItWhileItsCopyIsMade() async throws {
        let home = try TestHome(), (model, pretend, project) = try await open(home)
        let id = try #require(model.newChat(in: project, message: "Fix the total"))
        #expect(model.isMakingCopy(id))
        model.choose(MakerChoice(maker: .grok), for: id)
        model.sendMessage("And the tax", to: id)
        try await wait("Grok has it") { model.maker(of: id) == .grok && model.isQuiet(id) && pretend.links.last?.heard.isEmpty == false && !model.chat(id).hasWaiting }
        // One of them, in the one copy there is, and it knows of both.
        let place = try copy(model, id), said = pretend.last.heard.map(\.text).joined(separator: "\n")
        #expect(pretend.links.count == 1 && pretend.last.start.folder == place.folder && model.folder(of: id)?.path == place.folder && said.contains("Fix the total") && said.contains("And the tax"))
        #expect(try home.git(["worktree", "list"]).split(separator: "\n").count == 2 && model.chat(id).draft.isEmpty)
        await close(model)
    }

    @Test func stoppingWhileItsCopyIsMadePutsTheWordsBack() async throws {
        let home = try TestHome(), (model, pretend, project) = try await open(home)
        let id = try #require(model.newChat(in: project, message: "Fix the total"))
        model.interrupt(id)
        #expect(model.chat(id).draft == "Fix the total")
        try await wait("its copy is there") { !model.isMakingCopy(id) }
        #expect(pretend.links.isEmpty && !model.isRunning(id) && model.activity(of: id) == .stopped && model.banner == nil)
        let place = try copy(model, id)
        model.sendWritten(id)
        try await wait("it begins there") { model.isQuiet(id) && pretend.links.first?.heard.map(\.text) == ["Fix the total"] }
        #expect(try pretend.last.start.folder == place.folder && copy(model, id) == place)
        // Taken off the list in the middle of it: asked as always, once it's known what's there.
        let other = try #require(model.newChat(in: project, message: "Add the tax"))
        model.removeFromList(other)
        try await wait("it's asked") { ProjectDesk.shared.leaving?.id == other }
        #expect(ProjectDesk.shared.leaving?.answer.hasWork == false && pretend.links.count == 1)
        let leaving = try #require(ProjectDesk.shared.leaving)
        ProjectDesk.shared.leaving = nil
        await model.removeWithCopy(leaving)
        try await wait("both are gone") { model.record(other) == nil }
        #expect(try home.git(["worktree", "list"]).split(separator: "\n").count == 2)
        await close(model)
    }

    @Test func aCopyThatCantBeMadeIsSaidAndTriedAgain() async throws {
        let home = try TestHome(), (model, pretend, project) = try await open(home)
        // Something is where the copies go.
        try FileManager.default.createDirectory(at: home.project.appendingPathComponent(".claude"), withIntermediateDirectories: true)
        try home.write(".claude/worktrees", "not a folder")
        let id = try #require(model.newChat(in: project, message: "Fix the total"))
        try await wait("it says so") { model.banner?.contains("didn't start") == true }
        // Its words are back in the box, and it doesn't work in the project itself meanwhile.
        #expect(model.chat(id).draft == "Fix the total" && pretend.links.isEmpty && model.work(of: id) == .toCopy)
        #expect(ChatWords.line(try #require(model.record(id)), .idle, nil, model).text == "Not sent yet. What you wrote is in its box.")
        try FileManager.default.removeItem(at: home.project.appendingPathComponent(".claude/worktrees"))
        model.sendWritten(id)
        try await wait("now it does") { pretend.links.count == 1 && pretend.last.heard.map(\.text) == ["Fix the total"] }
        #expect(try pretend.last.start.folder == copy(model, id).folder)
        await close(model)
    }

    @Test func removingAConversationSaysWhatsInItsCopy() async throws {
        let home = try TestHome(), (model, pretend, project) = try await open(home), desk = ProjectDesk.shared
        let id = try await done(model, pretend, home, in: project), place = try copy(model, id)
        // The next one from the sidebar begins in the project, not in this one's copy.
        #expect(model.lastFolder(of: Maker.codex.lane!)?.path == home.project.path)
        model.askToRemove(id)
        try await wait("it's asked") { desk.leaving != nil }
        let asked = try #require(desk.leaving)
        #expect(asked.id == id && asked.answer.hasWork && asked.answer.words.contains("“cart.ts”") && model.record(id) != nil)
        // Its copy stays unless told otherwise, and can be found.
        desk.leaving = nil
        model.removeFromList(id)
        try await wait("it's off the list") { model.record(id) == nil }
        #expect(FileManager.default.fileExists(atPath: place.root) && model.together.runs.isEmpty)
        // Another one's is still in use.
        let other = try await done(model, pretend, home, in: project, "Add the tax", files: ["tax.ts": "1\n"])
        await close(model)

        let (again, _) = try await home.openWithMakers()
        let found = await again.findCopies()
        #expect(found.map(\.copy.root) == [place.root, try copy(again, other).root] && found.map(\.chat) == [nil, other])
        #expect(found[0].title == "Fix the total" && found[0].maker == .codex && found[1].title == "Add the tax")
        let looked = await again.looked(at: found[0])
        #expect(looked.looked && looked.losses == [.files(["cart.ts"])] && looked.size ?? 0 > 0)
        // Changed since it was looked at: it's said again before anything goes.
        #expect(await again.remove(found[0]).contains("Look again") && FileManager.default.fileExists(atPath: place.root))
        #expect(await again.remove(looked).hasPrefix("Removed 1 copy. Git still has"))
        #expect(!FileManager.default.fileExists(atPath: place.root))
        #expect(await again.findCopies().map(\.chat) == [other] && again.together.left.isEmpty)
        // And one with both at once.
        let otherPlace = try copy(again, other)
        again.askToRemove(other)
        try await wait("it's asked about") { desk.leaving?.id == other }
        let first = try #require(desk.leaving)
        desk.leaving = nil
        // Something more in it by now: that's said before it goes.
        try home.write("more.ts", "1\n", in: otherPlace.root)
        await again.removeWithCopy(first)
        try await wait("it's asked again") { desk.leaving != nil }
        let now = try #require(desk.leaving)
        #expect(now.answer.words.contains("more.ts") && again.record(other) != nil && FileManager.default.fileExists(atPath: otherPlace.root))
        desk.leaving = nil
        await again.removeWithCopy(now)
        try await wait("both are gone") { again.record(other) == nil }
        #expect(!FileManager.default.fileExists(atPath: otherPlace.root) && again.banner?.hasPrefix("Removed 1 copy.") == true)
        await close(again)
    }

    @Test func deletingAProjectSaysWhoseWorkIsntIn() async throws {
        let home = try TestHome(), (model, pretend, project) = try await open(home), desk = ProjectDesk.shared, usual = desk.trash
        desk.trash = { try FileManager.default.removeItem(at: $0) }
        defer { desk.trash = usual }
        let id = try await done(model, pretend, home, in: project), place = try copy(model, id)
        #expect(model.deleteBlocker(model.project(project)!) == nil && model.whatGoes(model.project(project)!).contains("“Fix the total” has work that isn't in the project yet: its copy stays"))
        model.deleteProject(project)
        #expect(model.project(project) == nil && FileManager.default.fileExists(atPath: place.root) && model.together.run(of: id)?.hasWork(id) == true)
        // One that works in Lanes' own folder for the project would take the copy with it.
        let own = LanesProject(name: "Own", worker: .init(maker: .codex)), folder = model.place(of: own.id).work.path
        #expect(model.addProject(own))
        for command in [["init", "-q"], ["commit", "-qm", "First", "--allow-empty"]] { try home.git(["-C", folder] + command) }
        let inside = try await done(model, pretend, home, in: own.id, files: ["plan.md": "x\n"])
        model.stop(inside)
        try await wait("stopped") { !model.isRunning(inside) }
        #expect(model.deleteBlocker(own)?.contains("isn't in the project yet") == true)
        model.deleteProject(own.id)
        #expect(model.project(own.id) != nil)
        await model.act(.bringIn(more: false), on: inside)
        #expect(model.deleteBlocker(own) == nil)
        await close(model)
    }

    /// Six at once in a part of a bigger project, on top of changes nobody committed; then all of it goes in, and nothing is left behind.
    @Test func manyAtOnceDontGetInEachOthersWay() async throws {
        let home = try TestHome()
        try home.makeGitProject()
        try FileManager.default.createDirectory(at: home.project.appendingPathComponent("web"), withIntermediateDirectories: true)
        try home.write("web/صفحة رئيسية.md", "مرحبا\n")
        try home.write("web/list.txt", (1...60).map { "line \($0)\n" }.joined())
        for command in [["add", "-A"], ["commit", "-qm", "Web"]] { try home.git(command) }
        try home.write("web/list.txt", (1...60).map { $0 == 1 ? "line 1, mine\n" : "line \($0)\n" }.joined())
        let (model, pretend, project) = try await open(home, git: false) { $0.folders = [home.project.path + "/web"] }
        let head = try home.git(["rev-parse", "HEAD"]), index = try home.git(["ls-files", "-s"])
        pretend.holds = true
        let ids = try (1...6).map { try #require(model.newChat(in: project, agent: .init(maker: $0 % 2 == 0 ? .grok : .codex), message: "Part \($0)")) }
        try await wait("all of them are at it", seconds: 25) { pretend.links.count == 6 && pretend.links.allSatisfy { $0.heard.count == 1 } }
        let copies = try ids.map { try copy(model, $0) }
        #expect(Set(copies.map(\.root)).count == 6 && Set(copies.map(\.branch)).count == 6)
        for (n, one) in copies.enumerated() {
            let link = try #require(pretend.links.first { $0.start.folder == one.folder })
            #expect(one.folder == one.root + "/web" && home.read("web/list.txt", in: one.root)?.hasPrefix("line 1, mine\n") == true)
            var lines = try #require(home.read("list.txt", in: one.folder)).split(separator: "\n").map(String.init)
            lines[n * 9 + 5] += ", part \(n + 1)"
            try home.write("list.txt", lines.joined(separator: "\n") + "\n", in: one.folder)
            try home.write("جزء \(n + 1).md", "\(n + 1)\n", in: one.folder)
            link.say(.item(ChatItem(id: "said-\(n)", body: .text("Done."))), .ended(.done))
        }
        try await wait("their work waits", seconds: 25) { ids.allSatisfy { model.work(of: $0)?.isWaiting == true } }
        for id in ids.reversed() { await model.act(.bringIn(more: false), on: id) }
        #expect(model.together.trouble.isEmpty, "\(model.together.trouble)")
        let all = try #require(home.read("web/list.txt"))
        for n in 1...6 { #expect(all.contains("line \((n - 1) * 9 + 6), part \(n)\n") && home.read("web/جزء \(n).md") == "\(n)\n") }
        #expect(all.hasPrefix("line 1, mine\n") && ids.allSatisfy { standing(model, $0) == .done })
        for id in ids { await model.act(.removeCopy, on: id) }
        #expect(try home.git(["worktree", "list"]).split(separator: "\n").count == 1 && home.git(["branch", "--list", "worktree-*"]).isEmpty)
        #expect(try home.git(["rev-parse", "HEAD"]) == head && home.git(["ls-files", "-s"]) == index)
        await close(model)
    }

    @Test func workMergedAnotherWayIsInTheProject() async throws {
        let home = try TestHome(), (model, pretend, project) = try await open(home), id = try await done(model, pretend, home, in: project), place = try copy(model, id)
        let next = try await done(model, pretend, home, in: project, "Add the tax", files: ["cart.ts": "export const total = 2\nexport const tax = 1\n"], from: id)
        // Pushed from the copy and merged, say.
        try home.git(["-C", place.root, "add", "-A"])
        try home.git(["-C", place.root, "commit", "-qm", "Two"])
        try home.git(["merge", "-q", place.branch])
        #expect(standing(model, id) == .ready)
        await model.lookAtCopies()
        #expect(standing(model, id) == .done && model.work(of: id) == .isIn(.init(root: place.root, branch: place.branch)) && model.workNotice(id)?.actions == [.removeCopy, .see])
        // What began from it only brings its own.
        await model.act(.bringIn(more: false), on: next)
        #expect(home.read("cart.ts") == "export const total = 2\nexport const tax = 1\n" && model.workNotice(next)?.kind == .good, "\(model.together.trouble)")
        await model.act(.undo, on: next)
        #expect(home.read("cart.ts") == "export const total = 2\n")
        await model.act(.removeCopy, on: id)
        #expect(!FileManager.default.fileExists(atPath: place.root) && model.together.leaving.isEmpty)
        await close(model)
    }

    /// The person goes on from what was brought in, and so does the chat. This used to say that it can't be taken out any more.
    @Test func whatsNewGoesInOverThePersonsOwn() async throws {
        let home = try TestHome(), (model, pretend, project) = try await open(home), id = try await done(model, pretend, home, in: project, files: ["cart.ts": "one\ntwo\nthree\nfour\nfive\n"]), place = try copy(model, id)
        await model.act(.bringIn(more: false), on: id)
        try home.write("cart.ts", "one, mine\ntwo\nthree\nfour\nfive\n")
        try home.write("cart.ts", "one\ntwo\nthree\nfour\nfive, more\n", in: place.root)
        await model.readSeat(id)
        #expect(model.workNotice(id)?.actions == [.bringIn(more: true), .see])
        await model.act(.bringIn(more: true), on: id)
        #expect(home.read("cart.ts") == "one, mine\ntwo\nthree\nfour\nfive, more\n" && model.work(of: id) == .isIn(.init(root: place.root, branch: place.branch)), "\(model.together.trouble)")
        // One at a time, the last first. The first can't be taken out any more, because the person went on from it.
        await model.act(.undo, on: id)
        #expect(home.read("cart.ts") == "one, mine\ntwo\nthree\nfour\nfive\n" && model.workNotice(id)?.actions == [.bringIn(more: true), .see] && model.workNotice(id)?.detail?.contains("still there") == true)
        await model.act(.undo, on: id)
        #expect(home.read("cart.ts") == "one, mine\ntwo\nthree\nfour\nfive\n" && model.workNotice(id)?.words.contains("can't be taken out") == true)
        await model.act(.close, on: id)
        // It takes back all it did: that's for the project too, and the person's own stays.
        try home.write("cart.ts", "export const total = 1\n", in: place.root)
        await model.readSeat(id)
        #expect(model.workNotice(id)?.words == "It has taken back what was brought in." && standing(model, id) == .ready)
        await close(model)
    }

    @Test func whatIsCommittedInACopyIsSaidBeforeItGoes() async throws {
        let home = try TestHome(), (model, pretend, project) = try await open(home), id = try await done(model, pretend, home, in: project), place = try copy(model, id)
        try home.git(["-C", place.root, "add", "-A"])
        try home.git(["-C", place.root, "commit", "-qm", "Two"])
        await model.act(.removeCopy, on: id)
        #expect(model.workNotice(id)?.actions == [.removeNow, .keepCopy] && model.workNotice(id)?.detail?.contains("stays on the branch \(place.branch)") == true && FileManager.default.fileExists(atPath: place.root))
        await model.act(.keepCopy, on: id)
        #expect(model.workNotice(id)?.kind == .waiting)
        await model.act(.removeCopy, on: id)
        await model.act(.removeNow, on: id)
        #expect(!FileManager.default.fileExists(atPath: place.root) && model.work(of: id) == .removed(hadWork: true) && model.workNotice(id)?.detail?.contains("still on \(place.branch)") == true)
        #expect(try home.git(["show", place.branch + ":cart.ts"]).contains("total = 2"))
        await close(model)
    }

    // MARK: Claude's

    @Test func claudeMakesItsOwnCopyAndItsWorkGoesInTheSameWay() async throws {
        let home = try TestHome(), (model, _, project) = try await open(home), account = try await home.account(in: model)
        try home.trustProject()
        model.updateProject(project) { $0.worker = .init(maker: .claude, account: account) }
        let id = try #require(model.newChat(in: project, message: "Add a discount code"))
        try await wait("its work waits", seconds: 25) { model.isQuiet(id) && model.work(of: id)?.isWaiting == true }
        let started = home.url.appendingPathComponent(".claude-accounts/work/started-with.json")
        func arguments() throws -> [String] { try JSONDecoder().decode([String].self, from: Data(contentsOf: started)) }
        let root = try #require(model.together.run(of: id)?[seat: id]?.root)
        #expect(try arguments().contains("--worktree") && arguments().contains((root as NSString).lastPathComponent) && home.read("src/cart.ts") == nil)
        await model.act(.bringIn(more: false), on: id)
        #expect(home.read("src/cart.ts") != nil && standing(model, id) == .done)

        // What's in the project now isn't committed: the next one gets a copy with it.
        let next = try #require(model.newChat(in: project, message: "Make a page"))
        try await answered(model, next, 2)
        let place = try copy(model, next)
        #expect(try !arguments().contains("--worktree") && home.read("src/cart.ts", in: place.root) != nil && model.record(next)?.folder == place.folder)
        // Its copy removed, Claude Code would go on in the project itself: Lanes doesn't start it.
        model.stop(id)
        try await wait("stopped") { !model.isRunning(id) }
        await model.act(.removeCopy, on: id)
        #expect(model.work(of: id) == .isIn(nil))
        model.sendMessage("Go on", to: id)
        try await wait("it says why") { model.banner?.contains("was removed") == true }
        #expect(!model.isRunning(id) && model.chat(id).draft == "Go on")
        // Nor does a fresh start take its conversation away for nothing.
        let conversation = model.record(id)?.conversationId
        model.startFresh(id)
        #expect(model.record(id)?.conversationId == conversation && !model.isRunning(id))
        await close(model)
    }

    @Test func claudeInLineWhenLanesClosedGetsItsCopyLater() async throws {
        let home = try TestHome(), (model, _, project) = try await open(home), account = try await home.account(in: model), id = UUID()
        try home.trustProject()
        model.updateProject(project) { $0.worker = .init(maker: .claude, account: account) }
        #expect(model.startChat(in: model.project(project)!, title: "Page", message: "Make a page", ownCopy: true, id: id, waits: true) == id)
        await close(model)
        let (again, _) = try await home.openWithMakers()
        try await wait("signed in") { again.status(account).auth?.loggedIn == true }
        again.sendMessage("Make a page", to: id)
        try await answered(again, id, 2)
        let root = try #require(again.together.run(of: id)?[seat: id]?.root)
        #expect(root.contains("/.claude/worktrees/claude-page") && again.folder(of: id)?.path == root && FileManager.default.fileExists(atPath: root))
        await close(again)
    }

    @Test func aConversationWithACopyMovesInWithIt() async throws {
        let home = try TestHome(), (model, _, project) = try await open(home), account = try await home.account(in: model)
        try home.trustProject()
        let talk = try #require(model.startSession(accountId: account, folder: home.project, message: "Add a discount code", ownCopy: true)?.id)
        try await answered(model, talk, 2, seconds: 20)
        // Claude Code tells its status line where it is.
        let name = try #require(try FileManager.default.contentsOfDirectory(atPath: home.project.path + "/.claude/worktrees").first)
        try JSONSerialization.data(withJSONObject: ["worktree": ["name": name, "path": home.project.path + "/.claude/worktrees/" + name]]).write(to: model.paths.statusDirectory.appendingPathComponent("\(talk.uuidString).json"))
        try await wait("Lanes knows of its copy", seconds: 20) { model.reports[talk]?.worktreePath != nil }
        model.move(talk, to: project)
        try await wait("its work waits") { model.work(of: talk)?.isWaiting == true }
        await model.act(.bringIn(more: false), on: talk)
        #expect(home.read("src/cart.ts") != nil)
        await close(model)
    }
}
