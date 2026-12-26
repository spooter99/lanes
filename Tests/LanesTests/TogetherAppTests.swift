import Foundation
import Testing
@testable import Lanes
@testable import LanesCore

extension TestHome {
    /// The project, as a git project with one file in it.
    func makeGitProject() throws {
        try write("cart.ts", "export const total = 1\n")
        for command in [["init", "-q", "-b", "main"], ["add", "-A"], ["commit", "-qm", "First"]] { try git(command) }
    }

    func write(_ name: String, _ text: String, in folder: String? = nil) throws {
        try Data(text.utf8).write(to: URL(fileURLWithPath: (folder ?? project.path) + "/" + name))
    }

    func read(_ name: String, in folder: String? = nil) -> String? { try? String(contentsOfFile: (folder ?? project.path) + "/" + name, encoding: .utf8) }

    @discardableResult
    func git(_ arguments: [String]) throws -> String {
        let process = Process(), out = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", project.path] + arguments
        process.environment = ProcessInfo.processInfo.environment.merging(["GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1", "GIT_AUTHOR_NAME": "Sam", "GIT_AUTHOR_EMAIL": "sam@example.com", "GIT_COMMITTER_NAME": "Sam", "GIT_COMMITTER_EMAIL": "sam@example.com"]) { $1 }
        (process.standardOutput, process.standardError) = (out, FileHandle.nullDevice)
        try process.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitForEnd()
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The account told Claude Code to trust the project.
    func trustProject() throws {
        let folder = url.appendingPathComponent(".claude-accounts/work")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: ["projects": [project.path: ["hasTrustDialogAccepted": true]]]).write(to: folder.appendingPathComponent(".claude.json"))
    }
}

@MainActor
@Suite("Several agents at one task", .serialized) struct TogetherAppTests {
    private func start(_ model: AppModel, _ home: TestHome, _ picks: [AgentPick], _ text: String = "Add a discount code", copy: Worktree.Base? = .head, answers: Bool = false) async throws -> TogetherRun {
        let went = await model.startTogether(StartOrder(folder: home.project, picks: picks, text: text, copy: copy, onlyAnswers: answers))
        try #require(went, "\(model.banner ?? "it didn't start")")
        return try #require(model.together.runs.first)
    }

    private func state(_ model: AppModel, _ id: UUID) -> SeatState? { model.together.run(of: id)?[seat: id].map(model.state) }

