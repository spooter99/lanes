import Foundation
import Testing
@testable import LanesCore

/// What happens after the first time, and what could go wrong without anyone seeing it.
@Suite("A copy of the project: again and again, and odd cases", .serialized) struct ProjectCopyAgainTests {
    /// The agent goes on after its result was kept, in the same lines and files.
    @Test func anAgentThatGoesOnAfterItWasKept() async throws {
        let p = try GitProject()
        let copy = try await p.make(), text = p.text("a.txt")!
        p.put("a.txt", text.replacingOccurrences(of: "line 3\n", with: "three\n"), in: copy.root)
        p.put("new.txt", "one\n", in: copy.root)
        p.put("junk.txt", "junk\n", in: copy.root)
        p.put("web/cart.ts", "agent\n", in: copy.root)
        unlink(copy.root + "/run.sh")
        _ = try await p.keep(copy)
        let afterFirst = p.state()
        p.put("a.txt", text.replacingOccurrences(of: "line 3\n", with: "THREE\n"), in: copy.root)
        p.put("new.txt", "two\n", in: copy.root)
        unlink(copy.root + "/junk.txt")
        p.put("web/cart.ts", "export const total = 1\n", in: copy.root)
        p.put("run.sh", "back\n", in: copy.root)
        let second = try await p.keep(copy)
        #expect(second.files.sorted() == ["a.txt", "junk.txt", "new.txt", "run.sh", "web/cart.ts"] && second.joined.isEmpty)
        #expect(p.text("a.txt")?.contains("THREE\n") == true && p.text("new.txt") == "two\n" && p.text("junk.txt") == nil && p.text("web/cart.ts") == "export const total = 1\n" && p.text("run.sh") == "back\n")
        // One step back at a time.
        let undone = try await p.undo(second)
        #expect(p.state() == afterFirst)
        let redone = try await p.undo(undone)
        #expect(p.text("new.txt") == "two\n")
        _ = try await p.undo(redone)
        #expect(p.state() == afterFirst)
        // And forward again from there.
        #expect(try await p.keep(copy).files.count == 5)
        #expect(p.text("new.txt") == "two\n")
    }

    @Test func aFileThatBecameAFolderAndBackAgain() async throws {
        let p = try GitProject()
        p.put("thing/one.txt", "1\n")
        p.git("add", "-A")
        p.git("commit", "-qm", "Thing")
        let copy = try await p.make(), before = p.state()
        try FileManager.default.removeItem(atPath: copy.root + "/thing")
        p.put("thing", "a file now\n", in: copy.root)
        _ = try await p.keep(copy)
        p.put("other.txt", "other\n", in: copy.root)
        #expect(try await p.keep(copy).files == ["other.txt"])
        unlink(copy.root + "/thing")
        unlink(copy.root + "/other.txt")
        p.put("thing/one.txt", "1\n", in: copy.root)
        #expect(try await p.keep(copy).files == ["other.txt", "thing", "thing/one.txt"])
        #expect(p.state() == before)
    }

