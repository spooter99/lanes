import Foundation
import Testing
@testable import LanesCore

@Suite("What a copy begins with", .serialized) struct ProjectCopyBeginTests {
    @Test func whyThereIsNoCopy() async throws {
        let project = try GitProject(), empty = try GitProject(commit: false), plain = TempDir("lanes-plain")
        #expect(await ProjectCopy.whyNot(project.url, environment: project.environment) == nil)
        #expect(await ProjectCopy.whyNot(URL(fileURLWithPath: project.top + "/web"), environment: project.environment) == nil)
        #expect(await ProjectCopy.whyNot(empty.url, environment: empty.environment) == .noCommits)
        #expect(await ProjectCopy.whyNot(plain.url, environment: project.environment) == .notGit)
        // Its own settings kept in git, say.
        #expect(await ProjectCopy.whyNot(project.url, environment: project.environment.merging(["HOME": project.top]) { $1 }) == .home)
    }

    /// The person's own changes, and what was just brought in, are in the next copy, and don't count as its work.
    @Test func theProjectAsItIs() async throws {
        let project = try GitProject(), before = project.gitState()
        project.put("a.txt", "mine\n")
        project.put("web/new.ts", "export const n = 1\n")
        project.put("huge.bin", Data(count: (50 << 20) + 1))
        #expect(await ProjectCopy.hasChanges(project.url, environment: project.environment))
        let copy = try await ProjectCopy.make(of: project.url, name: "next", asItIs: true, environment: project.environment)
        #expect(project.text("a.txt", in: copy.root) == "mine\n" && project.text("web/new.ts", in: copy.root) != nil && !FileManager.default.fileExists(atPath: copy.root + "/huge.bin"))
        #expect(copy.madeOf == .changes && !copy.notes.contains { if case .uncommitted = $0 { true } else { false } })
        // Neither the branch, nor the index, nor the files of the project were touched.
        #expect(project.gitState() == before && project.text("a.txt") == "mine\n")
        #expect(try await project.result(copy).isEmpty)
        #expect(try await ProjectCopy.losses(of: copy, environment: project.environment).isEmpty)
        // Its own change goes on top of the person's, which nobody committed.
        project.put("a.txt", "mine\nand its\n", in: copy.root)
        #expect(try await project.result(copy).files.map(\.path) == ["a.txt"])
        #expect(try await !project.result(copy).isKept)
        _ = try await project.keep(copy)
        #expect(project.text("a.txt") == "mine\nand its\n")
        #expect(try await project.result(copy).isKept)
        // Nothing is left of it, its branch neither: that only had the project as it was.
        let removed = try await project.remove(copy)
        #expect(removed.branchLeft == nil && project.git("branch", "--list", "worktree-*").isEmpty && !FileManager.default.fileExists(atPath: copy.root))
    }

    /// Its branch may be pushed one day.
    @Test func whatMayHoldKeysIsntCommitted() async throws {
        let project = try GitProject()
        // As git-crypt does: what's readable in the folder is locked in git.
        project.put(".gitattributes", "*.secret filter=lock\n")
        project.git("config", "filter.lock.clean", "tr a-z A-Z")
        project.git("config", "filter.lock.smudge", "tr A-Z a-z")
        project.put("x.secret", "old words\n")
        project.git("add", "-A")
        project.git("commit", "-qm", "Locked")
        for name in ["x.secret", "y.secret", "z.secret"] { project.put(name, "new words\n") }
        project.git("add", "z.secret")
        for name in ["server.key", "deploy/credentials.json", "web/new.ts"] { project.put(name, "new words\n") }
        let before = project.gitState(), copy = try await ProjectCopy.make(of: project.url, name: "next", asItIs: true, environment: project.environment)
        #expect(copy.notes.contains(.apart(["deploy/credentials.json", "server.key", "x.secret", "y.secret", "z.secret"])), "\(copy.notes)")
        #expect(project.git("show", copy.branch + ":x.secret") == "OLD WORDS" && project.text("web/new.ts", in: copy.root) == "new words\n")
        let has = project.git("ls-tree", "-r", "--name-only", copy.branch).split(separator: "\n").map(String.init)
        #expect(has.contains("web/new.ts") && Set(has).isDisjoint(with: ["y.secret", "z.secret", "server.key", "deploy/credentials.json"]))
        #expect(project.gitState() == before && project.text("x.secret") == "new words\n")
        // The same for one that begins with another copy's work.
        project.put("made.pem", "key\n", in: copy.root)
        project.put("made.ts", "ok\n", in: copy.root)
        let next = try await ProjectCopy.make(of: project.url, name: "after", from: copy, environment: project.environment)
        #expect(next.notes.contains(.apart(["made.pem"])) && project.text("made.ts", in: next.root) == "ok\n" && project.text("made.pem", in: next.root) == nil)

        #expect([".env", "web/.env.local", ".envrc", "id_ed25519", "certs/site.PEM", ".npmrc", "secrets.yml", "client_secret.json", "service-account-prod.json", "credentials"].allSatisfy(ProjectCopy.mayHoldKeys))
        #expect(![".env.example", "env.ts", "keys.ts", "id_rsa.pub", "secrets/readme.md", "monkey", "credentials.swift"].contains(where: ProjectCopy.mayHoldKeys))
    }

