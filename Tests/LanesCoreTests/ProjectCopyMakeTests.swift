import Foundation
import Testing
@testable import LanesCore

@Suite("A copy of the project: making one", .serialized) struct ProjectCopyMakeTests {
    @Test func aCopyIsWhereClaudeCodePutsItsOwnAndThePersonsGitDoesntShowIt() async throws {
        let p = try GitProject()
        p.put(".git/hooks/post-checkout", "#!/bin/sh\ntouch '\(p.top)/hook-ran'\n")
        chmod(p.top + "/.git/hooks/post-checkout", 0o755)
        let before = p.state(), git = p.gitState()
        let copy = try await p.make("Fix the cart, please (Codex)")
        #expect(copy.name == "Fix-the-cart-please-Codex")
        #expect(copy.root == p.top + "/.claude/worktrees/" + copy.name && copy.folder == copy.root && copy.project == p.top)
        #expect(copy.branch == "worktree-" + copy.name && p.git(in: copy.root, "symbolic-ref", "--short", "HEAD") == copy.branch)
        #expect(copy.start == p.git("rev-parse", "HEAD") && copy.notes.isEmpty)
        #expect(p.state(copy.root) == before)
        // The person's checkout is as it was, and git has nothing to say about the copy.
        var after = p.state()
        after[".claude/"] = nil
        #expect(after == before && p.gitState() == git && p.git("status", "--porcelain") == "")
        #expect(p.git("worktree", "list", "--porcelain").contains("locked Lanes made this copy"))
        // The next with this name gets a number, and the private list isn't written again.
        let second = try await p.make("Fix the cart, please (Codex)")
        #expect(second.name == copy.name + "-2" && second.branch == copy.branch + "-2")
        #expect(p.text(".git/info/exclude")?.components(separatedBy: "/.claude/worktrees/").count == 2)
        #expect(try await ProjectCopy.all(of: p.url, environment: p.environment) == [copy, second])
        // What it takes to carry on after Lanes was closed.
        #expect(try JSONDecoder().decode(ProjectCopy.self, from: JSONEncoder().encode(copy)) == copy)
    }

    @Test func whenItsIgnoredAlreadyNothingIsWritten() async throws {
        let p = try GitProject()
        p.put(".gitignore", ".claude/worktrees/\n")
        p.git("commit", "-qam", "Ignore copies")
        let exclude = p.text(".git/info/exclude")
        _ = try await p.make()
        #expect(p.text(".git/info/exclude") == exclude && p.git("status", "--porcelain") == "")
    }

    @Test func inAFolderOfTheProjectTheAgentWorksInTheSameFolder() async throws {
        let p = try GitProject()
        let copy = try await p.make(of: p.top + "/web")
        #expect(copy.folder == copy.root + "/web" && copy.project == p.top && p.text("cart.ts", in: copy.folder) != nil)
        // One git doesn't know yet.
        p.put("جديد/x.txt", "x")
        let new = try await p.make(of: p.top + "/جديد")
        #expect(Disk.look(new.folder) == .folder && new.notes == [.uncommitted(1)])
        #expect(try await p.result(new).isEmpty)
    }

    @Test func fromAWorktreeItBeginsThereAndIsPutInTheMainFolder() async throws {
        let p = try GitProject()
        p.git("worktree", "add", "-q", "-b", "side", p.dir.url.path + "/side")
        let side = p.dir.url.path + "/side"
        p.put("side.txt", "side\n", in: side)
        p.git(in: side, "add", "-A")
        p.git(in: side, "commit", "-qm", "Side")
        let copy = try await p.make(of: side)
        #expect(copy.root == p.top + "/.claude/worktrees/task" && copy.project == side && p.text("side.txt", in: copy.root) == "side\n")
        p.put("side.txt", "better\n", in: copy.root)
        let main = p.state()
        let kept = try await p.keep(copy)
        #expect(p.text("side.txt", in: side) == "better\n" && p.state() == main && kept.project == side)
        _ = try await p.undo(kept)
        #expect(p.text("side.txt", in: side) == "side\n")
        // One made from a copy isn't inside it: removing the first would take it along.
        let inner = try await p.make("inner", of: copy.root)
        #expect(inner.root == p.top + "/.claude/worktrees/inner" && inner.project == copy.root)
    }