    /// The pretend program of one seat: Codex and Grok share an engine in these tests.
    private func link(_ pretend: PretendMaker, _ run: TogetherRun, _ n: Int) throws -> PretendMaker.Link { try #require(pretend.links.last { $0.start.folder == run.seats[n].copy?.folder }) }

    /// Every pretend program has the task and is at it.
    private func atWork(_ model: AppModel, _ pretend: PretendMaker, _ run: TogetherRun) async throws {
        do { try await wait("all at it") { pretend.links.count == run.seats.count && pretend.links.allSatisfy { $0.heard.count == 1 } && run.seats.allSatisfy { state(model, $0.id) == .working } } } catch {
            Issue.record("heard \(pretend.links.map(\.heard.count)), states \(run.seats.map { String(describing: state(model, $0.id)) }), sessions \(run.seats.map { String(describing: model.crew.sessions[$0.id]?.state) }), outbox \(run.seats.map { model.chats[$0.id]?.outbox ?? [] }), banner \(model.banner ?? "")")
            throw error
        }
        try await Task.sleep(nanoseconds: 60_000_000)
    }

    @Test func eachWorksInItsOwnCopyAndOneIsKept() async throws {
        let home = try TestHome(), (model, pretend) = try await home.openWithMakers()
        try home.makeGitProject()
        let account = try await home.account(in: model)
        try home.trustProject()
        pretend.holds = true
        let run = try await start(model, home, [AgentPick(maker: .claude, account: account, model: "sonnet"), AgentPick(maker: .codex, model: "small"), AgentPick(maker: .grok)])
        let (claude, codex, grok) = (run.seats[0].id, run.seats[1].id, run.seats[2].id)
        #expect(run.seats.compactMap(\.problem) == [])
        #expect(model.selectedSessions == [claude, codex, grok] && model.togetherShown?.id == run.id && run.place == .copies)
        #expect(model.records.filter { $0.together == run.id }.count == 3)
        // Claude Code makes its own copy, the others get theirs from Lanes, and nobody has the project itself.
        let copies = try [#require(run.seats[1].copy), #require(run.seats[2].copy)]
        #expect(Set(copies.map(\.root) + [run.seats[0].root!]).count == 3 && copies.allSatisfy { $0.project == home.project.path })
        try await wait("they all have the task") { pretend.links.count == 2 && pretend.links.allSatisfy { $0.heard == [MakerMessage("Add a discount code")] } && [codex, grok].allSatisfy { state(model, $0) == .working } }
        #expect(try link(pretend, run, 1).start.model == "small")
        try await wait("Claude is done", seconds: 20) { state(model, claude) == .done && model.together.results[claude]?.answer.end == .answered }
        let started = try JSONSerialization.jsonObject(with: Data(contentsOf: home.url.appendingPathComponent(".claude-accounts/work/started-with.json"))) as? [String] ?? []
        #expect(started.contains("--worktree") && started.contains((run.seats[0].root! as NSString).lastPathComponent) && started.contains("sonnet"))
        #expect(home.read("src/cart.ts") == nil && model.folder(of: claude)?.path == run.seats[0].root)
        #expect(model.together.results[claude]?.files.map(\.path) == ["src/cart.test.ts", "src/cart.ts"] && model.together.results[claude]?.answer.tests == .passed(14))

        try home.write("cart.ts", "export const total = 2\n", in: copies[0].root)
        try link(pretend, run, 1).say(.item(ChatItem(id: "a", body: .text("Codex did it."))), .ended(.done))
        try home.write("cart.ts", "export const total = 3\n", in: copies[1].root)
        try home.write("grok.ts", "export const own = true\n", in: copies[1].root)
        try link(pretend, run, 2).say(.item(ChatItem(id: "b", body: .text("Grok did it."))), .ended(.done))
        // One notification for all of them, not one for each.
        try await wait("the end is said") { model.together.told == [run.id] }
        #expect([claude, codex, grok].allSatisfy(model.endsTogether))
        try await wait("their results") { [codex, grok].allSatisfy { state(model, $0) == .done && model.together.results[$0]?.files.isEmpty == false } }
        #expect(model.together.results[grok]?.files.map(\.path) == ["cart.ts", "grok.ts"] && model.together.results[grok]?.answer.words == "Grok did it.")
        #expect(home.read("cart.ts") == "export const total = 1\n")

        // One is kept: its changes are in the project, and nothing is committed.
        await model.keep(codex)
        #expect(model.together.run(run.id)?.kept?.seat == codex && home.read("cart.ts") == "export const total = 2\n")
        #expect(try home.git(["log", "--oneline"]).split(separator: "\n").count == 1 && home.git(["status", "--porcelain"]).contains("cart.ts"))
        // Another one instead: the first goes out again.
        await model.keep(grok)
        #expect(model.together.run(run.id)?.kept?.seat == grok && home.read("cart.ts") == "export const total = 3\n" && home.read("grok.ts") != nil)
        let now = try #require(model.together.run(run.id))
        await model.undoKept(now)
        #expect(home.read("cart.ts") == "export const total = 1\n" && home.read("grok.ts") == nil && model.together.run(run.id)?.kept == nil)

        // The others' copies go only once it's said what goes with them.
        await model.keep(grok)
        let kept = try #require(model.together.run(run.id))
        await model.leave(kept.seats.filter { $0.id != grok }, of: kept)
        let leaving = try #require(model.together.leaving[run.id])
        #expect(leaving.copies.map(\.id) == [claude, codex] && leaving.copies.allSatisfy { !$0.losses.isEmpty } && FileManager.default.fileExists(atPath: copies[0].root))
        await model.remove(leaving, of: kept)
        #expect(model.together.trouble[run.id] == nil && model.together.leaving[run.id] == nil && model.together.said[run.id]?.hasPrefix("Removed 2 copies.") == true, "\(String(describing: model.together.trouble[run.id])) \(String(describing: model.together.leaving[run.id])) \(leaving) \(model.together.said[run.id] ?? "nothing said")")
        #expect(!FileManager.default.fileExists(atPath: copies[0].root) && !FileManager.default.fileExists(atPath: run.seats[0].root!) && FileManager.default.fileExists(atPath: copies[1].root))
        #expect(model.records.contains { $0.id == codex } && home.read("cart.ts") == "export const total = 3\n")
        // Its conversation can be read, and doesn't go on in the project itself.
        #expect(!model.openMaker(codex) && model.banner?.contains("was removed") == true)
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)
    }

    @Test func eachCanGoItsOwnWay() async throws {
        let home = try TestHome(), (model, pretend) = try await home.openWithMakers()
        try home.makeGitProject()
        pretend.holds = true
        let run = try await start(model, home, [AgentPick(maker: .codex, model: "big"), AgentPick(maker: .codex, model: "small"), AgentPick(maker: .grok), AgentPick(maker: .grok, model: "small")])
        let ids = run.seats.map(\.id)
        try await atWork(model, pretend, run)
        // The same agent twice goes by its models.
        #expect(run.seats.map { model.name(of: $0, in: run) } == ["Codex Big", "Codex Small", "Grok Big", "Grok Small"])
        // One asks, one hits its limit, one is stopped, and one signs out.
        try link(pretend, run, 0).say(.asks(MakerQuestion(id: "q", kind: .command, title: "Run this command?", detail: "npm test", options: [.init(id: "yes", name: "Allow", kind: .allowOnce)])))
        try link(pretend, run, 1).say(.ended(.limit("You've hit your usage limit.", resetsAt: nil)))
        model.interrupt(ids[2])
        try link(pretend, run, 3).say(.closed(problem: "Grok Build stopped."))
        try await wait("each says so") { state(model, ids[0]) == .asks("Needs permission") && state(model, ids[1]) == .failed("You've hit your usage limit.") && state(model, ids[2]) == .stopped && state(model, ids[3]) == .failed("Grok Build stopped.") }
        #expect(!model.isSettled(run))
        // Its clock stands still while it waits for the person.
        let waited = model.together.run(run.id)?.seats[0].took
        try await Task.sleep(nanoseconds: 300_000_000)
        #expect(model.together.run(run.id)?.seats[0].took == waited && model.together.run(run.id)?.seats[0].since == nil)
        // Nobody at work is brought in halfway.
        await model.keep(ids[0])
        #expect(model.together.run(run.id)?.kept == nil)
        model.answer(model.crew.sessions[ids[0]]!.asked[0], .option("yes"), in: ids[0])
        try await wait("it goes on") { state(model, ids[0]) == .working }
        try link(pretend, run, 0).say(.item(ChatItem(id: "a", body: .text("Done."))), .ended(.done))
        try await wait("all have ended") { model.isSettled(run) && state(model, ids[0]) == .done }
        // Nothing was changed, so there's nothing to keep, and the window says so.
        await model.keep(ids[0])
        #expect(model.together.trouble[run.id]?.problem == .cannot("Nothing was changed in this copy."))
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)
    }

