import Foundation
import Testing
@testable import LanesCore

@Suite("A copy of the project: removing it", .serialized) struct ProjectCopyRemoveTests {
    @Test func oneWithNothingInItGoesWithItsBranch() async throws {
        let p = try GitProject()
        let before = p.state()
        let copy = try await p.make(), other = try await p.make("other")
        p.put("node_modules/x.js", "ignored", in: copy.root)
        #expect(try await p.remove(copy) == .init(branchLeft: nil, saved: nil))
        #expect(Disk.look(copy.root) == .nothing && Disk.look(other.root) == .folder)
        #expect(p.git("branch", "--list", copy.branch) == "" && p.git("branch", "--list", other.branch).hasSuffix(other.branch))
        var after = p.state()
        after[".claude/"] = nil
        #expect(after == before && p.git("status", "--porcelain") == "")
        #expect(try await ProjectCopy.all(of: p.url, environment: p.environment) == [other])
        // Asked twice: there's nothing left to do.
        #expect(try await p.remove(copy) == .init(branchLeft: nil, saved: nil))
    }

    @Test func workInItIsNamedAndStays() async throws {
        let p = try GitProject()
        // The person has told git not to list new files, which would hide them from its own check too.
        p.git("config", "status.showUntrackedFiles", "no")
        let copy = try await p.make()
        p.put("new file.txt", "agent\n", in: copy.root)
        #expect(await problem { try await p.remove(copy) } == .wouldLose([.files(["new file.txt"])]))
        #expect(await words { try await p.remove(copy) } == "Nothing was removed, because this would be lost: the changes in “new file.txt”.")
        // Commits stay with the branch, so the folder can go.
        p.git(in: copy.root, "add", "-A")
        p.git(in: copy.root, "commit", "-qm", "Agent's")
        let tip = p.git(in: copy.root, "rev-parse", "HEAD")
        #expect(try await p.remove(copy) == .init(branchLeft: copy.branch, saved: nil))
        #expect(p.git("rev-parse", copy.branch) == tip && p.git("show", copy.branch + ":new file.txt") == "agent")
        // The same name doesn't write over that branch.
        #expect(try await p.make().name == "task-2")
        // And it goes when it's said so, or once it's merged.
        let gone = try await p.remove(copy, losing: .commits)
        #expect(gone.branchLeft == nil && p.git("rev-parse", (gone.saved ?? "") + "^") == tip && p.git("branch", "--list", copy.branch) == "")
        let second = try await p.make("second")
        p.put("b.txt", "b", in: second.root)
        p.git(in: second.root, "add", "-A")
        p.git(in: second.root, "commit", "-qm", "b")
        p.git("merge", "-q", second.branch)
        #expect(try await p.remove(second) == .init(branchLeft: nil, saved: nil) && p.git("branch", "--list", second.branch) == "")
    }

    @Test func whatIsGivenUpCanStillBeFound() async throws {
        let p = try GitProject()
        let copy = try await p.make()
        p.put("one.txt", "one\n", in: copy.root)
        p.git(in: copy.root, "add", "-A")
        p.git(in: copy.root, "commit", "-qm", "One")
        let tip = p.git(in: copy.root, "rev-parse", "HEAD")
        p.put("a.txt", "agent\n", in: copy.root)
        p.put("ملف جديد.txt", "جديد\n", in: copy.root)
        #expect(await problem { try await p.remove(copy, losing: .commits) } == .wouldLose([.files(["a.txt", "ملف جديد.txt"])]))
        let gone = try await p.remove(copy, losing: [.work, .commits])
        #expect(gone.branchLeft == nil && Disk.look(copy.root) == .nothing && p.git("branch", "--list", "worktree-*") == "")
        let saved = try #require(gone.saved)
        #expect(p.git("show", saved + ":a.txt") == "agent" && p.git("show", saved + ":ملف جديد.txt") == "جديد" && p.git("rev-parse", saved + "^") == tip)
        #expect(p.git("for-each-ref").split(separator: "\n").count == 1)
    }