    @Test func onNoBranchAndInTheMiddleOfARebaseItStillBegins() async throws {
        let p = try GitProject()
        p.git("checkout", "-q", "--detach")
        let copy = try await p.make()
        #expect(copy.start == p.git("rev-parse", "HEAD"))
        p.put("a.txt", "mine\n")
        p.git("commit", "-qam", "Mine")
        p.git("branch", "mine")
        p.git("checkout", "-q", "main")
        p.put("a.txt", "theirs\n")
        p.git("commit", "-qam", "Theirs")
        p.git("rebase", "mine")
        #expect(p.git("status").contains("rebas"))
        let during = try await p.make("during")
        #expect(during.start == p.git("rev-parse", "HEAD") && p.text("a.txt", in: during.root) == "mine\n")
        p.put("a.txt", "agent\n", in: during.root)
        let before = p.state(), git = p.gitState()
        #expect(await words { try await p.keep(during) } == "A rebase is under way in your project. Finish it or stop it, then try again.")
        #expect(p.state() == before && p.gitState() == git)
    }

    @Test func whatCantBeCopiedIsSaidPlainly() async throws {
        let p = try GitProject(commit: false)
        #expect(await words { try await p.make() } == "This project has no commits yet, and a copy begins from one. Commit something first, then try again.")
        #expect(p.state().isEmpty)
        let plain = p.dir.mkdir("plain").path
        #expect(await words { try await p.make(of: plain) } == "This folder isn't in a git project, so a copy can't be made of it.")
        #expect(await words { try await p.make(of: plain + "/gone") } == "The folder “gone” isn't there any more.")
        p.run(["init", "-q", "--bare", "bare.git"], in: p.dir.url.path)
        #expect(await words { try await p.make(of: p.dir.url.path + "/bare.git") } == "This is git's own folder, without the project's files.")
        var none = p.environment
        none["PATH"] = "/nowhere"
        #expect((try? await ProjectGit.find(none, in: "/"))?.program.hasSuffix("/git") == true)
    }

    @Test func aLinkInThePlaceOfCopiesIsntFollowed() async throws {
        let p = try GitProject()
        let elsewhere = p.dir.mkdir("elsewhere").path
        mkdir(p.top + "/.claude", 0o755)
        symlink(elsewhere, p.top + "/.claude/worktrees")
        #expect(await words { try await p.make() } == "“.claude/worktrees” in this project is a link or a file, so a copy can't be put there.")
        #expect(Disk.contents(elsewhere).isEmpty)
    }