    @Test func oneThatCouldntStartIsSaidAndCanTryAgain() async throws {
        let home = try TestHome(), (model, _) = try await home.openWithMakers()
        try home.makeGitProject()
        // Not on this Mac: its copy is made, and then there's nobody to work in it.
        let run = try await start(model, home, [AgentPick(maker: .codex), AgentPick(maker: .google)])
        let missing = run.seats[1]
        #expect(state(model, missing.id) == .failed(missing.problem!) && missing.problem?.contains("isn't on this Mac yet") == true && !missing.hasCopy && model.banner == nil)
        #expect(model.selectedSessions == [run.seats[0].id] && model.shown(seats: run).count == 2 && model.togetherShown?.id == run.id)
        try await wait("its copy is gone, and the other is done") { (try? home.git(["worktree", "list"]).split(separator: "\n").count) == 2 && state(model, run.seats[0].id) == .done && model.isSettled(run) }
        // It's here now.
        model.crew.statuses[.google] = MakerStatus(program: MakerProgram(maker: .google, path: "/usr/bin/true", environment: [:]), check: MakerCheck(signedIn: true))
        await model.startAgain(missing, of: try #require(model.together.run(run.id)))
        let again = try #require(model.together.run(run.id)?.seats[1])
        #expect(again.id != missing.id && again.problem == nil && again.copy != nil && model.selectedSessions == [run.seats[0].id, again.id])
        try await wait("it did it") { state(model, again.id) == .done }
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)
    }

