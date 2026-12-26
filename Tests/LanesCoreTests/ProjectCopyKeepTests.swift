import Foundation
import Testing
@testable import LanesCore

@Suite("A copy of the project: its result, and keeping it", .serialized) struct ProjectCopyKeepTests {
    /// Everything an agent can do to files, in one copy.
    private func changeEverything(_ p: GitProject, _ copy: ProjectCopy) throws {
        let root = copy.root
        p.put("a.txt", (p.text("a.txt", in: root) ?? "").replacingOccurrences(of: "line 3\n", with: "line three\n"), in: root)
        p.git(in: root, "mv", "web/old name.ts", "web/new name.ts")
        p.put("web/new name.ts", "one\ntwo\n3\nfour\nfive\n", in: root)
        p.git(in: root, "add", "-A")
        p.git(in: root, "-c", "user.name=Agent", "commit", "-qm", "Part of it")
        p.put("web/جديد/سلة التسوق.ts", "export {}\n", in: root)
        p.put("web/we\"ird\ttab\nline.txt", "odd\n", in: root)
        p.put("logo.png", Data((0..<3_000).map { UInt8(truncatingIfNeeded: $0 &* 13) }), in: root)
        chmod(root + "/run.sh", 0o755)
        unlink(root + "/صور/ملف قديم.txt")
        rmdir(root + "/صور")
        unlink(root + "/link")
        symlink("web/cart.ts", root + "/link")
        symlink("nowhere", root + "/web/broken")
        p.put("node_modules/x.js", "ignored", in: root)
        p.put("empty", "", in: root)
    }

    @Test func theResultIsEverythingThatChangedSinceItBegan() async throws {
        let p = try GitProject()
        let copy = try await p.make()
        #expect(try await p.result(copy) == .init(files: [], commits: 0, hasUncommitted: false, underWay: nil, leftOut: []))
        try changeEverything(p, copy)
        let index = p.git(in: copy.root, "ls-files", "-s"), objects = p.git("count-objects")
        let out = try await p.result(copy)
        #expect(out.commits == 1 && out.hasUncommitted && !out.isCommitted && out.leftOut.isEmpty)
        let found = Dictionary(uniqueKeysWithValues: out.files.map { ($0.path, $0) })
        #expect(Set(found.keys) == ["a.txt", "web/new name.ts", "web/جديد/سلة التسوق.ts", "web/we\"ird\ttab\nline.txt", "logo.png", "run.sh", "صور/ملف قديم.txt", "link", "web/broken", "empty"])
        #expect(found["a.txt"]?.what == .changed && found["a.txt"]?.added == 1 && found["a.txt"]?.removed == 1)
        #expect(found["a.txt"]?.change.path == copy.root + "/a.txt" && found["a.txt"]?.change.lines.contains(.init(.added, "line three", 3)) == true && found["a.txt"]?.change.lines.contains(.init(.removed, "line 3", 3)) == true)
        #expect(found["web/new name.ts"]?.what == .renamed(from: "web/old name.ts") && found["web/new name.ts"]?.change.added == 1)
        #expect(found["web/جديد/سلة التسوق.ts"]?.what == .made && found["web/جديد/سلة التسوق.ts"]?.change == FileChange(path: copy.root + "/web/جديد/سلة التسوق.ts", isNew: true, lines: [.init(.added, "export {}", 1)]))
        #expect(found["logo.png"]?.isBinary == true && found["logo.png"]?.change.lines.isEmpty == true)
        #expect(found["run.sh"]?.what == .changed && found["run.sh"]?.added == 0)
        #expect(found["صور/ملف قديم.txt"]?.what == .deleted && found["صور/ملف قديم.txt"]?.change.lines == [.init(.removed, "مرحبا", 1)])
        #expect(found["empty"]?.what == .made && found["empty"]?.added == 0)
        // Counts are the same whichever way they're read, and nothing of the agent's or the project's own was touched.
        #expect(out.files.filter { !$0.isBinary }.allSatisfy { $0.added == $0.change.added && $0.removed == $0.change.removed })
        #expect(p.git(in: copy.root, "ls-files", "-s") == index && p.git("count-objects") == objects)
        p.git(in: copy.root, "add", "-A")
        p.git(in: copy.root, "commit", "-qm", "The rest")
        let whole = try await p.result(copy)
        #expect(whole.isCommitted && whole.commits == 2 && whole.files == out.files)
    }

    @Test func aFileThatBecomesALinkAndSeveralPartsOfOneFile() async throws {
        let p = try GitProject()
        let copy = try await p.make()
        unlink(copy.root + "/run.sh")
        symlink("a.txt", copy.root + "/run.sh")
        p.put("a.txt", "zero\n" + (p.text("a.txt", in: copy.root) ?? "").replacingOccurrences(of: "line 28\n", with: ""), in: copy.root)
        p.put("web/cart.ts", "no end of line", in: copy.root)
        let out = try await p.result(copy)
        #expect(out.files.map(\.path) == ["a.txt", "run.sh", "web/cart.ts"])
        #expect(out.files[0].change.lines.filter { $0.kind == .gap }.count == 1 && out.files[0].added == 1 && out.files[0].removed == 1)
        #expect(out.files[1].change.lines == [.init(.removed, "#!/bin/sh", 1), .init(.removed, "echo hi", 2), .init(.added, "a.txt", 1)])
        #expect(out.files[2].change.lines == [.init(.removed, "export const total = 1", 1), .init(.added, "no end of line", 1)])
    }