    @Test func theNameIsAlwaysOneNobodyHas() async throws {
        #expect(["Fix: the cart", "إصلاح السلة", "../../etc", "a..b", "-x-", "v1.2.lock", "", String(repeating: "long ", count: 40)].map(ProjectCopy.slug) == [
            "Fix-the-cart", "copy", "etc", "a.b", "x", "v1.2", "copy", String(String(repeating: "long-", count: 40).prefix(56)),
        ])
        let p = try GitProject()
        // A branch, a branch in a folder of that name, a folder, and a worktree whose folder is gone.
        p.git("branch", "worktree-task")
        p.git("branch", "worktree-task-2/inside")
        p.put(".claude/worktrees/task-3/mine.txt", "mine")
        p.git("worktree", "add", "-q", "-b", "other", ".claude/worktrees/task-4")
        try FileManager.default.removeItem(atPath: p.top + "/.claude/worktrees/task-4")
        #expect(try await p.make().name == "task-5")
        #expect(p.text(".claude/worktrees/task-3/mine.txt") == "mine")
        // Several agents are sent off at once.
        let names = try await withThrowingTaskGroup(of: String.self) { group in
            for _ in 0..<6 { group.addTask { try await p.make("all").name } }
            return try await group.reduce(into: Set<String>()) { $0.insert($1) }
        }
        #expect(names == ["all", "all-2", "all-3", "all-4", "all-5", "all-6"])
        #expect(p.git("status", "--porcelain") == "")
    }

    @Test func fromTheMainBranchOnline() async throws {
        let p = try GitProject()
        #expect(try await p.make("none", base: .fresh).notes == [.fromHere])
        p.run(["clone", "-q", "--bare", p.top, "online.git"], in: p.dir.url.path)
        p.git("remote", "add", "origin", p.dir.url.path + "/online.git")
        let first = p.git("rev-parse", "HEAD")
        p.put("a.txt", "not pushed\n")
        p.git("commit", "-qam", "Not pushed")
        // Never fetched: it asks which branch is the main one, and fetches it.
        let copy = try await p.make("fresh", base: .fresh)
        #expect(copy.start == first && copy.notes.isEmpty && p.text("a.txt", in: copy.root) != "not pushed\n")
        #expect(p.run(["config", "--get-regexp", "branch\\."], in: p.top).out == "")
        // It was fetched just now, so the remote isn't asked again: it's gone, and nothing is said.
        try FileManager.default.removeItem(at: p.dir.path("online.git"))
        #expect(try await p.make("again", base: .fresh).notes.isEmpty)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -100_000)], ofItemAtPath: p.top + "/.git/FETCH_HEAD")
        let old = try await p.make("old", base: .fresh)
        #expect(old.start == first && old.notes == [.notFetched])
        #expect(try await p.make("here").start == p.git("rev-parse", "HEAD"))
    }

    @Test func filesTheProjectNeedsComeAlong() async throws {
        let p = try GitProject()
        p.put(".gitignore", "node_modules/\n.env*\n*.log\nconfig/\nvendor/\n.claude/\n/own/\n")
        p.put(".worktreeinclude", "# secrets\n.env\n.env.local\nconfig/secrets.json\nvendor/**/config.json\n**/keys/*.pem\nown/*\n!own/skip.txt\nnotes.txt\n.claude/\n")
        p.git("add", "-A")
        p.git("commit", "-qm", "Include")
        p.put(".env", "A=1")
        p.put("web/.env.local", "B=2")
        p.put(".env.other", "no")
        p.put("notes.txt", "not ignored, so it stays")
        p.put("node_modules/pkg/.env", "no")
        p.put("node_modules/keys/a.pem", "no")
        p.put("config/secrets.json", "{}")
        p.put("config/other.json", "no")
        p.put("vendor/a/b/config.json", "{}")
        p.put("vendor/a/b/code.js", "no")
        p.put("own/keep ملف.txt", "yes")
        p.put("own/skip.txt", "no")
        p.put(".claude/settings.local.json", "{}")
        symlink("keep ملف.txt", p.top + "/own/link")
        let first = try await p.make("first")
        p.put("big.txt", "in the first copy only", in: first.root)
        let copy = try await p.make()
        let all = Set(p.state(copy.root, folders: false).keys), tracked = Set(p.git("-c", "core.quotePath=false", "ls-files").split(separator: "\n").map(String.init))
        #expect(all.subtracting(tracked) == [".env", "web/.env.local", "config/secrets.json", "vendor/a/b/config.json", "own/keep ملف.txt", "own/link", ".claude/settings.local.json"])
        #expect(p.text("web/.env.local", in: copy.root) == "B=2")
        #expect(try await p.result(copy).isEmpty)
        // It's the copy's own: writing there doesn't reach the person's.
        p.put(".env", "A=2", in: copy.root)
        #expect(p.text(".env") == "A=1")
        #expect(try await p.result(copy).leftOut == [.ignored([".env"])])
        // Something the copy has of its own isn't written over.
        #expect(["**/x/y", "a/b", "/a/", "*/c", "**/y"].map { WorktreeInclude.reaches($0, into: "a/x") } == [true, false, false, false, false])
        #expect(WorktreeInclude.reaches("*/x/c", into: "a/x") && WorktreeInclude.reaches("a/**", into: "a/x") && !WorktreeInclude.reaches("x", into: "a/x"))
    }

    @Test func aProjectsOwnProgramsDontRunForACopy() async throws {
        let p = try GitProject()
        p.put(".gitattributes", "*.secret filter=mine\n*.big filter=theirs\n")
        p.put("x.secret", "plain\n")
        p.put("x.big", "small\n")
        p.git("add", "-A")
        p.git("commit", "-qm", "Attributes")
        p.git("config", "filter.mine.smudge", "touch '\(p.top)/filter-ran'; cat")
        p.git("config", "filter.mine.clean", "touch '\(p.top)/filter-ran'; cat")
        p.git("config", "filter.mine.required", "true")
        // The person's own, for all projects, does.
        p.run(["config", "--file", p.dir.url.path + "/home/gitconfig", "filter.theirs.smudge", "tr a-z A-Z"], in: p.top)
        p.run(["config", "--file", p.dir.url.path + "/home/gitconfig", "filter.theirs.clean", "tr A-Z a-z"], in: p.top)
        p.git("config", "core.fsmonitor", "touch '\(p.top)/monitor-ran'; false")
        let copy = try await p.make()
        #expect(copy.notes == [.unfiltered(["mine"])])
        #expect(p.text("x.secret", in: copy.root) == "plain\n" && p.text("x.big", in: copy.root) == "SMALL\n")
        p.put("x.secret", "changed\n", in: copy.root)
        #expect(try await p.result(copy).files.map(\.path) == ["x.secret"])
        #expect(p.text("filter-ran") == nil && p.text("monitor-ran") == nil)
    }

    @Test func aProjectsOwnProgramsDontRunToGoOnlineEither() async throws {
        let p = try GitProject()
        p.run(["clone", "-q", "--bare", p.top, "online.git"], in: p.dir.url.path)
        p.git("remote", "add", "origin", p.dir.url.path + "/online.git")
        p.git("fetch", "-q")
        p.git("remote", "set-head", "origin", "main")
        let ran = p.dir.url.path + "/ran"
        func old() throws { try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -100_000)], ofItemAtPath: p.top + "/.git/FETCH_HEAD") }
        try old()
        p.git("config", "remote.origin.uploadpack", "touch '\(ran)'; git-upload-pack")
        #expect(try await p.make("a", base: .fresh).notes == [.notFetched])
        p.git("config", "--unset", "remote.origin.uploadpack")
        p.git("config", "core.sshCommand", "touch '\(ran)'; ssh")
        p.git("remote", "set-url", "origin", "ssh://nowhere.invalid/x.git")
        #expect(try await p.make("b", base: .fresh).notes == [.notFetched])
        p.git("config", "--unset", "core.sshCommand")
        p.git("config", "protocol.ext.allow", "always")
        p.git("remote", "set-url", "origin", "ext::sh -c touch% \(ran)")
        #expect(try await p.make("c", base: .fresh).notes == [.notFetched])
        // Its own way out to the internet could read along with the person's sign-in there.
        p.git("remote", "set-url", "origin", p.dir.url.path + "/online.git")
        p.git("config", "http.https://nowhere.invalid.sslVerify", "false")
        #expect(try await p.make("d", base: .fresh).notes == [.notFetched])
        p.git("config", "--remove-section", "http.https://nowhere.invalid")
        #expect(!FileManager.default.fileExists(atPath: ran))
        // git asks a program about the objects it has from another project.
        p.put("new.txt", "new\n")
        p.git("add", "new.txt")
        p.git("commit", "-qm", "New")
        p.git("push", "-q", p.dir.url.path + "/online.git", "main")
        p.run(["clone", "-q", "--bare", p.top, "other.git"], in: p.dir.url.path)
        p.git("reset", "-q", "--hard", "HEAD~1")
        p.put(".git/objects/info/alternates", p.dir.url.path + "/other.git/objects\n")
        p.git("config", "core.alternateRefsCommand", "touch '\(ran)'; true")
        try old()
        let copy = try await p.make("e", base: .fresh)
        #expect(copy.notes == [] && p.text("new.txt", in: copy.root) == "new\n")
        #expect(!FileManager.default.fileExists(atPath: ran))
    }

    /// Before the project's settings are looked at, git doesn't go online at all, also not for a file it's missing.
    @Test func gitStaysHereUntilTheProjectsSettingsAreKnown() async throws {
        let p = try GitProject(), place = try await GitPlace.at(p.top, p.environment)
        #expect(place.git.environment["GIT_ALLOW_PROTOCOL"] == "none" && place.git.environment["GIT_NO_LAZY_FETCH"] == "1")
        let known = try await place.quiet(filters: false)
        #expect(known.git.environment["GIT_ALLOW_PROTOCOL"] == nil && known.git.environment["GIT_NO_LAZY_FETCH"] == nil)
        p.git("config", "credential.helper", "!false")
        let theirs = try await place.quiet(filters: false)
        #expect(theirs.git.environment["GIT_ALLOW_PROTOCOL"] == "none" && theirs.git.environment["GIT_LFS_SKIP_SMUDGE"] == "1")
    }

    /// Git LFS is the person's own, and runs programs that a project's settings name.
    @Test func gitLFSDoesntRunTheProjectsProgramsForACopy() async throws {
        let p = try GitProject(), theirs = p.dir.url.path + "/home/gitconfig"
        p.put(".gitattributes", "*.big filter=lfs\n")
        p.put("x.big", "small\n")
        p.git("add", "-A")
        p.git("commit", "-qm", "Attributes")
        p.run(["config", "--file", theirs, "filter.lfs.smudge", "tr a-z A-Z"], in: p.top)
        p.run(["config", "--file", theirs, "filter.lfs.clean", "tr A-Z a-z"], in: p.top)
        let first = try await p.make("a")
        #expect(first.notes == [] && p.text("x.big", in: first.root) == "SMALL\n")
        for key in ["lfs.customtransfer.x.path", "lfs.extension.x.smudge"] {
            p.git("config", key, "/bin/sh")
            let copy = try await p.make("b")
            #expect(copy.notes == [.unfiltered(["lfs"])] && p.text("x.big", in: copy.root) == "small\n")
            #expect(try await p.result(copy).isEmpty)
            p.git("config", "--unset", key)
        }
    }

    /// A signature is checked by a program, which a project's settings can name.
    @Test func lookingAtACopyChecksNoSignatures() async throws {
        let p = try GitProject(), ran = p.dir.url.path + "/ran"
        p.put("commit", "tree \(p.git("rev-parse", "HEAD^{tree}"))\nauthor a <a@x> 1700000000 +0000\ncommitter a <a@x> 1700000000 +0000\ngpgsig -----BEGIN PGP SIGNATURE-----\n \n iQ\n -----END PGP SIGNATURE-----\n\nSigned\n", in: p.dir.url.path)
        p.git("update-ref", "HEAD", p.git("hash-object", "-t", "commit", "-w", p.dir.url.path + "/commit"))
        p.git("worktree", "add", "-q", "-b", "worktree-theirs", ".claude/worktrees/theirs")
        p.put("program", "#!/bin/sh\ntouch '\(ran)'\n", in: p.dir.url.path)
        chmod(p.dir.url.path + "/program", 0o755)
        p.git("config", "log.showSignature", "true")
        p.git("config", "gpg.program", p.dir.url.path + "/program")
        _ = try await ProjectCopy.existing(at: URL(fileURLWithPath: p.top + "/.claude/worktrees/theirs"), project: p.url, environment: p.environment)
        #expect(!FileManager.default.fileExists(atPath: ran))
    }

    @Test func aHomeFolderKeptInGitIsLeftAlone() async throws {
        let p = try GitProject(), home = p.dir.url.path + "/home"
        try p.start(home)
        p.git(in: home, "add", "-A")
        p.git(in: home, "commit", "-qm", "Dotfiles")
        #expect(await words { try await p.make(of: home) }.contains("your whole home folder"))
        #expect(Disk.look(home + "/.claude") == .nothing)
    }

    @Test func aProjectThatSaysItsFilesAreElsewhereIsLeftAlone() async throws {
        let p = try GitProject()
        p.put("mine.txt", "mine\n", in: p.dir.url.path)
        p.git("config", "core.worktree", p.dir.url.path)
        #expect(await words { try await p.make() }.contains("its files are in another folder"))
        #expect(Set(Disk.contents(p.dir.url.path)) == ["home", "project", "mine.txt"])
        // Another project of the person's, too.
        let other = p.dir.url.path + "/other"
        try p.start(other)
        p.git("config", "core.worktree", other)
        #expect(await words { try await p.make() }.contains("its files are in another folder"))
        #expect(Disk.contents(other) == [".git"])
    }

    /// Its git folder can be somewhere else (`git init --separate-git-dir`), and says so in a file.
    @Test func aProjectWithItsGitFolderElsewhere() async throws {
        let p = try GitProject()
        p.git("init", "-q", "--separate-git-dir", p.dir.url.path + "/elsewhere.git")
        let copy = try await p.make()
        #expect(p.text("run.sh", in: copy.root) == p.text("run.sh"))
    }

    @Test func oneThatCantBeFinishedLeavesNothingBehind() async throws {
        let p = try GitProject()
        p.put(".gitattributes", "*.png filter=broken\n")
        p.git("add", "-A")
        p.git("commit", "-qm", "Attributes")
        p.run(["config", "--file", p.dir.url.path + "/home/gitconfig", "filter.broken.smudge", "false"], in: p.top)
        p.run(["config", "--file", p.dir.url.path + "/home/gitconfig", "filter.broken.required", "true"], in: p.top)
        #expect(await words { try await p.make() }.hasPrefix("Git says: "))
        #expect(Disk.contents(p.top + "/.claude/worktrees").isEmpty && p.git("branch", "--list", "worktree-*") == "")
        #expect(p.git("worktree", "list").split(separator: "\n").count == 1)
        #expect(ProjectGit.words("error: unable to write file x\nfatal: cannot create directory at 'a': No space left on device") == "The disk is full.")
        #expect(ProjectGit.words("hint: x\nfatal: it broke") == "Git says: it broke")
        #expect(ProjectGit.words("fatal: Unable to create '/p/.git/index.lock': File exists.\n\nAnother git process seems to be running") == "Git is busy in this project. Try again in a moment.")
    }

    @Test func projectsInsideTheProjectAreEmptyInTheCopyAndThatsSaid() async throws {
        let p = try GitProject()
        try p.start(p.dir.url.path + "/library")
        p.put("lib.txt", "lib\n", in: p.dir.url.path + "/library")
        p.git(in: p.dir.url.path + "/library", "add", "-A")
        p.git(in: p.dir.url.path + "/library", "commit", "-qm", "Library")
        p.git("submodule", "--quiet", "add", p.dir.url.path + "/library", "vendor/lib")
        p.git("commit", "-qm", "Add the library")
        let copy = try await p.make()
        #expect(copy.notes == [.submodules(["vendor/lib"])] && copy.notes[0].words == "“vendor/lib” is a project of its own (a submodule) and is empty in the copy.")
        #expect(try await p.result(copy).isEmpty)
        // And a copy of the submodule itself is an ordinary one.
        let inside = try await p.make("inside", of: p.top + "/vendor/lib")
        #expect(inside.root == p.top + "/vendor/lib/.claude/worktrees/inside" && p.text("lib.txt", in: inside.root) == "lib\n")
        p.put("lib.txt", "better\n", in: inside.root)
        _ = try await p.keep(inside)
        #expect(p.text("vendor/lib/lib.txt") == "better\n")
        _ = try await p.remove(inside)

        // The agent fills it in its copy, and commits there: only that folder has the commit.
        p.git(in: copy.root, "submodule", "--quiet", "update", "--init")
        #expect(p.text("vendor/lib/lib.txt", in: copy.root) == "lib\n")
        #expect(try await p.result(copy).leftOut.isEmpty)
        p.put("vendor/lib/lib.txt", "agent\n", in: copy.root)
        #expect(await problem { try await p.remove(copy) } == .wouldLose([.projects(["vendor/lib"])]))
        p.git(in: copy.root + "/vendor/lib", "-c", "user.name=x", "-c", "user.email=x@example.com", "commit", "-qam", "Agent")
        p.put("web/cart.ts", "agent\n", in: copy.root)
        let out = try await p.result(copy)
        #expect(out.files.map(\.path) == ["vendor/lib", "web/cart.ts"] && out.leftOut == [.projects(["vendor/lib"])])
        let before = p.git(in: p.top + "/vendor/lib", "rev-parse", "HEAD")
        let kept = try await p.keep(copy)
        #expect(kept.files == ["web/cart.ts"] && kept.leftOut == ["vendor/lib"] && p.git(in: p.top + "/vendor/lib", "rev-parse", "HEAD") == before)
        #expect(await problem { try await p.remove(copy) } == .wouldLose([.projects(["vendor/lib"])]))
        #expect(try await p.remove(copy, losing: .work).branchLeft == nil)
        #expect(Disk.look(copy.root) == .nothing)
    }
}