    @Test func oneThatIsSignedOutGetsTheTaskOnceItHasSignedIn() async throws {
        let home = try TestHome(), (model, pretend) = try await home.openWithMakers()
        try home.makeGitProject()
        pretend.signedOut = true
        let run = try await start(model, home, [AgentPick(maker: .codex), AgentPick(maker: .grok)]), id = run.seats[0].id
        try await wait("it needs a sign-in") { state(model, id) == .signedOut }
        #expect(model.chat(id).draft == "Add a discount code" && !run.seats[0].hasBegun)
        pretend.signedOut = false
        await model.makerChanged(.codex)
        try await wait("it has the task") { state(model, id) == .done && pretend.links.last?.heard == [MakerMessage("Add a discount code")] }
        #expect(model.chat(id).draft.isEmpty)
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)
    }

    @Test func lanesQuitsInTheMiddleAndOpensAgain() async throws {
        let home = try TestHome(), (model, pretend) = try await home.openWithMakers()
        try home.makeGitProject()
        pretend.holds = true
        let run = try await start(model, home, [AgentPick(maker: .codex), AgentPick(maker: .grok)]), (first, second) = (run.seats[0].id, run.seats[1].id)
        try await atWork(model, pretend, run)
        try home.write("cart.ts", "export const total = 2\n", in: run.seats[0].copy!.root)
        try link(pretend, run, 0).say(.item(ChatItem(id: "a", body: .text("Done."))), .ended(.done))
        try await wait("one is done") { model.together.run(run.id)?.seats[0].end == .answered && state(model, first) == .done }
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)

        let (again, other) = try await home.openWithMakers()
        let back = try #require(again.together.run(run.id))
        #expect(back.task == "Add a discount code" && state(again, first) == .done && state(again, second) == .cut && again.isSettled(back))
        again.showTogether(run.id)
        #expect(again.selectedSessions == [first, second] && again.togetherShown?.id == run.id)
        await again.readSeat(first)
        #expect(again.together.results[first]?.files.map(\.path) == ["cart.ts"] && state(again, second) == .cut)
        // It carries on in its own thread and its own copy.
        again.carryOn(back.seats[1])
        try await wait("it carried on") { state(again, second) == .done }
        #expect(other.last.start.conversation == "thread-1" && other.last.start.folder == run.seats[1].copy?.folder && other.last.heard.first?.text.contains("Carry on from where you were") == true)
        await again.keep(first)
        #expect(home.read("cart.ts") == "export const total = 2\n")
        again.prepareToQuit()
        await again.finishQuitting(limit: 5)
    }

    @Test func theyKeepTheirOrderInTheList() async throws {
        let home = try TestHome(), (model, _) = try await home.openWithMakers(), at = Date(timeIntervalSince1970: 1_790_000_000)
        // The first of them has the last id, and all of them the same second, as they're saved.
        let ids = (0..<3).map { _ in UUID() }.sorted { $0.uuidString > $1.uuidString }, id = UUID(), makers: [Maker] = [.codex, .grok, .codex]
        model.together.add(TogetherRun(id: id, task: "Add a discount code", folder: home.project.path, place: .folder, made: at, seats: zip(ids, makers).map { TogetherRun.Seat(id: $0, pick: AgentPick(maker: $1)) }))
        for (one, maker) in zip(ids, makers) {
            var record = SessionRecord(id: one, accountId: try #require(maker.lane), name: "x", folder: home.project.path, conversationId: "", remoteControl: false, browserControl: false, createdAt: at, lastStartedAt: at, running: false)
            (record.maker, record.together) = (maker, id)
            model.addRecord(record)
        }
        #expect(model.sidebarGroups.map(\.ids) == [ids])
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)
    }

    @Test func whatDoesntFitIsSortedOutByItsAgent() async throws {
        let home = try TestHome(), (model, pretend) = try await home.openWithMakers()
        try home.makeGitProject()
        let run = try await start(model, home, [AgentPick(maker: .codex), AgentPick(maker: .grok)]), id = run.seats[0].id, copy = try #require(run.seats[0].copy)
        try await wait("done") { model.isSettled(run) && state(model, id) == .done }
        try home.write("cart.ts", "export const total = 2\n", in: copy.root)
        try home.write("cart.ts", "export const total = 9 // mine\n")
        await model.keep(id)
        guard case .inTheWay(let blocked)? = model.together.trouble[run.id]?.problem else { Issue.record("it went in"); return }
        #expect(blocked.map(\.path) == ["cart.ts"] && home.read("cart.ts") == "export const total = 9 // mine\n")
        await model.sortOut(blocked, run, id)
        // Written in its box, with the project's file, and not sent by itself.
        let chat = model.chat(id), said = pretend.links[0].heard.count
        #expect(chat.draft.contains("don't fit into the project") && chat.files.map(\.path) == [model.paths.togetherDirectory.path + "/\(run.id.uuidString)/project/cart.ts"] && model.filledPane == id && model.together.trouble[run.id] == nil)
        model.sendWritten(id)
        try home.write("cart.ts", "export const total = 11 // both\n", in: copy.root)
        try await wait("it answered") { pretend.links[0].heard.count == said + 1 && state(model, id) == .done }
        await model.keep(id)
        #expect(home.read("cart.ts") == "export const total = 11 // both\n" && model.together.run(run.id)?.kept?.seat == id && model.together.run(run.id)?.kept?.isBehind == false)
        // It only answered after that: there's nothing new to bring in.
        model.sendMessage("Is that right?", to: id)
        try await wait("it answered, and nothing more") { pretend.links[0].heard.count == said + 2 && state(model, id) == .done && model.together.run(run.id)?.kept?.isBehind == false }
        // Now it changes more, and that takes the place of what was there.
        try home.write("cart.ts", "export const total = 12\n", in: copy.root)
        await model.readSeat(id)
        #expect(model.together.run(run.id)?.kept?.isBehind == true)
        await model.keep(id)
        #expect(home.read("cart.ts") == "export const total = 12\n" && model.together.run(run.id)?.kept?.isBehind == false)
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)
    }

    /// The person works on what was brought in, and its agent goes on too.
    @Test func whatsNewComesOnTopOfWhatThePersonDidSince() async throws {
        let home = try TestHome(), (model, _) = try await home.openWithMakers()
        let start = (1...12).map { "line \($0)\n" }.joined()
        try home.write("cart.ts", start)
        for command in [["init", "-q", "-b", "main"], ["add", "-A"], ["commit", "-qm", "First"]] { try home.git(command) }
        let run = try await bothDone(model, home), (id, other) = (run.seats[0].id, run.seats[1].id), copy = try #require(run.seats[0].copy)
        func now() -> TogetherRun.Kept? { model.together.run(run.id)?.kept }
        try home.write("cart.ts", start.replacingOccurrences(of: "line 2\n", with: "two\n"), in: copy.root)
        try home.write("cart.ts", start.replacingOccurrences(of: "line 2\n", with: "Grok's\n"), in: run.seats[1].copy!.root)
        await model.keep(id)
        #expect(home.read("cart.ts")?.contains("two\n") == true && now()?.earlier == nil)
        let mine = home.read("cart.ts")!.replacingOccurrences(of: "line 11\n", with: "mine\n")
        try home.write("cart.ts", mine)
        model.sendMessage("One more thing", to: id)
        try await wait("it went on") { now()?.isBehind == true && model.isSettled(run) }
        try home.write("cart.ts", home.read("cart.ts", in: copy.root)!.replacingOccurrences(of: "line 6\n", with: "six\n"), in: copy.root)
        // It used to say its changes couldn't be taken out any more, and there was no way to bring in the rest.
        await model.keep(id)
        #expect(home.read("cart.ts") == mine.replacingOccurrences(of: "line 6\n", with: "six\n") && model.together.trouble[run.id] == nil)
        #expect(now()?.what.joined == ["cart.ts"] && now()?.earlier?.count == 1 && now()?.isBehind == false)
        // The other one's can't take its place now: the person's own line would go. Nothing changes.
        await model.keep(other)
        #expect(home.read("cart.ts")?.contains("mine\n") == true && home.read("cart.ts")?.contains("six\n") == true && now()?.seat == id && now()?.earlier?.count == 1)
        #expect(model.together.trouble[run.id]?.undoing == true && model.together.trouble[run.id]?.seat == id)
        // One step back at a time, and it's still known after Lanes was closed.
        model.prepareToQuit()
        await model.finishQuitting(limit: 3)
        let (again, _) = try await home.openWithMakers()
        await again.undoKept(try #require(again.together.run(run.id)))
        #expect(home.read("cart.ts") == mine && again.together.run(run.id)?.kept?.earlier == nil && again.together.run(run.id)?.kept?.isBehind == true)
        #expect(again.together.said[run.id]?.contains("What was brought in before them is still there") == true)
        // That one has the person's line on top: it stays, and they hear why.
        await again.undoKept(try #require(again.together.run(run.id)))
        #expect(home.read("cart.ts") == mine && again.together.trouble[run.id]?.undoing == true)
        try home.write("cart.ts", start.replacingOccurrences(of: "line 2\n", with: "two\n"))
        await again.undoKept(try #require(again.together.run(run.id)))
        #expect(home.read("cart.ts") == start && again.together.run(run.id)?.kept == nil)
        again.prepareToQuit()
    }

    private func bothDone(_ model: AppModel, _ home: TestHome) async throws -> TogetherRun {
        let run = try await start(model, home, [AgentPick(maker: .codex), AgentPick(maker: .grok)])
        try await wait("done") { run.seats.allSatisfy { state(model, $0.id) == .done } }
        return run
    }

    /// The words that ask its agent to sort it out only wait in the box, until the person sends them.
    @Test func whatItsAgentWasntAskedToJoinIsStillInTheWay() async throws {
        let home = try TestHome(), (model, _) = try await home.openWithMakers()
        try home.makeGitProject()
        let run = try await bothDone(model, home), id = run.seats[0].id, copy = try #require(run.seats[0].copy)
        try home.write("cart.ts", "agent\n", in: copy.root)
        try home.write("cart.ts", "mine, in no commit\n")
        await model.keep(id)
        guard case .inTheWay(let blocked)? = model.together.trouble[run.id]?.problem else { Issue.record("it went in"); return }
        await model.sortOut(blocked, run, id)
        // The person thinks better of it, and says something else.
        (model.chat(id).draft, model.chat(id).files) = ("Call it a basket", [])
        model.sendWritten(id)
        try await wait("it answered") { model.chat(id).draft.isEmpty && state(model, id) == .done && model.crew.sessions[id]?.chat.items.count == 4 }
        try home.write("cart.ts", "agent's basket\n", in: copy.root)
        await model.keep(id)
        // That took the person's version away.
        #expect(home.read("cart.ts") == "mine, in no commit\n" && model.together.run(run.id)?.kept == nil)
        guard case .inTheWay(let still)? = model.together.trouble[run.id]?.problem else { Issue.record("it went in"); return }
        await model.sortOut(still, try #require(model.together.run(run.id)), id)
        model.sendWritten(id)
        try home.write("cart.ts", "agent's basket, and mine\n", in: copy.root)
        try await wait("it answered that") { model.crew.sessions[id]?.chat.items.count == 6 && state(model, id) == .done }
        await model.keep(id)
        #expect(home.read("cart.ts") == "agent's basket, and mine\n" && model.together.run(run.id)?.kept?.what.joined == ["cart.ts"])
        await model.undoKept(try #require(model.together.run(run.id)))
        #expect(home.read("cart.ts") == "mine, in no commit\n")
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)
    }

    /// Lanes fell over after a result went in, or came out, and before that was written down.
    @Test func whatWasBroughtInIsFoundAfterACrash() async throws {
        let home = try TestHome(), (model, _) = try await home.openWithMakers()
        try home.makeGitProject()
        let run = try await bothDone(model, home), id = run.seats[0].id, copy = try #require(run.seats[0].copy)
        try home.write("cart.ts", "export const total = 2\n", in: copy.root)
        let before = try Data(contentsOf: home.paths.togetherFile)
        await model.keep(id)
        model.prepareToQuit()
        await model.finishQuitting(limit: 3)
        try before.write(to: home.paths.togetherFile)
        let (again, _) = try await home.openWithMakers()
        try await wait("it's known again") { again.together.run(run.id)?.kept?.seat == id }
        await again.undoKept(try #require(again.together.run(run.id)))
        #expect(home.read("cart.ts") == "export const total = 1\n" && again.together.run(run.id)?.kept == nil)

        // Taken out, and the list still says it's in.
        await again.keep(id)
        let kept = try #require(again.together.run(run.id)?.kept)
        try await ProjectCopy.undo(kept.what, environment: again.makerEnvironment)
        #expect(!kept.what.canUndo && home.read("cart.ts") == "export const total = 1\n")
        await again.keep(id)
        #expect(home.read("cart.ts") == "export const total = 2\n" && again.together.trouble[run.id] == nil)
        again.prepareToQuit()
        await again.finishQuitting(limit: 3)
    }

    @Test func oneTakesTheBestOfEach() async throws {
        let home = try TestHome(), (model, _) = try await home.openWithMakers()
        try home.makeGitProject()
        let run = try await start(model, home, [AgentPick(maker: .codex), AgentPick(maker: .grok)])
        try await wait("done") { run.seats.allSatisfy { state(model, $0.id) == .done } }
        try home.write("cart.ts", "export const total = 2\n", in: run.seats[1].copy!.root)
        await model.mix(run, into: run.seats[0].id)
        let chat = model.chat(run.seats[0].id)
        #expect(chat.draft.contains("Grok") && chat.draft.contains("take the best of each") && chat.files.map(\.lastPathComponent) == ["Grok.md"])
        #expect(try String(contentsOf: chat.files[0], encoding: .utf8).contains("+export const total = 2"))
        #expect(model.crew.sessions[run.seats[0].id]?.state == .ready)
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)
    }

    @Test func withoutGitTheyShareTheFolderOrOnlyAnswer() async throws {
        let home = try TestHome(), (model, pretend) = try await home.openWithMakers()
        let account = try await home.account(in: model)
        let shared = try await start(model, home, [AgentPick(maker: .codex), AgentPick(maker: .grok)], copy: nil)
        #expect(shared.place == .folder && shared.seats.allSatisfy { !$0.hasCopy } && pretend.links.allSatisfy { $0.start.folder == home.project.path && !$0.start.onlyLooks })
        let answers = try await start(model, home, [AgentPick(maker: .codex, mode: "auto"), AgentPick(maker: .claude, account: account)], "Which way is best?", copy: nil, answers: true)
        #expect(answers.place == .answers && pretend.last.start.onlyLooks)
        try await wait("Claude has started") { FileManager.default.fileExists(atPath: home.url.appendingPathComponent(".claude-accounts/work/started-with.json").path) }
        let started = try JSONSerialization.jsonObject(with: Data(contentsOf: home.url.appendingPathComponent(".claude-accounts/work/started-with.json"))) as? [String] ?? []
        #expect(started.contains("--tools") && !started.contains("plan") && !started.contains("--worktree") && model.record(answers.seats[1].id)?.onlyLooks == true)
        // A project without a commit has nothing to copy: the reason is said, and nothing starts.
        let count = model.records.count
        try home.git(["init", "-q"])
        #expect(await model.startTogether(StartOrder(folder: home.project, picks: [AgentPick(maker: .codex), AgentPick(maker: .grok)], text: "x", copy: .head)) == false)
        #expect(model.records.count == count && model.banner?.contains("no commits yet") == true && model.together.preparing == nil)
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)
    }

    @Test func whoWorkedInAFolderLastIsOfferedAgain() async throws {
        let home = try TestHome(), (model, pretend) = try await home.openWithMakers()
        let account = try await home.account(in: model), other = home.url.appendingPathComponent("projects/other", isDirectory: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        #expect(model.usualPick(in: home.project) == AgentPick(maker: .claude, account: account))
        var went: Bool?
        model.start(StartOrder(folder: home.project, picks: [AgentPick(maker: .codex, model: "small", effort: "high", mode: "plan")], text: "Hello")) { went = $0 }
        #expect(went == true && pretend.last.start.model == "small" && pretend.last.start.effort == "high" && pretend.last.start.mode == "plan")
        #expect(model.usualPick(in: home.project) == AgentPick(maker: .codex, model: "small", effort: "high") && model.usualPick(in: other).maker == .claude)
        #expect(model.startFolders(limit: 5).map(\.path) == [home.project.path])
        try home.makeGitProject()
        let run = try await start(model, home, [AgentPick(maker: .codex), AgentPick(maker: .grok)])
        // Several stay something to ask for, and an agent's own copy isn't a folder to start in.
        #expect(model.usualPick(in: home.project).maker == .codex && model.lastSeveral(in: home.project)?.map(\.maker) == [.codex, .grok])
        #expect(model.startFolders(limit: 5).map(\.path) == [home.project.path] && run.seats[0].copy != nil)
        // Who a project gives a piece of work to isn't who the person starts with there.
        let project = LanesProject(name: "Shop", folders: [other.path], worker: .init(maker: .grok))
        #expect(model.addProject(project) && model.newChat(in: project.id, message: "Look it over", beside: false) != nil && model.usualPick(in: other).maker == .claude)
        // Signed out since: Claude it is.
        model.crew.statuses[.codex]?.check.signedIn = false
        #expect(model.usualPick(in: home.project).maker == .claude && model.lastSeveral(in: home.project) == nil)
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)
    }
}