    /// The person works on what was kept, and so does the agent.
    @Test func bothGoOnAfterItWasKept() async throws {
        let p = try GitProject()
        let copy = try await p.make(), text = p.text("a.txt")!
        p.put("a.txt", text.replacingOccurrences(of: "line 3\n", with: "three\n"), in: copy.root)
        p.put("new.txt", (1...20).map { "new \($0)\n" }.joined(), in: copy.root)
        _ = try await p.keep(copy)
        // The agent's own line is put in better words by the person, who also adds to the agent's file, and commits.
        p.put("a.txt", text.replacingOccurrences(of: "line 3\n", with: "III\n"))
        p.put("new.txt", "mine\n" + p.text("new.txt")!)
        p.git("add", "-A")
        p.git("commit", "-qm", "Mine")
        p.put("new.txt", p.text("new.txt", in: copy.root)! + "agent's end\n", in: copy.root)
        p.put("other.txt", "other\n", in: copy.root)
        let kept = try await p.keep(copy)
        #expect(kept.files == ["new.txt", "other.txt"] && kept.joined == ["new.txt"])
        #expect(p.text("a.txt")?.contains("III\n") == true && p.text("new.txt")?.hasPrefix("mine\nnew 1\n") == true && p.text("new.txt")?.hasSuffix("new 20\nagent's end\n") == true)
        // The same line on both sides since: that's in the way.
        p.put("new.txt", p.text("new.txt")!.replacingOccurrences(of: "new 5\n", with: "my 5\n"))
        p.put("new.txt", p.text("new.txt", in: copy.root)!.replacingOccurrences(of: "new 5\n", with: "agent 5\n"), in: copy.root)
        #expect(await problem { try await p.keep(copy) } == .inTheWay([.init(path: "new.txt", why: .changedToo)]))
    }

    /// It was in the way, its agent put both together, and then both go on.
    @Test func goingOnAfterItWasSortedOut() async throws {
        let p = try GitProject()
        let copy = try await p.make(), text = p.text("a.txt")!
        func line(_ n: Int, _ words: String, _ text: String) -> String { text.replacingOccurrences(of: "line \(n)\n", with: words + "\n") }
        p.put("a.txt", line(5, "mine", text))
        p.put("a.txt", line(5, "agent's", text), in: copy.root)
        #expect(await problem { try await p.keep(copy) } == .inTheWay([.init(path: "a.txt", why: .changedToo)]))
        let seen = ProjectCopy.Seen(["a.txt"], in: p.top, copy: copy.root)
        func keep() async throws -> ProjectCopy.Kept { try await ProjectCopy.keep(copy, in: nil, knowing: seen, environment: p.environment) }
        // Nothing was done about it yet.
        #expect(await problem { try await keep() } == .inTheWay([.init(path: "a.txt", why: .changedToo)]))
        p.put("a.txt", line(5, "mine and the agent's", text), in: copy.root)
        let first = try await keep()
        #expect(first.joined == ["a.txt"] && p.text("a.txt") == line(5, "mine and the agent's", text))
        // Each in another place, and the person in the very line that was sorted out.
        p.put("a.txt", line(20, "mine too", line(5, "mine after all", text)))
        p.put("a.txt", line(12, "agent's too", line(5, "mine and the agent's", text)), in: copy.root)
        let second = try await keep()
        #expect(p.text("a.txt") == line(20, "mine too", line(12, "agent's too", line(5, "mine after all", text))) && second.joined == ["a.txt"])
        // All of it out again, a step at a time: the person's own is as it was before each.
        _ = try await p.undo(second)
        #expect(p.text("a.txt") == line(20, "mine too", line(5, "mine after all", text)))
        #expect(await problem { try await p.undo(first) } == .inTheWay([.init(path: "a.txt", why: .changedSince)]))
        p.put("a.txt", line(5, "mine and the agent's", text))
        _ = try await p.undo(first)
        #expect(p.text("a.txt") == line(5, "mine", text))
        // And in again from there: what was sorted out then still is.
        #expect(try await keep().joined == ["a.txt"] && p.text("a.txt") == line(12, "agent's too", line(5, "mine and the agent's", text)))
    }

    /// Taken out with git and not with `undo`: keeping brings all of it again.
    @Test func whatWasTakenOutByHandComesBack() async throws {
        let p = try GitProject()
        let copy = try await p.make(), before = p.state()
        p.put("a.txt", "agent\n", in: copy.root)
        p.put("new.txt", "agent\n", in: copy.root)
        p.put("more.txt", "agent\n", in: copy.root)
        let kept = try await p.keep(copy)
        p.git("checkout", "-q", "--", "a.txt")
        unlink(p.top + "/new.txt")
        // What's gone already isn't in the way of undoing the rest.
        let undone = try await p.undo(kept)
        #expect(undone.files == ["more.txt"] && p.state() == before)
        #expect(try await p.keep(copy).files == ["a.txt", "more.txt", "new.txt"])
    }