    @Test func changesGitWasToldToPassOverAreSeen() async throws {
        let p = try GitProject()
        let copy = try await p.make()
        p.git(in: copy.root, "update-index", "--assume-unchanged", "a.txt")
        p.put("a.txt", "hidden\n", in: copy.root)
        #expect(p.git(in: copy.root, "status", "--porcelain") == "")
        #expect(try await p.result(copy).files.map(\.path) == ["a.txt"])
        #expect(await problem { try await p.remove(copy) } == .wouldLose([.files(["a.txt"])]))
    }

    @Test func aProjectTheAgentMadeInsideIsntPassedOver() async throws {
        let p = try GitProject()
        let copy = try await p.make()
        try p.start(copy.root + "/demo")
        p.put("demo/x.txt", "x", in: copy.root)
        p.put("b.txt", "b", in: copy.root)
        let out = try await p.result(copy)
        #expect(out.files.map(\.path) == ["b.txt"] && out.leftOut == [.projects(["demo"])])
        let kept = try await p.keep(copy)
        #expect(kept.files == ["b.txt"] && kept.leftOut == ["demo"])
        // Kept, but not that: removing would lose it.
        #expect(await problem { try await p.remove(copy) } == .wouldLose([.projects(["demo"])]))
    }

    @Test func keepingBringsAllOfItUncommittedAndUndoPutsAllOfItBack() async throws {
        let p = try GitProject()
        let copy = try await p.make()
        try changeEverything(p, copy)
        // Things of the person's own: staged, not staged, new, and hooks that mustn't run.
        p.put("staged.txt", "staged\n")
        p.git("add", "staged.txt")
        p.put("staged.txt", "and more\n")
        p.put("web/mine.ts", "mine\n")
        for hook in ["post-checkout", "post-index-change", "pre-commit", "reference-transaction"] {
            p.put(".git/hooks/" + hook, "#!/bin/sh\ntouch '\(p.top)/hook-ran'\n")
            chmod(p.top + "/.git/hooks/" + hook, 0o755)
        }
        let before = p.state(), git = p.gitState()

        let kept = try await p.keep(copy)
        #expect(kept.joined.isEmpty && kept.leftOut.isEmpty && kept.files.count == 11)
        var after = p.state(folders: false)
        #expect(after.removeValue(forKey: "staged.txt") == before["staged.txt"] && after.removeValue(forKey: "web/mine.ts") == before["web/mine.ts"])
        var theirs = p.state(copy.root, folders: false)
        theirs["node_modules/x.js"] = nil
        #expect(after == theirs && Disk.look(p.top + "/صور") == .nothing)
        #expect(p.gitState() == git && p.text("hook-ran") == nil)
        #expect(try await p.result(copy).files.count == 10)

        // Kept between launches.
        let saved = try JSONDecoder().decode(ProjectCopy.Kept.self, from: JSONEncoder().encode(kept))
        #expect(saved == kept)
        let undone = try await p.undo(saved)
        #expect(p.state() == before && p.gitState() == git)
        // Undoing is done once; and it can be undone itself.
        #expect(await words { try await p.undo(saved) } == "What was there before isn't kept any more, so this can't be undone.")
        let again = try await p.undo(undone)
        after["staged.txt"] = before["staged.txt"]
        after["web/mine.ts"] = before["web/mine.ts"]
        #expect(p.state(folders: false) == after)
        _ = try await p.undo(again)
        #expect(p.state() == before && Disk.contents(p.top + "/.git/lanes/kept").count == 1)
    }

    @Test func whatThePersonChangedInTheSameFileIsJoined() async throws {
        let p = try GitProject()
        let copy = try await p.make()
        let text = p.text("a.txt")!
        p.put("a.txt", text.replacingOccurrences(of: "line 3\n", with: "agent 3\n"), in: copy.root)
        chmod(copy.root + "/a.txt", 0o755)
        p.put("run.sh", "#!/bin/sh\necho hi\n", in: copy.root)
        chmod(copy.root + "/run.sh", 0o755)
        p.put("a.txt", text.replacingOccurrences(of: "line 25\n", with: "person 25\n"))
        chmod(p.top + "/a.txt", 0o600)
        p.put("run.sh", "#!/bin/sh\necho mine\n")
        let before = p.state()
        let kept = try await p.keep(copy)
        #expect(kept.joined == ["a.txt"] && kept.files == ["a.txt", "run.sh"])
        #expect(p.text("a.txt") == text.replacingOccurrences(of: "line 3\n", with: "agent 3\n").replacingOccurrences(of: "line 25\n", with: "person 25\n"))
        // Only that it can be run changed there; what's in it is the person's.
        #expect(p.text("run.sh") == "#!/bin/sh\necho mine\n" && p.state()["run.sh"]?.hasPrefix("755") == true && p.state()["a.txt"]?.hasPrefix("700") == true)
        _ = try await p.undo(kept)
        #expect(p.state() == before)
    }