    @Test func onceItsKeptItCanGoAndUndoStillHasIt() async throws {
        let p = try GitProject()
        let copy = try await p.make()
        p.put("a.txt", "agent\n", in: copy.root)
        p.put("new.txt", "agent\n", in: copy.root)
        let kept = try await p.keep(copy)
        // Work after it was kept is work again.
        p.put("more.txt", "more\n", in: copy.root)
        #expect(await problem { try await p.remove(copy) } == .wouldLose([.files(["a.txt", "more.txt", "new.txt"])]))
        unlink(copy.root + "/more.txt")
        // And so is all of it once it's been taken out of the project.
        let undone = try await p.undo(kept)
        #expect(await problem { try await p.remove(copy) } == .wouldLose([.files(["a.txt", "new.txt"])]))
        // Back again, the project has every file as the copy does.
        _ = try await p.undo(undone)
        #expect(try await ProjectCopy.losses(of: copy, environment: p.environment).isEmpty)
        let again = try await p.keep(copy)
        #expect(again.files.isEmpty)
        let gone = try await p.remove(copy)
        #expect(gone.branchLeft == nil && p.text("a.txt") == "agent\n" && Disk.look(copy.root) == .nothing)
        #expect(p.git("show", (gone.saved ?? "") + ":new.txt") == "agent")
    }

    @Test func undoAfterTheCopyIsGoneLosesNothing() async throws {
        let p = try GitProject()
        let copy = try await p.make(), before = { p.state().filter { $0.key != ".claude/" } }, start = before()
        p.put("a.txt", "agent\n", in: copy.root)
        p.put("new.txt", "agent\n", in: copy.root)
        let kept = try await p.keep(copy), after = before()
        _ = try await p.remove(copy)
        let undone = try await p.undo(kept)
        #expect(before() == start)
        _ = try await p.undo(undone)
        #expect(before() == after && p.text("new.txt") == "agent\n")
    }