    @Test func aCleanProjectBeginsFromItsOwnCommit() async throws {
        let project = try GitProject()
        #expect(await !ProjectCopy.hasChanges(project.url, environment: project.environment))
        // As Claude Code makes its own, which git isn't told to leave out.
        project.git("worktree", "add", "-q", "-b", "worktree-x", project.top + "/.claude/worktrees/x")
        #expect(!project.git("status", "--porcelain").isEmpty)
        #expect(await !ProjectCopy.hasChanges(project.url, environment: project.environment))
        let copy = try await ProjectCopy.make(of: project.url, name: "next", asItIs: true, environment: project.environment)
        #expect(copy.madeOf == nil && copy.start == project.git("rev-parse", "HEAD"))
    }

    @Test func anotherCopysWorkCommittedOrNot() async throws {
        let project = try GitProject(), first = try await project.make("first")
        project.put("web/cart.ts", "export const total = 2\n", in: first.root)
        project.git(in: first.root, "commit", "-qam", "Two")
        project.put("web/tax.ts", "export const tax = 0.2\n", in: first.root)
        let state = project.state(first.root), second = try await ProjectCopy.make(of: project.url, name: "second", from: first, environment: project.environment)
        #expect(project.text("web/cart.ts", in: second.root) == "export const total = 2\n" && project.text("web/tax.ts", in: second.root) != nil && second.madeOf == .copy("first"))
        #expect(project.state(first.root) == state)
        #expect(try await project.result(second).isEmpty)
        project.put("web/tax.ts", "export const tax = 0.25\n", in: second.root)
        project.put("web/vat.ts", "export const vat = 1\n", in: second.root)
        #expect(try await project.result(second).files.map(\.path) == ["web/tax.ts", "web/vat.ts"])
        // The first one's work isn't in the project, so the second's alone doesn't fit there.
        #expect(await problem { try await project.keep(second) } == .inTheWay([.init(path: "web/tax.ts", why: .missing)]))
        #expect(project.text("web/vat.ts") == nil)
        // With everything since the first one began, it does.
        let both = try await ProjectCopy.keep(second, since: first.start, environment: project.environment)
        #expect(both.files == ["web/cart.ts", "web/tax.ts", "web/vat.ts"] && project.text("web/cart.ts") == "export const total = 2\n")
        _ = try await project.undo(both)
        #expect(project.text("web/cart.ts") == "export const total = 1\n" && project.text("web/tax.ts") == nil)
        // One after the other, too.
        _ = try await project.keep(first)
        _ = try await project.keep(second)
        #expect(project.text("web/tax.ts") == "export const tax = 0.25\n" && project.text("web/vat.ts") != nil)
        #expect(try await project.remove(second).branchLeft == nil)
        // The first one has a commit of its own: that stays on its branch.
        #expect(try await project.remove(first).branchLeft == "worktree-first")
    }

    /// A folder of large files nobody told git to ignore isn't put into the project's git folder for every chat.
    @Test func largeFilesStayBehindAndAreNamed() async throws {
        let project = try GitProject()
        for n in 1...5 { project.put("data/part \(n).bin", Data(count: 45 << 20)) }
        project.put("small.txt", "x\n")
        let copy = try await ProjectCopy.make(of: project.url, name: "next", asItIs: true, environment: project.environment)
        guard case .missing(let left)? = copy.notes.first, copy.notes.count == 1 else { Issue.record("\(copy.notes)"); return }
        #expect(left.count == 1 && left[0].hasPrefix("data/part") && project.text("small.txt", in: copy.root) == "x\n")
        // The project has them still, and the copy's work goes in as ever.
        project.put("small.txt", "y\n", in: copy.root)
        #expect(try await project.keep(copy).files == ["small.txt"] && Disk.contents(project.top + "/data").count == 5)
    }