    @Test func whenSomethingIsInTheWayNothingChanges() async throws {
        let p = try GitProject()
        p.put("both.bin", Data([0, 1, 2, 3]))
        p.put("gone.txt", "gone\n")
        p.put("keep.txt", "keep\n")
        p.put("dir/in.txt", "in\n")
        p.put("dir2/in.txt", "in\n")
        p.git("add", "-A")
        p.git("commit", "-qm", "More")
        let copy = try await p.make()
        p.put("free.txt", "no one minds\n", in: copy.root)
        p.put("a.txt", "agent\n", in: copy.root)
        p.put("both.bin", Data([0, 9, 9, 9]), in: copy.root)
        p.put("gone.txt", "changed\n", in: copy.root)
        unlink(copy.root + "/keep.txt")
        p.put("new.txt", "agent's\n", in: copy.root)
        p.put("same.txt", "the same\n", in: copy.root)
        p.put("dir/in.txt", "agent\n", in: copy.root)
        p.put("dir2/in.txt", "agent\n", in: copy.root)
        p.put("place/x.txt", "x\n", in: copy.root)
        p.put("folder", "a file\n", in: copy.root)

        p.put("a.txt", "person\n")
        p.put("both.bin", Data([0, 5, 5, 5]))
        unlink(p.top + "/gone.txt")
        p.put("keep.txt", "I still need this\n")
        p.put("new.txt", "mine\n")
        p.put("same.txt", "the same\n")
        try FileManager.default.removeItem(atPath: p.top + "/dir")
        symlink(p.dir.mkdir("elsewhere/dir").path, p.top + "/dir")
        p.put("in.txt", "in\n", in: p.dir.url.path + "/elsewhere/dir")
        try FileManager.default.removeItem(atPath: p.top + "/dir2")
        p.put("dir2", "a file now\n")
        p.put("place", "a file\n")
        p.put("folder/something.txt", "mine\n")
        let before = p.state(), git = p.gitState()
        guard case .inTheWay(let files) = await problem({ try await p.keep(copy) }) else { Issue.record("It was kept"); return }
        #expect(files == [
            .init(path: "a.txt", why: .changedToo), .init(path: "both.bin", why: .changedToo), .init(path: "dir/in.txt", why: .place), .init(path: "dir2/in.txt", why: .place),
            .init(path: "folder", why: .place), .init(path: "gone.txt", why: .missing), .init(path: "keep.txt", why: .changedToo), .init(path: "new.txt", why: .exists), .init(path: "place/x.txt", why: .place),
        ])
        #expect(p.state() == before && p.gitState() == git && p.text("in.txt", in: p.dir.url.path + "/elsewhere/dir") == "in\n")
        #expect(ProjectCopy.Problem.inTheWay(files).localizedDescription == "9 files are in the way, so nothing was changed. “a.txt” was changed in your project too. “both.bin” was changed in your project too. Something else is where “dir/in.txt” goes. And 6 more.")
        #expect(Disk.contents(p.top + "/.git/lanes/kept").isEmpty)
    }

    @Test func filesBecomeFoldersAndFoldersFiles() async throws {
        let p = try GitProject()
        p.put("thing/one.txt", "1\n")
        p.put("thing/two/2.txt", "2\n")
        p.put("other", "file\n")
        p.git("add", "-A")
        p.git("commit", "-qm", "Things")
        chmod(p.top + "/thing", 0o700)
        let copy = try await p.make()
        try FileManager.default.removeItem(atPath: copy.root + "/thing")
        p.put("thing", "a file now\n", in: copy.root)
        unlink(copy.root + "/other")
        p.put("other/deep/x.txt", "x\n", in: copy.root)
        let before = p.state()
        let kept = try await p.keep(copy)
        #expect(p.text("thing") == "a file now\n" && p.text("other/deep/x.txt") == "x\n")
        _ = try await p.undo(kept)
        #expect(p.state() == before)
        // Something git ignores in that folder is the person's, and has nowhere to go.
        p.put("thing/debug.log", "mine\n")
        let more = p.state()
        #expect(await problem { try await p.keep(copy) } == .inTheWay([.init(path: "thing", why: .place)]))
        #expect(p.state() == more)
    }

    @Test func aNameThatOnlyChangesItsCapitals() async throws {
        let p = try GitProject()
        p.put("Readme.md", "read\n")
        p.put("Docs/a.md", "a\n")
        p.git("add", "-A")
        p.git("commit", "-qm", "Read")
        let copy = try await p.make()
        p.git(in: copy.root, "mv", "Readme.md", "README.md")
        p.git(in: copy.root, "mv", "Docs/a.md", "Docs/A.md")
        p.put("README.md", "read me\n", in: copy.root)
        let before = p.state()
        let kept = try await p.keep(copy)
        #expect(Disk.contents(p.top).contains("README.md") && !Disk.contents(p.top).contains("Readme.md") && p.text("README.md") == "read me\n" && Disk.contents(p.top + "/Docs") == ["A.md"])
        _ = try await p.undo(kept)
        #expect(p.state() == before)
        // Another file that happens to be there isn't the same one. On a disk that minds capitals there's room for both.
        guard Disk.look(p.top + "/readme.md") != .nothing else { return }
        let second = try await p.make("second")
        p.put("LICENSE", "agent\n", in: second.root)
        p.put("License", "mine\n")
        #expect(await problem { try await p.keep(second) } == .inTheWay([.init(path: "LICENSE", why: .exists)]))
    }

    /// A letter with its mark apart from it, as some programs write names, and a name that begins with a mark.
    @Test func namesWithMarksInThem() async throws {
        let p = try GitProject()
        let apart = "\u{0627}\u{0653}ب e\u{0301}.txt", mark = "صور/\u{064B}مجلد/\u{064E}ملف.txt"
        p.put(apart, "one\ntwo\n")
        p.put(mark, "one\n")
        p.git("add", "-A")
        p.git("commit", "-qm", "Marks")
        let copy = try await p.make()
        p.put(apart, "one\n2\n", in: copy.root)
        p.put(mark, "1\n", in: copy.root)
        p.put("صور/\u{064B}جديد/e\u{0301}.txt", "new\n", in: copy.root)
        unlink(copy.root + "/صور/ملف قديم.txt")
        let before = p.state()
        #expect(try await p.result(copy).files.count == 4)
        let kept = try await p.keep(copy)
        #expect(p.text(apart) == "one\n2\n" && p.text(mark) == "1\n" && p.text("صور/\u{064B}جديد/e\u{0301}.txt") == "new\n")
        #expect(p.git("status", "--porcelain").split(separator: "\n").count == 4)
        _ = try await p.undo(kept)
        #expect(p.state() == before)
        // The folder that begins with a mark is a link now: nothing is written through it.
        try FileManager.default.removeItem(atPath: p.top + "/صور/\u{064B}مجلد")
        p.put("\u{064E}ملف.txt", "one\n", in: p.dir.mkdir("elsewhere").path)
        symlink(p.dir.url.path + "/elsewhere", p.top + "/صور/\u{064B}مجلد")
        #expect(await problem { try await p.keep(copy) } == .inTheWay([.init(path: mark, why: .place)]))
        #expect("a/\u{064B}b/c".pathParts == ["a", "\u{064B}b", "c"] && "a/\u{064B}b".isInside("a") && !"ab".isInside("a") && !"a".isInside("a"))
    }

    @Test func aProjectThatOnlyHasSomeOfItsFolders() async throws {
        let p = try GitProject()
        p.put("api/server.ts", "serve\n")
        p.git("add", "-A")
        p.git("commit", "-qm", "Api")
        p.git("sparse-checkout", "set", "web")
        let copy = try await p.make()
        #expect(p.text("api/server.ts", in: copy.root) == nil && p.text("web/cart.ts", in: copy.root) != nil)
        #expect(try await p.result(copy).isEmpty)
        p.put("web/cart.ts", "agent\n", in: copy.root)
        p.put("api/new.ts", "new\n", in: copy.root)
        let before = p.state()
        let kept = try await p.keep(copy)
        #expect(kept.files == ["api/new.ts", "web/cart.ts"] && p.text("api/new.ts") == "new\n")
        _ = try await p.undo(kept)
        #expect(p.state() == before)
        #expect(await problem { try await p.remove(copy) } == .wouldLose([.files(["api/new.ts", "web/cart.ts"])]))
    }

    @Test func thePersonsOwnGitSettingsDontGetInTheWay() async throws {
        let p = try GitProject()
        for (key, value) in [("core.autocrlf", "input"), ("core.safecrlf", "true"), ("core.checkStat", "minimal"), ("diff.suppressBlankEmpty", "true"), ("diff.noprefix", "true"), ("diff.external", "false"),
                             ("color.ui", "always"), ("add.ignoreErrors", "true"), ("commit.gpgSign", "true"), ("status.short", "true"), ("core.splitIndex", "true"), ("diff.renames", "false"), ("merge.conflictStyle", "diff3")] { p.git("config", key, value) }
        p.git("config", "alias.worktree", "!false")
        let copy = try await p.make()
        p.put("a.txt", p.text("a.txt")!.replacingOccurrences(of: "line 5\n", with: "\n\n").replacingOccurrences(of: "line 6\n", with: "six\n"), in: copy.root)
        p.put("win.txt", "one\r\ntwo\r\n", in: copy.root)
        let out = try await p.result(copy)
        #expect(out.files.map(\.path) == ["a.txt", "win.txt"] && out.files[0].change.lines.contains(.init(.added, "six", 7)))
        let kept = try await p.keep(copy)
        #expect(p.text("win.txt") == "one\r\ntwo\r\n")
        _ = try await p.undo(kept)
        #expect(try await p.remove(copy, losing: .work).saved != nil)
    }

    @Test func lineEndsAndTheProjectsFiltersDontLookLikeChanges() async throws {
        let p = try GitProject()
        p.put(".gitattributes", "*.txt text eol=crlf\n*.sec filter=turn\n")
        p.put("win.txt", "one\r\ntwo\r\nthree\r\nfour\r\nfive\r\nsix\r\n")
        p.put("x.sec", "abc\n")
        p.git("config", "filter.turn.clean", "tr a-z b-za")
        p.git("config", "filter.turn.smudge", "tr b-za a-z")
        p.git("add", "-A")
        p.git("commit", "-qm", "Ends")
        #expect(p.git("show", "HEAD:x.sec") == "bcd")
        let copy = try await p.make()
        #expect(p.text("win.txt", in: copy.root) == p.text("win.txt") && p.text("x.sec", in: copy.root) == "bcd\n")
        p.put("win.txt", "ONE\r\ntwo\r\nthree\r\nfour\r\nfive\r\nsix\r\n", in: copy.root)
        unlink(copy.root + "/x.sec")
        p.put("win.txt", "one\r\ntwo\r\nthree\r\nfour\r\nfive\r\nSIX\r\n")
        let kept = try await p.keep(copy)
        #expect(kept.files.sorted() == ["win.txt", "x.sec"] && p.text("win.txt") == "ONE\r\ntwo\r\nthree\r\nfour\r\nfive\r\nSIX\r\n")
        _ = try await p.undo(kept)
        #expect(p.text("x.sec") == "abc\n")
        // How the project wants a kind of file joined, or not, counts.
        p.put(".git/info/attributes", "win.txt -merge\n")
        #expect(await problem { try await p.keep(copy) } == .inTheWay([.init(path: "win.txt", why: .changedToo)]))
    }

    @Test func oneAgentsResultAfterAnothers() async throws {
        let p = try GitProject()
        let one = try await p.make("one"), two = try await p.make("two")
        let text = p.text("a.txt")!, before = p.state()
        p.put("a.txt", text.replacingOccurrences(of: "line 2\n", with: "first\n"), in: one.root)
        p.put("b.txt", "same\n", in: one.root)
        p.put("a.txt", text.replacingOccurrences(of: "line 20\n", with: "second\n"), in: two.root)
        p.put("b.txt", "same\n", in: two.root)
        let first = try await p.keep(one), second = try await p.keep(two)
        #expect(second.files == ["a.txt"] && second.joined == ["a.txt"])
        // The first can't be taken out from under the second.
        #expect(await problem { try await p.undo(first) } == .inTheWay([.init(path: "a.txt", why: .changedSince)]))
        #expect(p.text("a.txt")?.contains("first\n") == true && p.text("a.txt")?.contains("second\n") == true)
        _ = try await p.undo(second)
        _ = try await p.undo(first)
        #expect(p.state() == before)
        // What the person has already is nothing to bring.
        p.put("b.txt", "same\n")
        p.put("a.txt", text.replacingOccurrences(of: "line 2\n", with: "first\n"))
        let nothing = try await p.keep(one)
        #expect(nothing.files.isEmpty)
        #expect(await words { try await p.keep(try await p.make("three")) } == "Nothing was changed in this copy.")
    }

    @Test func undoLeavesWhatChangedSince() async throws {
        let p = try GitProject()
        let copy = try await p.make()
        p.put("a.txt", "agent\n", in: copy.root)
        p.put("new.txt", "agent\n", in: copy.root)
        unlink(copy.root + "/run.sh")
        let kept = try await p.keep(copy)
        p.put("new.txt", "agent, and me\n")
        p.put("run.sh", "back\n")
        let now = p.state()
        #expect(await problem { try await p.undo(kept) } == .inTheWay([.init(path: "new.txt", why: .changedSince), .init(path: "run.sh", why: .changedSince)]))
        #expect(p.state() == now)
        // Saved again without a change, as editors do: that's no change.
        p.put("new.txt", "agent\n")
        unlink(p.top + "/run.sh")
        p.git("add", "-A")
        p.git("commit", "-qm", "Keep it")
        _ = try await p.undo(kept)
        #expect(p.git("status", "--porcelain").split(separator: "\n").count == 3 && p.text("new.txt") == nil)
    }

    @Test func aStopAnywhereLeavesAllOrNothing() async throws {
        let p = try GitProject()
        p.put("folder/only.txt", "only\n")
        p.git("add", "-A")
        p.git("commit", "-qm", "Folder")
        let copy = try await p.make()
        try changeEverything(p, copy)
        unlink(copy.root + "/folder/only.txt")
        p.put("a.txt", "mine\n" + p.text("a.txt")!)
        // Undoing dates files anew, so what's compared is what's in them.
        let before = p.state(), git = p.gitState()
        for isUndo in [false, true] {
            var kept: ProjectCopy.Kept?
            if isUndo { kept = try await p.keep(copy) }
            let start = p.state()
            var stopAt = 0, isDone = false
            while !isDone, stopAt < 200 {
                let counter = Counter(stopAt)
                do {
                    if let kept { _ = try await ProjectCopy.undo(kept, environment: p.environment) { try counter.step() } } else { _ = try await ProjectCopy.keep(copy, in: nil, environment: p.environment) { try counter.step() } }
                    isDone = true
                } catch is FileExchange.Unplugged {
                    // Lanes starts again.
                    try await ProjectCopy.mend(p.url, environment: p.environment)
                    #expect(p.state() == start && p.gitState() == git, "stopped at \(stopAt), undo: \(isUndo)")
                    #expect(Disk.contents(p.top + "/.git/lanes/kept").count == (isUndo ? 1 : 0))
                }
                stopAt += 5
            }
            #expect(stopAt > 25)
            if isUndo { #expect(p.state() == before) } else { p.git("checkout", "-q", "--", "."); p.git("clean", "-qfd"); p.put("a.txt", "mine\n" + p.text("a.txt")!); #expect(p.state() == before) }
            try? FileManager.default.removeItem(atPath: p.top + "/.git/lanes")
        }
    }

    @Test func aStopWhilePuttingBackIsPutRightToo() async throws {
        let p = try GitProject()
        let root = p.dir.mkdir("files").path, stores = p.dir.mkdir("stores").path
        for name in ["change", "go", "deep/go"] { p.put(name, "old \(name)\n", in: root) }
        let start = p.state(root)
        func exchange(_ stopAt: Int) throws -> FileExchange {
            let store = stores + "/x"
            try? FileManager.default.removeItem(atPath: store)
            mkdir(store, 0o700)
            var steps: [FileExchange.Step] = []
            for (n, (path, text)) in [("change", "new"), ("go", nil), ("deep/go", nil), ("made/new", "new")].enumerated() {
                if let text { p.put("new-\(n)", text, in: store) }
                steps.append(.init(path: path, before: try .of(root + "/" + path), after: try .of(store + "/new-\(n)")))
            }
            var exchange = FileExchange(store: store, root: root, steps: steps)
            let counter = Counter(stopAt)
            exchange.before = { try counter.step() }
            return exchange
        }
        for stopAt in 0..<20 {
            var again = 0, isMended = false
            while !isMended, again < 20 {
                var one = try exchange(stopAt)
                do { try one.run() } catch is FileExchange.Unplugged {} catch { Issue.record(error); return }
                guard one.record.phase != .done else { #expect(stopAt > 8); return }
                // Putting back is itself cut off, and a second start finds what it had done.
                let counter = Counter(again)
                do { try FileExchange.mend(stores, in: root) { try counter.step() }; isMended = true } catch is FileExchange.Unplugged { try FileExchange.mend(stores, in: root) }
                #expect(p.state(root) == start, "stopped at \(stopAt), and again at \(again)")
                #expect(Disk.contents(stores).isEmpty)
                again += 1
            }
        }
    }

    /// Between the stop and the next start, someone worked in the half that was there.
    @Test func whatWasChangedAfterAStopIsNeverWrittenOver() async throws {
        let p = try GitProject()
        let root = p.dir.mkdir("files").path, stores = p.dir.mkdir("stores").path, store = stores + "/x"
        for name in ["edited", "gone", "restored", "taken", "taken again"] { p.put(name, "old \(name)\n", in: root) }
        mkdir(store, 0o700)
        var steps: [FileExchange.Step] = []
        for (n, (path, text)) in [("edited", "new"), ("gone", "new"), ("made", "new"), ("restored", "new"), ("taken", nil), ("taken again", nil), ("last", "new")].enumerated() {
            if let text { p.put("new-\(n)", text, in: store) }
            steps.append(.init(path: path, before: try .of(root + "/" + path), after: try .of(store + "/new-\(n)")))
        }
        var exchange = FileExchange(store: store, root: root, steps: steps)
        exchange.before = { if Disk.look(root + "/last") != .nothing { throw FileExchange.Unplugged() } }
        #expect(throws: FileExchange.Unplugged.self) { try exchange.run() }
        #expect(p.text("edited", in: root) == "new" && Disk.look(root + "/taken") == .nothing)
        p.put("edited", "mine", in: root)
        unlink(root + "/gone")
        p.put("made", "mine too", in: root)
        unlink(root + "/restored")
        p.put("restored", "old restored\n", in: root)
        p.put("taken", "another", in: root)
        #expect(throws: ProjectCopy.Problem.cannot("Bringing changes into the project stopped halfway, and “made”, “edited” and “taken” were changed since. The rest is as it was. The files from before are in \(store).")) { try FileExchange.mend(stores, in: root) }
        #expect(["edited", "gone", "made", "restored", "taken", "taken again", "last"].map { p.text($0, in: root) } == ["mine", "old gone\n", "mine too", "old restored\n", "another", "old taken again\n", nil])
        #expect(Set(Disk.contents(store).filter { $0.hasPrefix("old") }.compactMap { p.text($0, in: store) }).isSuperset(of: ["old edited\n", "old taken\n"]))
        // Said once; then it's the person's to look at.
        try FileExchange.mend(stores, in: root)
        #expect(p.text("edited", in: root) == "mine" && Disk.look(store) == .folder)
    }

    /// Someone saves a file in the instant between the look at it and the move.
    /// A project from someone else can come with anything in its git folder, a half-done exchange too.
    @Test func whatAProjectSaysWasHalfDoneOnlyConcernsItself() async throws {
        let p = try GitProject(), store = p.top + "/.git/lanes/kept/x"
        p.put(".zshrc", "mine\n", in: p.dir.url.path)
        p.put("old-0", "theirs\n", in: store)
        p.put("old-1", "theirs\n", in: store)
        func record(_ steps: [String], root: String) throws {
            let sight = try #require(try FileExchange.Sight.of(store + "/old-0")), gone = FileExchange(store: store, root: root, steps: steps.map { .init(path: $0, before: sight, after: nil) })
            try JSONEncoder().encode(gone.record).write(to: URL(fileURLWithPath: store + "/record.json"))
        }
        try record(["../.bashrc", "a/../../.zprofile"], root: p.top)
        try await ProjectCopy.mend(p.url, environment: p.environment)
        try record([".profile"], root: p.dir.url.path)
        try? await ProjectCopy.mend(p.url, environment: p.environment)
        #expect(Set(Disk.contents(p.dir.url.path)) == ["home", "project", ".zshrc"] && p.text(".zshrc", in: p.dir.url.path) == "mine\n")
    }

    /// Lanes clears up in a folder of its own there. A project can come with a link in its place, to a folder of the person's.
    @Test func aLinkWhereLanesKeepsThingsIsntFollowed() async throws {
        let p = try GitProject(), mine = p.dir.mkdir("mine").path
        p.put("notes/one.txt", "mine\n", in: mine)
        p.put("two.txt", "mine\n", in: mine)
        let copy = try await p.make()
        p.put("a.txt", "agent\n", in: copy.root)
        try FileManager.default.createDirectory(atPath: p.top + "/.git/lanes", withIntermediateDirectories: true)
        symlink(mine, p.top + "/.git/lanes/kept")
        #expect(await words { try await p.keep(copy) }.contains("is a link"))
        #expect(await words { try await ProjectCopy.mend(p.url, environment: p.environment) }.contains("is a link"))
        #expect(Set(Disk.contents(mine)) == ["notes", "two.txt"])
        unlink(p.top + "/.git/lanes/kept")
        rmdir(p.top + "/.git/lanes")
        _ = p.dir.mkdir("mine/kept")
        p.put("kept/three.txt", "mine\n", in: mine)
        symlink(mine, p.top + "/.git/lanes")
        #expect(await words { try await p.keep(copy) }.contains("is a link"))
        #expect(await words { try await ProjectCopy.mend(p.url, environment: p.environment) }.contains("is a link"))
        #expect(p.text("kept/three.txt", in: mine) == "mine\n" && Set(Disk.contents(mine)) == ["notes", "two.txt", "kept"])
        unlink(p.top + "/.git/lanes")
        #expect(try await p.keep(copy).files == ["a.txt"])
    }

    /// Nor does it reach through a link in the project to change a folder outside it.
    @Test func mendingDoesntReachThroughALink() async throws {
        let p = try GitProject(), store = p.top + "/.git/lanes/kept/x", mine = p.dir.mkdir("mine").path
        _ = p.dir.mkdir("mine/empty")
        symlink(mine, p.top + "/out")
        p.put("old-0", "theirs\n", in: store)
        let sight = try #require(try FileExchange.Sight.of(store + "/old-0"))
        var record = FileExchange(store: store, root: p.top, steps: [.init(path: "out/new/x", before: sight, after: nil)]).record
        (record.made, record.emptied) = (["out/empty"], ["out": 0o777, "out/empty": 0o777])
        try JSONEncoder().encode(record).write(to: URL(fileURLWithPath: store + "/record.json"))
        try? await ProjectCopy.mend(p.url, environment: p.environment)
        var s = stat()
        #expect(stat(mine, &s) == 0 && s.st_mode & 0o777 != 0o777)
        #expect(Disk.contents(mine) == ["empty"])
    }

    @Test func aFileSavedAtTheSameMomentIsntLost() async throws {
        let p = try GitProject()
        let copy = try await p.make()
        p.put("a.txt", "agent\n", in: copy.root)
        p.put("run.sh", "agent\n", in: copy.root)
        unlink(copy.root + "/web/cart.ts")
        p.put("made.txt", "agent\n", in: copy.root)
        p.put("zz.txt", "agent\n", in: copy.root)
        let before = p.state()
        for (path, text) in [("a.txt", "person\n"), ("run.sh", "person\n"), ("web/cart.ts", "person\n"), ("made.txt", "person\n"), ("zz.txt", "person\n")] {
            for stopAt in stride(from: 5, to: 18, by: 2) {
                let counter = Counter(stopAt), here = p.state()
                let said = await problem {
                    try await ProjectCopy.keep(copy, in: nil, environment: p.environment) {
                        do { try counter.step() } catch { p.put(path, text) }
                    }
                }
                if said == nil {
                    // It was saved after its file had its turn: both are there, one after the other.
                    #expect(p.text(path) == text || counter.count <= stopAt)
                    for name in ["a.txt", "run.sh", "web/cart.ts"] { p.git("checkout", "-q", "--", name) }
                    for name in ["made.txt", "zz.txt"] { unlink(p.top + "/" + name) }
                } else {
                    // Everything else is as it was, and the person's words are there.
                    var expected = here
                    expected[path] = p.state()[path]
                    #expect(p.text(path) == text && p.state() == expected, "\(path) at \(stopAt): \(said?.localizedDescription ?? "")")
                    if before[path] == nil { unlink(p.top + "/" + path) } else { p.git("checkout", "-q", "--", path) }
                }
                #expect(p.state() == before)
            }
        }
    }

    @Test func itWaitsForAnAgentThatStillWrites() async throws {
        let p = try GitProject()
        let copy = try await p.make(), before = p.state()
        p.put("a.txt", "agent\n", in: copy.root)
        let counter = Counter(0)
        #expect(await words {
            try await ProjectCopy.keep(copy, in: nil, environment: p.environment) { do { try counter.step() } catch { p.put("second.txt", "more\n", in: copy.root) } }
        } == "The agent is still changing files in this copy. Wait until it's done.")
        #expect(p.state() == before && Disk.contents(p.top + "/.git/lanes/kept").isEmpty)
        // In the middle of a rebase of its own, its files are only part of its work.
        p.put(".git/worktrees/task/rebase-merge/x", "")
        #expect(await words { try await p.keep(copy) } == "A rebase isn't finished in the copy, so its work isn't whole yet.")
        #expect(try await p.result(copy).underWay == "A rebase")
    }

    @Test func gitAtWorkAndOtherProjectsAreLeftAlone() async throws {
        let p = try GitProject(), other = try GitProject()
        let copy = try await p.make()
        p.put("a.txt", "agent\n", in: copy.root)
        #expect(await words { try await p.keep(copy, in: other.top) } == "“project” isn't the project this copy was made from.")
        #expect(await words { try await p.keep(copy, in: copy.root) } == "This is the copy itself.")
        p.put(".git/index.lock", "")
        #expect(await words { try await p.keep(copy) } == "Git is busy in your project. Try again in a moment.")
        unlink(p.top + "/.git/index.lock")
        let lock = try ExchangeLock(try await GitPlace.at(p.top, p.environment))
        #expect(await words { try await p.keep(copy) } == "Another result is being brought into this project right now. Try again in a moment.")
        lock.release()
        let kept = try await p.keep(copy)
        #expect(kept.files == ["a.txt"])
        // A file that can't be changed: nothing is.
        _ = try await p.undo(kept)
        p.put("run.sh", "agent\n", in: copy.root)
        chflags(p.top + "/run.sh", UInt32(UF_IMMUTABLE))
        let before = p.state()
        #expect(await words { try await p.keep(copy) } == "Lanes isn't allowed to write there. Nothing was changed.")
        chflags(p.top + "/run.sh", 0)
        #expect(p.state() == before)
    }

    @Test func aWorktreeClaudeCodeMadeCanBeLookedAtAndKept() async throws {
        let p = try GitProject()
        p.git("worktree", "add", "-q", "-b", "worktree-theirs", ".claude/worktrees/theirs")
        let root = p.top + "/.claude/worktrees/theirs"
        p.put("a.txt", "claude\n", in: root)
        p.git(in: root, "commit", "-qam", "Claude's")
        p.put("b.txt", "more\n", in: root)
        let copy = try await ProjectCopy.existing(at: URL(fileURLWithPath: root), project: p.url, environment: p.environment)
        #expect(copy.name == "theirs" && copy.start == p.git("rev-parse", "HEAD") && copy.branch == "worktree-theirs")
        #expect(try await p.result(copy).files.map(\.path) == ["a.txt", "b.txt"])
        #expect(try await p.keep(copy).files == ["a.txt", "b.txt"])
        #expect(await words { try await p.remove(copy, losing: [.work, .commits]) } == "Lanes didn't make the copy “theirs”, so it leaves it alone.")
        #expect(p.text("b.txt", in: root) == "more\n")
    }
}

/// Counts what's about to happen, and stops it at one point.
final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private let stopAt: Int
    private(set) var count = 0

    init(_ stopAt: Int) { self.stopAt = stopAt }

    func step() throws {
        lock.lock()
        defer { lock.unlock(); count += 1 }
        if count == stopAt { throw FileExchange.Unplugged() }
    }
}