    @Test func undoneInAnotherOrderThanKept() async throws {
        let p = try GitProject()
        let copy = try await p.make(), text = p.text("a.txt")!
        p.put("a.txt", text.replacingOccurrences(of: "line 3\n", with: "three\n"), in: copy.root)
        let first = try await p.keep(copy)
        p.put("b.txt", "b\n", in: copy.root)
        _ = try await p.keep(copy)
        _ = try await p.undo(first)
        #expect(p.text("a.txt") == text && p.text("b.txt") == "b\n")
        // The person's own work in that file doesn't hide that the agent's isn't there.
        p.put("a.txt", text.replacingOccurrences(of: "line 25\n", with: "mine\n"))
        let again = try await p.keep(copy)
        #expect(again.joined == ["a.txt"] && p.text("a.txt")?.contains("three\n") == true && p.text("a.txt")?.contains("mine\n") == true)
    }

    // MARK: Work nobody would see go

    @Test func changesInFilesMarkedToBeSkipped() async throws {
        let p = try GitProject()
        let copy = try await p.make()
        p.git(in: copy.root, "update-index", "--skip-worktree", "a.txt")
        p.put("a.txt", "hidden\n", in: copy.root)
        #expect(try await p.result(copy).files.map(\.path) == ["a.txt"])
        #expect(await problem { try await p.remove(copy) } == .wouldLose([.files(["a.txt"])]))
    }

    @Test func aFileOutsideThePartOfTheProjectThatsThere() async throws {
        let p = try GitProject()
        p.put("api/server.ts", "serve\n")
        p.git("add", "-A")
        p.git("commit", "-qm", "Api")
        p.git("sparse-checkout", "set", "web")
        let copy = try await p.make()
        p.put("web/cart.ts", "agent\n", in: copy.root)
        p.put("api/server.ts", "agent\n", in: copy.root)
        #expect(try await p.result(copy).files.map(\.path) == ["api/server.ts", "web/cart.ts"])
        #expect(await problem { try await p.remove(copy) } == .wouldLose([.files(["api/server.ts", "web/cart.ts"])]))
    }

    /// Names some other computer wrote with the marks apart from their letters: this Mac's git lists such a file twice.
    @Test func aNameGitWritesDifferently() async throws {
        let p = try GitProject()
        let apart = "cafe\u{0301} \u{0627}\u{0653}.txt", together = "caf\u{00E9} \u{0622}.txt"
        p.put(apart, "one\ntwo\n")
        p.git("-c", "core.precomposeunicode=false", "add", "-A")
        p.git("commit", "-qm", "Apart")
        #expect(p.git("-c", "core.quotePath=false", "ls-files", "-z").utf8.contains(0xCC))
        let copy = try await p.make()
        #expect(try await p.result(copy).files.map(\.path) == [])
        p.put(apart, "one\n2\n", in: copy.root)
        #expect(try await p.result(copy).files.count == 1)
        let before = p.state()
        let kept = try await p.keep(copy)
        #expect(kept.files.count == 1 && p.text(apart) == "one\n2\n")
        _ = try await p.undo(kept)
        #expect(p.state() == before)
        // The agent puts the name right for this Mac.
        p.put(apart, "one\ntwo\n", in: copy.root)
        p.git(in: copy.root, "rm", "-q", "--cached", apart)
        p.git(in: copy.root, "-c", "core.precomposeunicode=false", "rm", "-q", "--cached", apart)
        p.git(in: copy.root, "add", "-A")
        _ = try? await p.keep(copy)
        #expect(p.text(together) == "one\ntwo\n")
    }