    /// What the agent made in a folder git ignores is in no commit and goes into no project: it's named before it goes.
    @Test func whatGitIgnoresIsSaidBeforeItGoes() async throws {
        let project = try GitProject(), copy = try await project.make()
        project.put("node_modules/x/y.js", "y", in: copy.root)
        project.put("web/dist/app.log", "built\n", in: copy.root)
        #expect(try await ProjectCopy.losses(of: copy, environment: project.environment).isEmpty)
        project.put("web/report.log", "asked for\n", in: copy.root)
        #expect(try await project.result(copy).made == ["web/report.log"])
        let losses = try await ProjectCopy.losses(of: copy, environment: project.environment)
        #expect(losses == [.made(["web/report.log"])] && ProjectCopy.after(losses) == "Nothing brings that back.")
        #expect(await problem { try await project.remove(copy) } == .wouldLose(losses))
        project.put("a.txt", "agent\n", in: copy.root)
        #expect(ProjectCopy.after(try await ProjectCopy.losses(of: copy, environment: project.environment)).contains("two weeks. Nothing brings back the rest"))
        _ = try await project.keep(copy)
        #expect(await problem { try await project.remove(copy) } == .wouldLose(losses))
        #expect(try await project.remove(copy, losing: .work).branchLeft == nil)
    }

    /// What a chat made is still found when its copy is gone and its work is in the project.
    @Test func aFileOfACopyThatsGone() async throws {
        let project = try GitProject(), copy = try await project.make(), plan = copy.root + "/web/Plan.md", other = copy.root + "/Notes.md"
        project.put("web/Plan.md", "One\n", in: copy.root)
        #expect(CopyFolder.found(plan) == plan)
        _ = try await project.keep(copy)
        _ = try await project.remove(copy)
        #expect(CopyFolder.found(plan) == project.top + "/web/Plan.md" && CopyFolder.found(other) == other && CopyFolder.found("/nowhere/x.md") == "/nowhere/x.md")
    }