    @Test func workGitDoesntSeeAtFirstSight() async throws {
        let p = try GitProject()
        p.put(".worktreeinclude", ".env\n")
        p.git("add", "-A")
        p.git("commit", "-qm", "Include")
        p.put(".env", "KEY=1\n")
        // Commits on no branch.
        let loose = try await p.make("loose")
        p.git(in: loose.root, "checkout", "-q", "--detach")
        p.git(in: loose.root, "commit", "-q", "--allow-empty", "-m", "Loose")
        #expect(await problem { try await p.remove(loose) } == .wouldLose([.commits(1)]))
        // Ready to commit, and changed back in the file.
        let staged = try await p.make("staged")
        p.put("a.txt", "staged\n", in: staged.root)
        p.git(in: staged.root, "add", "a.txt")
        p.put("a.txt", p.text("a.txt")!, in: staged.root)
        #expect(await problem { try await p.remove(staged) } == .wouldLose([.files(["a.txt"])]))
        // The ignored file that came along was changed there; untouched, it's no reason to stay.
        let env = try await p.make("env")
        p.put(".env", "KEY=1\nMORE=2\n", in: env.root)
        #expect(await problem { try await p.remove(env) } == .wouldLose([.ignored([".env"])]))
        let clean = try await p.make("clean")
        #expect(p.text(".env", in: clean.root) == "KEY=1\n")
        #expect(try await p.remove(clean).branchLeft == nil)
        // Another worktree inside it.
        let outer = try await p.make("outer")
        p.git(in: outer.root, "worktree", "add", "-q", "-b", "inner", "inner")
        #expect(await problem { try await p.remove(outer, losing: [.work, .commits]) } == .wouldLose([.projects(["inner"])]))
        // In the middle of a merge.
        let busy = try await p.make("busy")
        p.put(".git/worktrees/busy/MERGE_HEAD", "")
        #expect(await problem { try await p.remove(busy) } == .wouldLose([.underWay("A merge")]))
        #expect(ProjectCopy.Loss.underWay("A merge").words == "a merge that isn't finished")
        for copy in [loose, staged, env, outer, busy] { #expect(Disk.look(copy.root) == .folder) }
        #expect(p.text(".env") == "KEY=1\n")
    }

    /// What a project says is a copy of it, in a file of its git folder, isn't cleared when it's another one's.
    @Test func aCopyOfAnotherProjectIsLeftAlone() async throws {
        let p = try GitProject(), q = try GitProject(), theirs = try await q.make("theirs")
        _ = try await p.make("mine")
        let own = p.top + "/.git/worktrees/mine"
        var record = try #require(CopyRecord.load(own))
        let fields = try JSONSerialization.jsonObject(with: JSONEncoder().encode(record.copy)) as? [String: Any] ?? [:]
        record.copy = try JSONDecoder().decode(ProjectCopy.self, from: JSONSerialization.data(withJSONObject: fields.merging(["root": theirs.root, "folder": theirs.root]) { $1 }))
        for going in [nil, ""] {
            record.going = going
            try record.save(in: own)
            let said = try #require(try await ProjectCopy.all(of: p.url, environment: p.environment).first)
            #expect(said.root == theirs.root)
            _ = try? await p.remove(said, losing: [.work, .commits])
            #expect(q.text("run.sh", in: theirs.root) != nil && q.git("branch", "--list", theirs.branch) != "")
        }
    }

    /// This one goes by itself as Lanes opens, so a file in a project's git folder isn't enough for it.
    @Test func whatAFileSaysIsHalfMadeIsntCleared() async throws {
        let p = try GitProject(), q = try GitProject(), theirs = try await q.make("theirs"), mine = p.top + "/.claude/worktrees/mine"
        p.git("worktree", "add", "-q", "-b", "worktree-x", ".claude/worktrees/x")
        p.git("worktree", "lock", "--reason", ProjectCopy.lockReason, ".claude/worktrees/x")
        p.put("notes.txt", "mine\n", in: mine)
        for root in [mine, theirs.root, p.top, p.dir.url.path] {
            try (root + "/.git\n").write(toFile: p.top + "/.git/worktrees/x/gitdir", atomically: true, encoding: .utf8)
            await ProjectCopy.clearUnfinished(in: p.url, olderThan: -1, environment: p.environment)
            #expect(p.text("notes.txt", in: mine) == "mine\n" && q.text("run.sh", in: theirs.root) != nil && p.text("run.sh") != nil, "\(root)")
        }
        // What an agent is shown of the project's own version, when the two don't fit: never what's behind a link.
        p.put("secret.txt", "words\n", in: p.dir.url.path)
        symlink("../secret.txt", p.top + "/notes.md")
        symlink(p.dir.url.path, p.top + "/out")
        #expect(ProjectCopy.version(of: "run.sh", in: p.top) == p.text("run.sh").map { Data($0.utf8) })
        #expect(ProjectCopy.version(of: "notes.md", in: p.top) == Data("A link to ../secret.txt\n".utf8))
        #expect(ProjectCopy.version(of: "out/secret.txt", in: p.top) == nil && ProjectCopy.version(of: "../secret.txt", in: p.top) == nil && ProjectCopy.version(of: "none", in: p.top) == nil)
    }

    @Test func aProgramStillAtWorkThereKeepsIt() async throws {
        let p = try GitProject()
        let copy = try await p.make()
        let program = Process()
        program.executableURL = URL(fileURLWithPath: "/bin/sleep")
        program.arguments = ["60"]
        program.currentDirectoryURL = URL(fileURLWithPath: copy.root + "/web")
        try program.run()
        #expect(await problem { try await p.remove(copy) } == .inUse(["sleep"]))
        #expect(ProjectCopy.Problem.inUse(["sleep"]).localizedDescription == "“sleep” still works in this copy. Close it first.")
        program.terminate()
        program.waitForEnd()
        #expect(try await p.remove(copy).branchLeft == nil)
    }

    @Test func foldersThatCanOnlyBeReadGoTooAndLinksArentFollowed() async throws {
        let p = try GitProject()
        let copy = try await p.make(), outside = p.dir.mkdir("outside").path
        p.put("mine.txt", "mine", in: outside)
        p.put("node_modules/pkg/deep/x.js", "x", in: copy.root)
        symlink(outside, copy.root + "/node_modules/pkg/out")
        chmod(copy.root + "/node_modules/pkg/deep", 0o555)
        chmod(copy.root + "/node_modules/pkg", 0o555)
        #expect(try await p.remove(copy).branchLeft == nil)
        #expect(Disk.look(copy.root) == .nothing && p.text("mine.txt", in: outside) == "mine")
    }

    @Test func theProjectAndOtherPeoplesFoldersAreNeverRemoved() async throws {
        let p = try GitProject()
        let copy = try await p.make()
        func changed(root: String? = nil, project: String? = nil, branch: String? = nil, id: UUID? = nil) -> ProjectCopy {
            ProjectCopy(id: id ?? copy.id, name: copy.name, root: root ?? copy.root, folder: copy.folder, project: project ?? copy.project, branch: branch ?? copy.branch, start: copy.start, made: copy.made, notes: [])
        }
        let all: ProjectCopy.Losing = [.work, .commits], before = p.state()
        #expect(await words { try await p.remove(changed(root: p.top), losing: all) }.hasPrefix("Git doesn't know the copy"))
        #expect(await words { try await p.remove(changed(id: UUID()), losing: all) } == "Lanes didn't make the copy “task”, so it leaves it alone.")
        // The person's own worktree, with a record that was copied there.
        let own = p.dir.url.path + "/own"
        p.git("worktree", "add", "-q", "-b", "own", own)
        try CopyRecord(copy: changed(root: own)).save(in: p.top + "/.git/worktrees/own")
        #expect(await words { try await p.remove(changed(root: own), losing: all) } == "“task” isn't where Lanes puts copies, so it leaves it alone.")
        // git forgot it, but the files are there.
        let forgotten = try await p.make("forgotten")
        p.put("work.txt", "work", in: forgotten.root)
        try FileManager.default.removeItem(atPath: p.top + "/.git/worktrees/forgotten")
        #expect(await words { try await p.remove(forgotten, losing: all) } == "Git doesn't know the copy “forgotten” any more. Its files are in \(forgotten.root).")
        #expect(p.text("work.txt", in: forgotten.root) == "work")
        // A branch that isn't a copy's is never deleted.
        p.git("branch", "feature")
        unlink(copy.root + "/link")
        _ = try await p.remove(changed(branch: "feature"), losing: all)
        #expect(p.git("branch", "--list", "feature").hasSuffix("feature") && p.state() == before)
    }

    @Test func whenItsFolderWasDeletedByHandTheRestIsTidied() async throws {
        let p = try GitProject()
        let copy = try await p.make()
        p.git(in: copy.root, "commit", "-q", "--allow-empty", "-m", "Work")
        try FileManager.default.removeItem(atPath: copy.root)
        #expect(await words { try await p.result(copy) } == "The copy “task” isn't there any more.")
        #expect(try await p.remove(copy) == .init(branchLeft: copy.branch, saved: nil))
        #expect(p.git("worktree", "list").split(separator: "\n").count == 1)
    }

    @Test func whileTheProjectIsBusyWithSomethingElse() async throws {
        let p = try GitProject()
        let copy = try await p.make()
        // The branch is in use elsewhere by now: it's not Lanes' to delete.
        p.git(in: copy.root, "checkout", "-q", "--detach")
        p.git("worktree", "add", "-q", p.dir.url.path + "/theirs", copy.branch)
        #expect(try await p.remove(copy) == .init(branchLeft: copy.branch, saved: nil))
        #expect(p.text("a.txt", in: p.dir.url.path + "/theirs") != nil)
    }
}