    /// The old versions are all there is of them when putting back didn't work: they stay, also when that can't be noted.
    @Test func theOldVersionsStayWhenTheyCouldntBePutBack() async throws {
        let p = try GitProject()
        p.put("a.txt", "mine, in no commit\n")
        let copy = try await p.make()
        p.put("a.txt", "agent\n", in: copy.root)
        unlink(copy.root + "/web/cart.ts")
        p.put("zz.txt", "agent\n", in: copy.root)
        p.git("checkout", "-q", "--", "a.txt")
        p.put("web/mine.ts", "mine\n")
        let stores = p.top + "/.git/lanes/kept", old = p.text("a.txt")!
        var isDone = false
        let said = await words {
            try await ProjectCopy.keep(copy, in: nil, environment: p.environment) {
                guard !isDone, p.text("a.txt") == "agent\n", let store = Disk.contents(stores).first, Disk.contents(stores + "/" + store).contains("old-0") else { return }
                isDone = true
                p.put("a.txt", "someone else\n")
                p.put("zz.txt", "someone else\n")
                mkdir(stores + "/" + store + "/record.json.next", 0o700)
            }
        }
        #expect(said.contains("“a.txt”") && said.contains("The files from before are in "))
        let store = try #require(Disk.contents(stores).first)
        #expect(p.text("old-0", in: stores + "/" + store) == old && p.text("a.txt") == "someone else\n")
    }

    /// Some editors write into the file they opened: it can have changed places by then.
    @Test func aFileThatsStillBeingWritten() async throws {
        let p = try GitProject()
        let copy = try await p.make()
        p.put("a.txt", "agent\n", in: copy.root)
        p.put("zz.txt", "agent\n", in: copy.root)
        let editor = open(p.top + "/a.txt", O_WRONLY)
        var isDone = false
        let said = await words {
            try await ProjectCopy.keep(copy, in: nil, environment: p.environment) {
                guard !isDone, p.text("a.txt") == "agent\n" else { return }
                isDone = true
                ftruncate(editor, 0)
                _ = write(editor, "saved now\n", 10)
            }
        }
        close(editor)
        #expect(isDone && said == "“a.txt” was changed at the same moment, so everything was left as it was. Try again.")
        #expect(p.text("a.txt") == "saved now\n" && p.text("zz.txt") == nil)
    }

    /// Two names that differ only in their capitals are one branch's file on most Macs.
    @Test func aBranchThatWasLeftIsntHiddenByAnotherName() async throws {
        let p = try GitProject()
        let copy = try await p.make("Task")
        p.git(in: copy.root, "commit", "-q", "--allow-empty", "-m", "Work")
        let tip = p.git(in: copy.root, "rev-parse", "HEAD")
        #expect(try await p.remove(copy).branchLeft == "worktree-Task")
        p.git("pack-refs", "--all")
        let next = try await p.make("task")
        #expect(p.git("rev-parse", "worktree-Task") == tip && next.name == "task-2")
        #expect(ProjectCopy.slug("a.lock.lock") == "a")
    }

    /// The project's own filter doesn't run in a copy, so what the agent wrote there is as git keeps it.
    @Test func aFileThatGoesThroughTheProjectsFilterComesBackThroughIt() async throws {
        let p = try GitProject()
        p.put(".gitattributes", "*.sec filter=turn\n")
        p.put("x.sec", "abc\n")
        p.put("y.sec", "abc\n")
        p.git("config", "filter.turn.clean", "tr a-z b-za")
        p.git("config", "filter.turn.smudge", "tr b-za a-z")
        p.git("add", "-A")
        p.git("commit", "-qm", "Filter")
        let copy = try await p.make()
        #expect(p.text("x.sec", in: copy.root) == "bcd\n")
        p.put("x.sec", "bcde\n", in: copy.root)
        p.put("new.sec", "bcd\n", in: copy.root)
        let before = p.state()
        let kept = try await p.keep(copy)
        #expect(p.text("x.sec") == "abcd\n" && p.text("new.sec") == "abc\n")
        #expect(p.git("diff", "--numstat") == "1\t1\tx.sec")
        _ = try await p.undo(kept)
        #expect(p.state() == before)
    }