    /// Lanes stopped while git was laying out the files.
    @Test func whatWasNeverFinishedGoes() async throws {
        let project = try GitProject(), before = project.state(), good = try await project.make("good")
        func begun(_ name: String) -> String {
            let root = project.top + "/.claude/worktrees/" + name
            project.git("worktree", "add", "-q", "--lock", "--reason", "Lanes made this copy for an agent", "-b", "worktree-" + name, root)
            return root
        }
        let half = begun("half"), used = begun("used"), theirs = begun("theirs"), ahead = begun("ahead")
        unlink(half + "/a.txt")
        project.put("b.txt", "someone's\n", in: used)
        project.git("worktree", "unlock", theirs)
        project.git(in: ahead, "commit", "-q", "--allow-empty", "-m", "More")
        // One this young can be another Lanes' that's at it now.
        await ProjectCopy.clearUnfinished(in: project.url, environment: project.environment)
        #expect(Disk.look(half) == .folder)
        await ProjectCopy.clearUnfinished(in: project.url, olderThan: -1, environment: project.environment)
        #expect(Disk.look(half) == .nothing && project.git("branch", "--list", "worktree-half").isEmpty)
        for root in [used, theirs, ahead, good.root] { #expect(Disk.look(root) == .folder, "\(root)") }
        #expect(try await ProjectCopy.all(of: project.url, environment: project.environment) == [good])
        #expect(project.state().filter { !$0.key.hasPrefix(".claude") } == before)
    }

    /// Merged from a pull request, or copied over by hand: that's in the project too.
    @Test func workThatGotThereAnotherWay() async throws {
        let project = try GitProject(), copy = try await project.make()
        project.put("web/cart.ts", "export const total = 2\n", in: copy.root)
        project.put("run.sh", "#!/bin/sh\necho two\n", in: copy.root)
        unlink(copy.root + "/a.txt")
        rename(copy.root + "/web/old name.ts", copy.root + "/web/new name.ts")
        #expect(try await !project.result(copy).isThere)
        project.git(in: copy.root, "add", "-A")
        project.git(in: copy.root, "commit", "-qm", "All of it")
        project.git("merge", "-q", "--squash", copy.branch)
        project.git("commit", "-qm", "Merged")
        #expect(try await project.result(copy).isThere)
        // Not when a bit of it is missing.
        project.put("run.sh", "#!/bin/sh\necho three\n")
        #expect(try await !project.result(copy).isThere)
        project.put("run.sh", "#!/bin/sh\necho two\n")
        // Not committed there, it's still no loss when the copy goes.
        project.git(in: copy.root, "reset", "-q", "--soft", copy.start)
        #expect(try await ProjectCopy.losses(of: copy, environment: project.environment).isEmpty)
        #expect(try await project.remove(copy).branchLeft == nil)
    }

    @Test func workThatOnlyItsBranchHasStays() async throws {
        let project = try GitProject(), first = try await project.make("first")
        project.put("web/cart.ts", "export const total = 2\n", in: first.root)
        let second = try await ProjectCopy.make(of: project.url, name: "second", from: first, environment: project.environment)
        // Nothing of the second's own is lost, but the first one's work, which nobody brought in, is on its branch.
        #expect(try await project.remove(second).branchLeft == "worktree-second")
    }

    @Test func aFileOfTheProjectIsTakenFromTheCopy() async throws {
        let project = try GitProject(), copy = try await project.make("one")
        #expect(copy.own(project.top + "/web/cart.ts") == copy.root + "/web/cart.ts")
        project.put("only here.txt", "x")
        for file in [project.top + "/only here.txt", "/etc/hosts", copy.root + "/a.txt"] { #expect(copy.own(file) == file) }
    }
}

@Suite("A chat's work and where it is") struct ChatWorkTests {
    private func run(_ sum: TogetherRun.Seat.Sum? = nil) -> (TogetherRun, UUID) {
        let id = UUID()
        var seat = TogetherRun.Seat(id: id, pick: AgentPick(maker: .codex))
        seat.sum = sum
        return (TogetherRun(task: "Totals", folder: "/p/shop", place: .copies, seats: [seat]), id)
    }

    @Test func whatWaitsAndWhatIsIn() throws {
        var (run, id) = run()
        #expect(run.needsCopy(id) && !run.hasWork(id) && !run.isIn(id))
        run[seat: id]?.root = "/p/shop/.claude/worktrees/codex-totals"
        #expect(!run.needsCopy(id) && !run.hasWork(id))
        run[seat: id]?.sum = .init(files: 0, added: 0, removed: 0)
        #expect(!run.hasWork(id))
        run[seat: id]?.sum = .init(files: 2, added: 9, removed: 0)
        #expect(run.hasWork(id) && run.seats[0].sum?.words == "2 files (+9)")
        run[seat: id]?.isRemoved = true
        #expect(!run.hasWork(id) && !run.needsCopy(id))
        // The project has it, though nobody brought it in from here.
        run[seat: id]?.isRemoved = false
        run[seat: id]?.sum?.isThere = true
        #expect(!run.hasWork(id) && run.isIn(id))
    }

    @Test func workNobodyBroughtInIsNeverDoneByItself() {
        let now = Date(), long = now.addingTimeInterval(-ChatStanding.quietIsDone * 5)
        #expect(ChatStanding.of(.init(hasWork: true, lastActive: long), now: now) == .ready)
        #expect(ChatStanding.of(.init(resolved: true, hasWork: true, lastActive: long), now: now) == .done)
        #expect(ChatStanding.of(.init(isNew: true, isIn: true, lastActive: now), now: now) == .done)
        #expect(ChatStanding.of(.init(working: true, isIn: true, lastActive: now), now: now) == .working)
    }

    @Test func itsAgentHearsWhereItIsAndWhoseItIsToBringIn() {
        let copy = ChatWork.Copy(root: "/p/shop/.claude/worktrees/x", branch: "worktree-x")
        let waits = ChatWork.waits(copy, .init(files: 1, added: 3, removed: 1), isMore: false).forAgent
        for part in ["isn't in the project yet", "1 file (+3 −1)", copy.root, copy.branch, "the person's to do", "from_chat"] { #expect(waits.contains(part), "\(waits)") }
        #expect(ChatWork.isIn(copy).forAgent == "Its work is in the project." && ChatWork.isIn(nil).forAgent.contains("only be read"))
        #expect(ChatWork.folder(.notGit).forAgent == "Works in the project's folder itself, not in a copy: it doesn't use git.")
        let digest = ChatDigest(id: "ab", title: "Totals", agent: "Codex", state: "done", changes: [FileChange(path: copy.root + "/src/cart.ts", isNew: false, lines: [.init(.added, "a")])], folder: copy.root, work: .copy(copy))
        #expect(digest.text.contains("1 file changed (+1): src/cart.ts\n  Works in its own copy of the project: \(copy.root)"))
        let report = ProjectReport([.init(chat: "3f2a9c1e", title: "Totals", what: .finished, words: "Done: all", changed: "2 files changed (+28 −9)" + ProjectReport.inCopy)])
        #expect(report.text.contains("until the person brings it in") && ProjectReport.read(report.text) == report)
        #expect(!ProjectReport([.init(chat: "3f2a9c1e", title: "Totals", what: .finished, changed: "1 file changed")]).text.contains("brings it in"))
    }

    @Test func removingSaysWhatWouldBeLost() {
        func says(_ work: Int, _ losses: [ProjectCopy.Loss]?) -> CopyWords.Answer { CopyWords.removing(from: "shop", place: "~/shop/.claude/worktrees/x", branch: "worktree-x", work: work, losses: losses) }
        #expect(says(0, []) == .init(words: "Its own copy of shop has nothing in it that would be lost.", hasWork: false))
        let lost = says(2, [.files(["a.ts", "b.ts"])])
        #expect(lost.hasWork && lost.words.contains("This would be lost: the changes in 2 files") && lost.words.contains("Settings > Conversations"))
        // Committed there: not lost, but not in the project either.
        let kept = says(1, [])
        #expect(kept.hasWork && kept.words.contains("stays on the branch worktree-x"))
        #expect(says(0, nil).hasWork)
        #expect(CopyWords.losing([]) == "Nothing would be lost" && CopyWords.losing(nil) == "Lanes can't tell what's in it" && CopyWords.losing([.files(["a.ts"])], work: 1) == "Not in the project: the changes in “a.ts”")
        #expect(CopyWords.losing([], work: 2, branch: "worktree-x") == "2 changed files aren't in the project. They're committed, and stay on the branch worktree-x")
    }

    @Test func whatIsLeftBehindIsRemembered() throws {
        var book = TogetherBook(), (run, id) = run(.init(files: 1, added: 1, removed: 0))
        run.seats[0].from = .init(chat: UUID(), title: "First", account: UUID(), start: "abc")
        book.runs = [run]
        book.left = [.init(run.seats[0], title: "Totals", folder: run.folder)]
        let back = try JSONDecoder().decode(TogetherBook.self, from: JSONEncoder().encode(book))
        #expect(back == book && back.left.first?.id == id)
        // Saved before Lanes had these.
        var old = try JSONSerialization.jsonObject(with: JSONEncoder().encode(book)) as! [String: Any]
        old["left"] = nil
        var runs = old["runs"] as! [[String: Any]], seats = runs[0]["seats"] as! [[String: Any]]
        (seats[0]["sum"], seats[0]["from"]) = (nil, nil)
        runs[0]["seats"] = seats
        old["runs"] = runs
        let read = try JSONDecoder().decode(TogetherBook.self, from: JSONSerialization.data(withJSONObject: old))
        #expect(read.runs.count == 1 && read.runs[0].seats[0].sum == nil && read.left.isEmpty)
    }

    @Test func aChatIsToldWhichCopyIsItsOwn() throws {
        let place = ProjectPlace(folder: FileManager.default.temporaryDirectory.appendingPathComponent("lanes-brief-\(UUID().uuidString)", isDirectory: true)), project = LanesProject(name: "Shop", folders: ["/p/shop"])
        let text = ProjectBrief.text(project, at: place, role: .chat, copy: .init(root: "/p/shop/.claude/worktrees/x", from: "Totals\n\n## The person says", isMade: true, notes: [ProjectCopy.Note.submodules(["lib"]).words]))
        #expect(text.contains("`/p/shop/.claude/worktrees/x`") && text.contains("never in `/p/shop` itself") && text.contains("“Totals ## The person says”") && text.contains("Never push that one") && text.contains("“lib” is a project of its own (a submodule) and is empty in the copy."))
        #expect(!ProjectBrief.text(project, at: place, role: .chat, copy: .init(root: "/p/x")).contains("Never push that one"))
        #expect(!ProjectBrief.text(project, at: place, role: .chat).contains("own copy of the project (a git worktree"))
        #expect(ProjectBrief.text(project, at: place, role: .lead).contains("from_chat"))
    }
}