    /// An ignored file that's a link to one somewhere else: the agent writes in its copy, not in the person's own.
    @Test func linksThatLeadOutOfTheProject() async throws {
        let p = try GitProject()
        p.put(".worktreeinclude", ".env*\nshared.log\n")
        p.git("add", "-A")
        p.git("commit", "-qm", "Include")
        let outside = p.dir.mkdir("outside").path
        p.put("env", "KEY=1\n", in: outside)
        symlink(outside + "/env", p.top + "/.env")
        symlink("../outside/env", p.top + "/.env.near")
        p.put(".env.zz", "Z=1\n")
        symlink(".env.zz", p.top + "/.env.inside")
        symlink("../outside", p.top + "/.env.folder")
        symlink("nowhere", p.top + "/.env.broken")
        let copy = try await p.make()
        #expect(p.text(".env", in: copy.root) == "KEY=1\n" && p.text(".env.near", in: copy.root) == "KEY=1\n")
        p.put(".env", "KEY=2\n", in: copy.root)
        #expect(p.text("env", in: outside) == "KEY=1\n")
        let state = p.state(copy.root)
        #expect(state[".env.inside"] == "→ .env.zz" && state[".env.broken"] == "→ nowhere" && state[".env.folder"] == nil)
        #expect(copy.notes == [.missing([".env.folder"])])
        #expect(await problem { try await p.remove(copy) } == .wouldLose([.ignored([".env"])]))
    }

    /// What isn't brought over and nobody is asked about can still be told.
    @Test func whatGitIgnoresIsNamed() async throws {
        let p = try GitProject()
        p.put(".worktreeinclude", ".env\n")
        p.put(".env", "KEY=1\n")
        let copy = try await p.make()
        #expect(try await p.result(copy).ignored == [])
        p.put("node_modules/x/y.js", "y", in: copy.root)
        p.put("web/report.log", "asked for\n", in: copy.root)
        #expect(try await p.result(copy).ignored == ["node_modules/", "web/report.log"])
    }

    /// Worktrees Claude Code made can be kept again too, and after git forgot how they began.
    @Test func oneClaudeCodeMadeLongAgo() async throws {
        let p = try GitProject()
        p.git("worktree", "add", "-q", "-b", "worktree-theirs", ".claude/worktrees/theirs")
        let root = p.top + "/.claude/worktrees/theirs", start = p.git("rev-parse", "HEAD")
        for n in 1...2 { p.put("b.txt", "\(n)\n", in: root); p.git(in: root, "add", "-A"); p.git(in: root, "commit", "-qm", "\(n)") }
        let log = p.top + "/.git/worktrees/theirs/logs/HEAD"
        try (p.text("logs/HEAD", in: p.top + "/.git/worktrees/theirs")!.split(separator: "\n").dropFirst(2).joined(separator: "\n") + "\n").write(toFile: log, atomically: true, encoding: .utf8)
        func theirs() async throws -> ProjectCopy { try await ProjectCopy.existing(at: URL(fileURLWithPath: root), project: p.url, environment: p.environment) }
        let copy = try await theirs()
        #expect(copy.start == start)
        #expect(try await p.keep(copy).files == ["b.txt"])
        p.put("b.txt", "3\n", in: root)
        #expect(try await p.keep(try await theirs()).files == ["b.txt"] && p.text("b.txt") == "3\n")
    }

    /// A list of files that's cut short would be half a result: all git said is there, also when something goes on after it.
    @Test func anAnswerIsWholeWhateverGoesOnAfterIt() async throws {
        var git = ProjectGit(program: "/bin/sh", folder: "/", environment: ["PATH": "/usr/bin:/bin"])
        git.settings = []
        let answer = try await git.ask(["-c", "(sleep 3; echo late) & head -c 60000 /dev/zero"])
        #expect(answer.code == 0 && answer.out.count == 60_000)
    }

    /// An app may have 256 files and pipes open, and one look at a copy runs git a dozen times. A command that's
    /// done lets go of its pipes at once, and not when its time would have been up.
    @Test func aCommandThatsDoneLeavesNothingOpen() async throws {
        let dir = TempDir()
        let script = "(trap '' PIPE; sleep 3; echo late || touch '\(dir.url.path)/nobody listens') 2>/dev/null & echo early"
        _ = await ProcessRunner.run("/bin/sh", ["-c", script], environment: ["PATH": "/usr/bin:/bin"], timeout: 120)
        for _ in 0..<100 where dir.read("nobody listens") == nil { try await Task.sleep(nanoseconds: 100_000_000) }
        #expect(dir.read("nobody listens") != nil)
    }

    @Test func commitsOnNoBranchWhenTheFolderIsGone() async throws {
        let p = try GitProject()
        let copy = try await p.make()
        p.git(in: copy.root, "checkout", "-q", "--detach")
        p.git(in: copy.root, "commit", "-q", "--allow-empty", "-m", "Loose")
        try FileManager.default.removeItem(atPath: copy.root)
        #expect(await problem { try await p.remove(copy) } == .wouldLose([.commits(1)]))
        #expect(try await p.remove(copy, losing: .work).branchLeft == nil)
    }

    /// The Mac stopped while a copy was being removed: the files that are gone aren't the agent's work.
    @Test func aRemovalThatStoppedHalfway() async throws {
        let p = try GitProject()
        let copy = try await p.make(), other = try await p.make("other")
        p.put("b.txt", "agent\n", in: copy.root)
        // Another git, which looks at what's written down when the files are about to go.
        let programs = p.dir.mkdir("programs").path, own = p.top + "/.git/worktrees/other"
        p.put("git", "#!/bin/sh\ncase \"$*\" in \"worktree remove\"*) cp '\(own)/lanes-copy.json' '\(own)/index' '\(programs)/';; esac\nexec /usr/bin/git \"$@\"\n", in: programs)
        chmod(programs + "/git", 0o755)
        var environment = p.environment
        environment["PATH"] = programs + ":" + environment["PATH"]!
        _ = try await ProjectCopy.remove(other, environment: environment)
        #expect(CopyRecord.load(programs)?.going == "")

        p.git(in: copy.root, "add", "-A")
        let saved = p.git("commit-tree", p.git(in: copy.root, "write-tree"), "-m", "Saved")
        CopyRecord.change(p.top + "/.git/worktrees/task") { $0.going = saved }
        unlink(copy.root + "/a.txt")
        let before = p.state(), said = "The copy “task” was being removed, and that stopped halfway. Remove it again."
        #expect(await words { try await p.keep(copy) } == said)
        #expect(await words { try await p.result(copy) } == said)
        // Someone went on in it all the same: that was never given up.
        p.put("web/cart.ts", "new work\n", in: copy.root)
        #expect(await problem { try await p.remove(copy) } == .wouldLose([.files(["a.txt", "b.txt", "web/cart.ts"])]))
        p.git(in: copy.root, "checkout", "-q", "--", "web/cart.ts")
        CopyRecord.change(p.top + "/.git/worktrees/task") { $0.going = saved }
        // Even what makes it a checkout can be gone.
        unlink(copy.root + "/.git")
        #expect(try await p.remove(copy) == .init(branchLeft: nil, saved: saved))
        #expect(Disk.look(copy.root) == .nothing && p.state() == before && p.git("branch", "--list", "worktree-*") == "")
    }

    /// The project was moved after Lanes stopped halfway.
    @Test func aStopHalfwayAndThenTheProjectMoved() async throws {
        let p = try GitProject()
        let copy = try await p.make()
        p.put("a.txt", "agent\n", in: copy.root)
        unlink(copy.root + "/run.sh")
        p.put("zz.txt", "agent\n", in: copy.root)
        let before = p.state()
        await #expect(throws: FileExchange.Unplugged.self) {
            try await ProjectCopy.keep(copy, in: nil, environment: p.environment) { if Disk.look(p.top + "/zz.txt") != .nothing { throw FileExchange.Unplugged() } }
        }
        #expect(p.state() != before)
        let moved = p.dir.url.path + "/moved"
        try FileManager.default.moveItem(atPath: p.top, toPath: moved)
        try await ProjectCopy.mend(URL(fileURLWithPath: moved), environment: p.environment)
        #expect(p.state(moved) == before && Disk.look(p.top) == .nothing)
    }

    /// A folder that only changes its capitals, stopped halfway.
    @Test func aFolderThatOnlyChangesItsCapitals() async throws {
        let p = try GitProject()
        p.put("Docs/a.md", "a\n")
        p.put("Docs/b.md", "b\n")
        p.git("add", "-A")
        p.git("commit", "-qm", "Docs")
        let copy = try await p.make()
        p.git(in: copy.root, "mv", "Docs", "tmp")
        p.git(in: copy.root, "mv", "tmp", "docs")
        let before = p.state()
        for stopAt in stride(from: 0, to: 60, by: 1) {
            let counter = Counter(stopAt)
            do { _ = try await ProjectCopy.keep(copy, in: nil, environment: p.environment) { try counter.step() }; break } catch is FileExchange.Unplugged {
                try await ProjectCopy.mend(p.url, environment: p.environment)
                #expect(p.state() == before, "stopped at \(stopAt)")
            }
        }
        #expect(p.state()["docs/a.md"] != nil && p.state()["Docs/a.md"] == nil)
    }

    /// An empty folder of the person's is still there after undoing what was put in it.
    @Test func anEmptyFolderStays() async throws {
        let p = try GitProject()
        mkdir(p.top + "/build", 0o755)
        let copy = try await p.make()
        p.put("build/out.txt", "agent\n", in: copy.root)
        let before = p.state()
        _ = try await p.undo(try await p.keep(copy))
        #expect(p.state() == before)
    }

    /// One task for several agents: git trips over a worktree that another git is only just making.
    @Test func manyMadeAtOnce() async throws {
        let p = try GitProject()
        for round in 0..<3 {
            let made = await withTaskGroup(of: String?.self) { group in
                for n in 0..<8 { group.addTask { do { _ = try await ProjectCopy.make(of: p.url, name: "r\(round)-\(n)", environment: p.environment); return nil } catch { return error.localizedDescription } } }
                return await group.reduce(into: [String]()) { if let said = $1 { $0.append(said) } }
            }
            #expect(made == [])
        }
        #expect(p.git("branch", "--list", "worktree-*").split(separator: "\n").count == 24 && Disk.contents(p.top + "/.claude/worktrees").count == 24)
    }

    @Test func twoAtOnce() async throws {
        let p = try GitProject()
        var copies: [ProjectCopy] = []
        for n in 0..<4 {
            let copy = try await p.make("c\(n)")
            p.put("a.txt", "agent \(n)\n", in: copy.root)
            for m in 0..<40 { p.put("n\(m).txt", "agent \(n)\n", in: copy.root) }
            copies.append(copy)
        }
        let results = await withTaskGroup(of: Bool.self) { group in
            for copy in copies { group.addTask { (try? await ProjectCopy.keep(copy, environment: p.environment)) != nil } }
            return await group.reduce(into: [Bool]()) { $0.append($1) }
        }
        #expect(results.filter { $0 }.count == 1)
        let said = Set((["a.txt"] + (0..<40).map { "n\($0).txt" }).map { p.text($0) })
        #expect(said.count == 1)
    }
}
