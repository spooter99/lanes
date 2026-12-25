import Foundation
import Testing
@testable import LanesCore

@Suite("Project folders")
struct ProjectKeyTests {
    @Test func sanitizesLikeClaudeCode() {
        // Matches the real folder names Claude Code created on the owner's Mac.
        #expect(ProjectKey.sanitize("/Users/example/Documents/dev/shop") == "-Users-example-Documents-dev-shop")
        #expect(ProjectKey.sanitize("/private/tmp/claude-501/x.y") == "-private-tmp-claude-501-x-y")
        #expect(ProjectKey.sanitize("/a/حساب b") == "-a------b")
    }

    @Test func memoryRootIsTheRepositoryMainFolder() throws {
        let dir = TempDir("repo")
        let repo = dir.mkdir("repo")
        _ = dir.mkdir("repo/.git/worktrees/feature")
        dir.write("repo/.git/worktrees/feature/commondir", "../..\n")
        let sub = dir.mkdir("repo/src/deep")
        #expect(ProjectKey.memoryRoot(for: sub).path == repo.path)
        // A worktree elsewhere shares the main folder's memory.
        let worktree = dir.mkdir("wt/feature")
        dir.write("wt/feature/.git", "gitdir: \(repo.path)/.git/worktrees/feature\n")
        #expect(ProjectKey.memoryRoot(for: worktree).path == repo.path)
        // Outside git: the folder itself.
        let plain = dir.mkdir("plain")
        #expect(ProjectKey.memoryRoot(for: plain).path == plain.path)
    }

    @Test func keepsPrivateLikeClaudeCode() {
        // /tmp is a link to /private/tmp; Claude Code names the folder after /private/tmp/….
        let dir = TempDir("private")
        let viaTmp = URL(fileURLWithPath: dir.url.path.replacingOccurrences(of: "/private/tmp/", with: "/tmp/"))
        let root = ProjectKey.memoryRoot(for: viaTmp).path
        if dir.url.path.hasPrefix("/private/") {
            #expect(root.hasPrefix("/private/"))
        }
        #expect(ProjectKey.sanitize(root).hasPrefix(dir.url.path.hasPrefix("/private/") ? "-private-" : "-"))
    }

    @Test func longNamesAreLookedUpAmongExistingFolders() {
        let dir = TempDir("projects")
        let root = URL(fileURLWithPath: "/" + String(repeating: "a", count: 230))
        let name = ProjectKey.sanitize(root.path)
        #expect(ProjectKey.folderName(for: root, existingIn: dir.url) == nil)
        _ = dir.mkdir(String(name.prefix(200)) + "-1a2b3c")
        #expect(ProjectKey.folderName(for: root, existingIn: dir.url) == String(name.prefix(200)) + "-1a2b3c")
        #expect(ProjectKey.folderName(for: URL(fileURLWithPath: "/short"), existingIn: dir.url) == "-short")
    }
}

@Suite("Shared instructions")
struct ClaudeMdTests {
    let home = URL(fileURLWithPath: "/Users/example")

    @Test func importLines() {
        #expect(ClaudeMdImport.importLine(for: URL(fileURLWithPath: "/Users/example/.claude/CLAUDE.md"), home: home) == "@~/.claude/CLAUDE.md")
        #expect(ClaudeMdImport.importLine(for: URL(fileURLWithPath: "/Volumes/My Disk/CLAUDE.md"), home: home) == "@/Volumes/My\\ Disk/CLAUDE.md")
    }

    @Test func addingIsIdempotentAndRemovingRestores() {
        let original = "# My account\n\nBe brief.\n"
        let added = ClaudeMdImport.adding(importLine: "@~/.claude/CLAUDE.md", to: original)
        #expect(added.contains("@~/.claude/CLAUDE.md"))
        #expect(added.hasSuffix(original))
        #expect(ClaudeMdImport.adding(importLine: "@~/.claude/CLAUDE.md", to: added) == added)
        #expect(ClaudeMdImport.removing(from: added) == original)
        let fromEmpty = ClaudeMdImport.adding(importLine: "@~/.claude/CLAUDE.md", to: "")
        #expect(ClaudeMdImport.removing(from: fromEmpty) == "")
        #expect(ClaudeMdImport.removing(from: original) == original)
    }
}

@Suite("Linked skills and the like")
struct EntryLinkerTests {
    @Test func linksKeepsOwnAndSkipsSynced() throws {
        let dir = TempDir("links")
        let main = dir.mkdir("main"), account = dir.mkdir("account")
        dir.write("main/skills/alpha/SKILL.md", "a")
        dir.write("main/skills/beta/SKILL.md", "b")
        dir.write("main/skills/synced/remote/SKILL.md", "claude.ai synced")
        dir.write("account/skills/beta/SKILL.md", "the account's own beta")
        let result = try EntryLinker.sync(kind: .skills, sourceFolder: main, targetFolder: account)
        #expect(result.linked == ["alpha"])
        #expect(result.conflicts == ["beta"])
        #expect(dir.read("account/skills/alpha/SKILL.md") == "a")
        #expect(dir.read("account/skills/beta/SKILL.md") == "the account's own beta")
        #expect(!FileManager.default.fileExists(atPath: dir.path("account/skills/synced").path))
        let again = try EntryLinker.sync(kind: .skills, sourceFolder: main, targetFolder: account)
        #expect(again.alreadyLinked == ["alpha"])
        #expect(again.linked.isEmpty)
    }

    @Test func removesStaleLinksAndOnlyItsOwn() throws {
        let dir = TempDir("links")
        let main = dir.mkdir("main"), account = dir.mkdir("account"), other = dir.mkdir("other")
        dir.write("main/agents/a.md", "a")
        dir.write("main/agents/b.md", "b")
        dir.write("main/agents/hand.md", "hand")
        dir.write("other/c.md", "c")
        // A link the person made by hand, before Lanes, into the main folder.
        _ = dir.mkdir("account/agents")
        try FileManager.default.createSymbolicLink(at: dir.path("account/agents/hand.md"), withDestinationURL: main.appendingPathComponent("agents/hand.md"))
        let first = try EntryLinker.sync(kind: .agents, sourceFolder: main, targetFolder: account)
        #expect(first.managed == ["a.md", "b.md"])
        try FileManager.default.createSymbolicLink(at: dir.path("account/agents/c.md"), withDestinationURL: other.appendingPathComponent("c.md"))
        dir.write("account/agents/own.md", "own")
        try FileManager.default.removeItem(at: dir.path("main/agents/b.md"))
        let result = try EntryLinker.sync(kind: .agents, sourceFolder: main, targetFolder: account, managed: first.managed)
        #expect(result.removedStale == ["b.md"])
        #expect(result.managed == ["a.md"])
        let removed = try EntryLinker.unlinkAll(kind: .agents, sourceFolder: main, targetFolder: account, managed: result.managed)
        #expect(removed == ["a.md"])
        // The account's own file, a link to somewhere else, and the hand-made link stay.
        #expect(dir.read("account/agents/own.md") == "own")
        #expect(dir.read("account/agents/c.md") == "c")
        #expect(dir.read("account/agents/hand.md") == "hand")
    }

    @Test func undoAlsoRemovesLinksToEntriesThatAreLinksThemselves() throws {
        // Skills that other tools install are often links in the main folder (to ~/.agents,
        // ~/.codex). Lanes' links to them are still Lanes' links, so turning sharing off removes them.
        let dir = TempDir("links")
        let main = dir.mkdir("main"), account = dir.mkdir("account")
        dir.write("main/skills/own/SKILL.md", "own")
        dir.write("agents/skills/installed/SKILL.md", "installed by another tool")
        try FileManager.default.createSymbolicLink(at: dir.path("main/skills/installed"),
                                                   withDestinationURL: dir.path("agents/skills/installed"))
        let linked = try EntryLinker.sync(kind: .skills, sourceFolder: main, targetFolder: account)
        #expect(linked.linked == ["installed", "own"])
        #expect(dir.read("account/skills/installed/SKILL.md") == "installed by another tool")
        let again = try EntryLinker.sync(kind: .skills, sourceFolder: main, targetFolder: account, managed: linked.managed)
        #expect(again.alreadyLinked == ["installed", "own"])
        #expect(again.removedStale.isEmpty)
        let removed = try EntryLinker.unlinkAll(kind: .skills, sourceFolder: main, targetFolder: account, managed: again.managed)
        #expect(removed == ["installed", "own"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path("account/skills").path).isEmpty)
        // Only Lanes' links went: the skills themselves stay.
        #expect(dir.read("agents/skills/installed/SKILL.md") == "installed by another tool")
        #expect(dir.read("main/skills/own/SKILL.md") == "own")
    }

    @Test func leavesALinkedKindFolderAlone() throws {
        let dir = TempDir("links")
        let main = dir.mkdir("main"), account = dir.mkdir("account"), elsewhere = dir.mkdir("elsewhere")
        dir.write("main/skills/alpha/SKILL.md", "a")
        try FileManager.default.createSymbolicLink(at: dir.path("account/skills"), withDestinationURL: elsewhere)
        let result = try EntryLinker.sync(kind: .skills, sourceFolder: main, targetFolder: account)
        #expect(result.skippedLinkedFolder)
        #expect(try FileManager.default.contentsOfDirectory(atPath: elsewhere.path).isEmpty)
    }
}

@Suite("Settings sharing")
struct SettingsSyncTests {
    func object(_ json: String) -> [String: Any] {
        try! JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any]
    }

    @Test func mainWinsOwnKeysStaySignInKeysNeverCopied() {
        let current = object(#"{"theme":"light","permissions":{"allow":["Bash(npm test)"],"deny":["Read(.env)"]},"ownKey":1}"#)
        let source = object(#"{"theme":"dark","model":"opus","permissions":{"allow":["Read"],"defaultMode":"auto"},"apiKeyHelper":"/bin/key","env":{"ANTHROPIC_API_KEY":"sk","EDITOR":"vim"}}"#)
        let (merged, state) = SettingsSync.merge(current: current, source: source, previous: .init())
        #expect(merged["theme"] as? String == "dark")
        #expect(merged["model"] as? String == "opus")
        #expect(merged["ownKey"] as? Int == 1)
        let permissions = merged["permissions"] as? [String: Any]
        // Lists are combined: the account keeps its own entries.
        #expect(permissions?["allow"] as? [String] == ["Bash(npm test)", "Read"])
        #expect(permissions?["deny"] as? [String] == ["Read(.env)"])
        #expect(permissions?["defaultMode"] as? String == "auto")
        #expect(merged["apiKeyHelper"] == nil)
        let env = merged["env"] as? [String: Any]
        #expect(env?["ANTHROPIC_API_KEY"] == nil)
        #expect(env?["EDITOR"] as? String == "vim")
        #expect(!state.copied.isEmpty)
    }

    @Test func emptyObjectsNeverWipeTheAccountsOwn() {
        let current = object(#"{"env":{"MY_VAR":"1"},"hooks":{"Stop":[{"x":1}]}}"#)
        // A main env that held only sign-in variables ends up empty; an empty hooks object.
        let source = object(#"{"env":{"CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC":"1"},"hooks":{}}"#)
        let (merged, _) = SettingsSync.merge(current: current, source: source, previous: .init())
        #expect((merged["env"] as? [String: Any])?["MY_VAR"] as? String == "1")
        #expect(((merged["hooks"] as? [String: Any])?["Stop"] as? [Any])?.count == 1)
    }

    @Test func invalidMainSettingsCopyNothing() throws {
        let dir = TempDir("settings")
        let main = dir.mkdir("main"), account = dir.mkdir("account")
        dir.write("main/settings.json", #"{"model":"opus"}"#)
        let (_, state) = try SettingsSync.sync(sourceFolder: main, targetFolder: account, previous: .init())
        dir.write("main/settings.json", "{ half-saved")
        let (outcome, after) = try SettingsSync.sync(sourceFolder: main, targetFolder: account, previous: state)
        if case .skipped = outcome {} else { Issue.record("an invalid main settings.json must not strip anything") }
        #expect(after == state)
        #expect(dir.json("account/settings.json")?["model"] as? String == "opus")
    }

    @Test func removesDroppedValuesUnlessTheAccountChangedThem() {
        let source1 = object(#"{"model":"opus","theme":"dark"}"#)
        let (merged1, state1) = SettingsSync.merge(current: [:], source: source1, previous: .init())
        // The main settings drop both; the account changed `theme` itself in between.
        var current = merged1
        current["theme"] = "light"
        let (merged2, state2) = SettingsSync.merge(current: current, source: [:], previous: state1)
        #expect(merged2["model"] == nil)
        #expect(merged2["theme"] as? String == "light")
        #expect(state2.copied.isEmpty)
    }

    @Test func writesWithOneBackupAndSkipsLinksAndBrokenFiles() throws {
        let dir = TempDir("settings")
        let main = dir.mkdir("main"), account = dir.mkdir("account")
        dir.write("main/settings.json", #"{"model":"opus"}"#)
        dir.write("account/settings.json", #"{"theme":"dark"}"#)
        let (outcome, state) = try SettingsSync.sync(sourceFolder: main, targetFolder: account, previous: .init())
        guard case .updated(let backup) = outcome else { Issue.record("expected update"); return }
        #expect(backup != nil)
        #expect(dir.json("account/settings.json")?["model"] as? String == "opus")
        #expect(dir.json("account/settings.json")?["theme"] as? String == "dark")
        let (again, _) = try SettingsSync.sync(sourceFolder: main, targetFolder: account, previous: state)
        #expect(again == .unchanged)

        let linked = dir.mkdir("linked")
        try FileManager.default.createSymbolicLink(at: linked.appendingPathComponent("settings.json"),
                                                   withDestinationURL: main.appendingPathComponent("settings.json"))
        let (linkOutcome, _) = try SettingsSync.sync(sourceFolder: main, targetFolder: linked, previous: .init())
        if case .skipped = linkOutcome {} else { Issue.record("a linked settings.json must be left alone") }

        let broken = dir.mkdir("broken")
        dir.write("broken/settings.json", "{ not json")
        let (brokenOutcome, _) = try SettingsSync.sync(sourceFolder: main, targetFolder: broken, previous: .init())
        if case .skipped = brokenOutcome {} else { Issue.record("invalid JSON must be left alone") }
        #expect(dir.read("broken/settings.json") == "{ not json")
    }
}

@Suite("MCP servers for sessions")
struct MCPTests {
    @Test func userAndFolderServers() throws {
        let config = """
        {"mcpServers":{"peekr":{"command":"/x/peekr","env":{"KEY":"secret"}},"web":{"type":"http","url":"https://x"}},
         "projects":{"/work/app":{"mcpServers":{"local":{"command":"/y"}}},"/other":{"mcpServers":{"nope":{}}}},
         "oauthAccount":{"emailAddress":"a@example.com"}}
        """
        let servers = MCPConfigBuilder.servers(globalConfig: Data(config.utf8), projectPaths: ["/work/app"])
        #expect(Set(servers.keys) == ["peekr", "web", "local"])
        let dir = TempDir("mcp")
        let file = dir.path("mcp/acc.json")
        #expect(try MCPConfigBuilder.write(servers: servers, to: file))
        let written = try #require(dir.json("mcp/acc.json"))
        #expect((written["mcpServers"] as? [String: Any])?.count == 3)
        #expect(written["oauthAccount"] == nil)
        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber
        #expect(mode?.intValue == 0o600)
        #expect(try MCPConfigBuilder.write(servers: [:], to: file) == false)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }
}

@Suite("Sharing, end to end in temporary folders")
struct SharingCoordinatorTests {
    @Test func appliesAndUndoesFolderItems() throws {
        let dir = TempDir("coord")
        let home = dir.url
        dir.write(".claude/CLAUDE.md", "Main instructions")
        dir.write(".claude/skills/alpha/SKILL.md", "alpha")
        dir.write(".claude/commands/go.md", "go")
        dir.write(".claude/settings.json", #"{"model":"opus","apiKeyHelper":"/bin/key"}"#)
        let accountFolder = dir.mkdir("accounts/work")
        var account = Account(name: "Work", color: .purple, folder: .custom(path: accountFolder.path), sharing: .all)

        let (report, state) = try SharingCoordinator.applyFolderItems(account: account, source: .standard, home: home,
                                                                      state: .init(), settingsAllowed: true)
        #expect(report.instructions != nil)
        #expect(dir.read("accounts/work/CLAUDE.md")?.contains("@~/.claude/CLAUDE.md") == true)
        #expect(dir.read("accounts/work/skills/alpha/SKILL.md") == "alpha")
        #expect(dir.read("accounts/work/commands/go.md") == "go")
        #expect(dir.json("accounts/work/settings.json")?["model"] as? String == "opus")
        #expect(dir.json("accounts/work/settings.json")?["apiKeyHelper"] == nil)

        // Settings wait for Lanes' check when it hasn't passed.
        let (waiting, _) = try SharingCoordinator.applyFolderItems(account: account, source: .standard, home: home,
                                                                   state: .init(), settingsAllowed: false)
        #expect(waiting.notes.contains { $0.contains("off in Lanes > Settings") })

        account.sharing = .none
        let (undo, emptyState) = try SharingCoordinator.applyFolderItems(account: account, source: .standard, home: home,
                                                                         state: state, settingsAllowed: true)
        #expect(undo.instructions != nil)
        #expect(!FileManager.default.fileExists(atPath: dir.path("accounts/work/CLAUDE.md").path))
        #expect(!FileManager.default.fileExists(atPath: dir.path("accounts/work/skills/alpha").path))
        #expect(dir.json("accounts/work/settings.json")?["model"] == nil)
        #expect(emptyState.settings.copied.isEmpty)
        #expect(emptyState.links.isEmpty)
        // The main folder is untouched.
        #expect(dir.read(".claude/CLAUDE.md") == "Main instructions")
        #expect(dir.read(".claude/skills/alpha/SKILL.md") == "alpha")
    }

    @Test func missingMainFolderSharesNothingAndCreatesNothing() throws {
        let dir = TempDir("coord")
        let accountFolder = dir.mkdir("accounts/work")
        let account = Account(name: "Work", color: .purple, folder: .custom(path: accountFolder.path), sharing: .all)
        let (report, _) = try SharingCoordinator.applyFolderItems(account: account, source: .standard, home: dir.url,
                                                                  state: .init(), settingsAllowed: true)
        #expect(!report.notes.isEmpty)
        let paths = AppPaths(home: dir.url, appSupport: dir.path("support"), logs: dir.path("logs"))
        let additions = SharingCoordinator.launchAdditions(account: account, source: .standard, home: dir.url,
                                                           paths: paths, sessionFolder: dir.mkdir("proj"), sessionKey: "s1")
        #expect(additions.settings.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: dir.path(".claude").path))
    }

    @Test func mainFolderAccountSharesNothing() throws {
        let dir = TempDir("coord")
        dir.write(".claude/skills/alpha/SKILL.md", "alpha")
        let account = Account(name: "Main", color: .blue, folder: .standard, sharing: .all)
        let (report, _) = try SharingCoordinator.applyFolderItems(account: account, source: .standard, home: dir.url,
                                                                  state: .init(), settingsAllowed: true)
        #expect(report == SharingCoordinator.FolderReport())
    }

    @Test func launchAdditionsPointMemoryAtTheMainFolderAndPassMCP() throws {
        let dir = TempDir("coord")
        let home = dir.url
        dir.write(".claude.json", #"{"mcpServers":{"web":{"type":"http","url":"https://x"}}}"#)
        _ = dir.mkdir(".claude")
        let project = dir.mkdir("dev/app")
        _ = dir.mkdir("dev/app/.git")
        let accountFolder = dir.mkdir("accounts/work")
        let account = Account(name: "Work", color: .purple, folder: .custom(path: accountFolder.path), sharing: .all)
        let paths = AppPaths(home: home, appSupport: dir.path("support"), logs: dir.path("logs"))
        let sub = dir.mkdir("dev/app/src")
        let additions = SharingCoordinator.launchAdditions(account: account, source: .standard, home: home, paths: paths, sessionFolder: sub, sessionKey: "s1")
        let memory = try #require(additions.settings["autoMemoryDirectory"])
        #expect(memory == home.appendingPathComponent(".claude/projects/\(ProjectKey.sanitize(project.path))/memory").path)
        #expect(FileManager.default.fileExists(atPath: memory))
        let mcp = try #require(additions.mcpConfigFile)
        #expect(FileManager.default.fileExists(atPath: mcp.path))
    }

    @Test func ownStatusLineIsFound() {
        let dir = TempDir("status")
        let project = dir.mkdir("app")
        let account = dir.mkdir("account")
        dir.write("account/settings.json", #"{"statusLine":{"type":"command","command":"~/bin/mine.sh"}}"#)
        #expect(SharingCoordinator.ownStatusLineCommand(sessionFolder: project, accountFolder: account) == "~/bin/mine.sh")
        dir.write("app/.claude/settings.json", #"{"statusLine":{"type":"command","command":"./project.sh"}}"#)
        #expect(SharingCoordinator.ownStatusLineCommand(sessionFolder: project, accountFolder: account) == "./project.sh")
    }
}

@Suite("Sharing safety")
struct SharingSafetyTests {
    @Test func neverWritesIntoTheStandardFolder() throws {
        let dir = TempDir("safety")
        let main = dir.mkdir("main")
        dir.write("main/skills/alpha/SKILL.md", "alpha")
        _ = dir.mkdir(".claude")
        let account = Account(name: "Default", color: .blue, folder: .standard, sharing: .all)
        let (report, _) = try SharingCoordinator.applyFolderItems(account: account, source: .custom(path: main.path), home: dir.url,
                                                                  state: .init(), settingsAllowed: true)
        #expect(!report.notes.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path(".claude").path).isEmpty)
    }

    @Test func leavesAnUnreadableClaudeMdAlone() throws {
        let dir = TempDir("safety")
        dir.write(".claude/CLAUDE.md", "main")
        let target = dir.mkdir("accounts/work")
        let latin1 = Data([0x63, 0x61, 0x66, 0xE9, 0x0A]) // "café" in Latin-1, not valid UTF-8
        try latin1.write(to: target.appendingPathComponent("CLAUDE.md"))
        let account = Account(name: "Work", color: .teal, folder: .custom(path: target.path), sharing: .all)
        let (report, _) = try SharingCoordinator.applyFolderItems(account: account, source: .standard, home: dir.url,
                                                                  state: .init(), settingsAllowed: true)
        #expect(report.instructions?.contains("leaves it alone") == true)
        #expect(try Data(contentsOf: target.appendingPathComponent("CLAUDE.md")) == latin1)
    }

    @Test func keepsTheAccountsOwnKeybindings() throws {
        let dir = TempDir("safety")
        let main = dir.mkdir("main"), target = dir.mkdir("account")
        dir.write("main/keybindings.json", #"{"main":1}"#)
        let first = try SharingCoordinator.copyKeybindings(main: main, target: target, lastCopied: nil)
        #expect(dir.read("account/keybindings.json") == #"{"main":1}"#)
        dir.write("main/keybindings.json", #"{"main":2}"#)
        let second = try SharingCoordinator.copyKeybindings(main: main, target: target, lastCopied: first)
        #expect(dir.read("account/keybindings.json") == #"{"main":2}"#)
        dir.write("account/keybindings.json", #"{"mine":true}"#)
        _ = try SharingCoordinator.copyKeybindings(main: main, target: target, lastCopied: second)
        #expect(dir.read("account/keybindings.json") == #"{"mine":true}"#)
    }

    @Test func rejectsFoldersThatWouldMixAccounts() {
        let dir = TempDir("safety")
        let home = dir.url
        _ = dir.mkdir(".claude/projects")
        let ok = dir.mkdir(".claude-account2")
        #expect(SharingCoordinator.folderProblem(ok, home: home, source: .standard) == nil)
        #expect(SharingCoordinator.folderProblem(home, home: home, source: .standard) != nil)
        #expect(SharingCoordinator.folderProblem(dir.path(".claude"), home: home, source: .standard) != nil)
        #expect(SharingCoordinator.folderProblem(dir.path(".claude/projects"), home: home, source: .standard) != nil)
        #expect(SharingCoordinator.folderProblem(dir.mkdir("Library/Thing"), home: home, source: .standard) != nil)
        #expect(SharingCoordinator.folderProblem(URL(fileURLWithPath: "/"), home: home, source: .standard) != nil)
    }

    /// An account in ~/.claude-accounts itself would hold the other accounts' folders: removing
    /// it with "Move Folder to Trash" would take theirs along.
    @Test func findsFoldersInsideOneAnother() throws {
        let dir = TempDir("safety")
        let root = dir.mkdir(".claude-accounts")
        let work = dir.mkdir(".claude-accounts/work"), home = dir.mkdir(".claude-accounts/home")
        #expect(SharingCoordinator.nested(root, work))
        #expect(SharingCoordinator.nested(work, root))
        #expect(SharingCoordinator.nested(dir.mkdir(".claude-accounts/work/projects"), work))
        #expect(!SharingCoordinator.nested(work, home))
        #expect(!SharingCoordinator.nested(work, work))
        // "work-2" isn't inside "work", though its path starts the same.
        #expect(!SharingCoordinator.nested(dir.mkdir(".claude-accounts/work-2"), work))
        // By real paths: through a link, and with a trailing slash.
        let link = dir.path("accounts-link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root)
        #expect(SharingCoordinator.nested(link, work))
        #expect(SharingCoordinator.nested(URL(fileURLWithPath: root.path + "/"), home))
    }

    @Test func oldSharingStateFilesStillLoad() throws {
        let old = #"{"copied":{"[\"model\"]":"abc"}}"#
        let state = try JSONDecoder().decode(SharingState.self, from: Data(old.utf8))
        #expect(state.settings.copied["[\"model\"]"] == "abc")
        #expect(state.links.isEmpty)
    }
}

@Suite("Settings lists")
struct SettingsListTests {
    func object(_ json: String) -> [String: Any] {
        try! JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any]
    }

    func list(_ settings: [String: Any], _ key: String) -> [String]? {
        (settings["permissions"] as? [String: Any])?[key] as? [String]
    }

    @Test func theAccountKeepsItsOwnEntries() {
        let current = object(#"{"permissions":{"deny":["Bash(rm -rf:*)"]}}"#)
        let (merged, state) = SettingsSync.merge(current: current, source: object(#"{"permissions":{"deny":["Read(.env)"]}}"#),
                                                 previous: .init())
        #expect(list(merged, "deny") == ["Bash(rm -rf:*)", "Read(.env)"])
        // An empty list in the main settings never wipes the account's own deny rules.
        let (emptied, _) = SettingsSync.merge(current: merged, source: object(#"{"permissions":{"deny":[]}}"#), previous: state)
        #expect(list(emptied, "deny") == ["Bash(rm -rf:*)"])
    }

    @Test func entriesTheMainSettingsDropAreTakenOutAgain() {
        var current = object(#"{"permissions":{"allow":["Mine"]}}"#)
        var state = SettingsSync.State()
        (current, state) = SettingsSync.merge(current: current, source: object(#"{"permissions":{"allow":["A","B"]}}"#), previous: state)
        #expect(list(current, "allow") == ["Mine", "A", "B"])
        (current, state) = SettingsSync.merge(current: current, source: object(#"{"permissions":{"allow":["A"]}}"#), previous: state)
        #expect(list(current, "allow") == ["Mine", "A"])
        (current, state) = SettingsSync.merge(current: current, source: object(#"{"model":"opus"}"#), previous: state)
        #expect(list(current, "allow") == ["Mine"])
        // A list Lanes created goes away with the main settings' list.
        let (fresh, added) = SettingsSync.merge(current: [:], source: object(#"{"permissions":{"ask":["X"]}}"#), previous: .init())
        let (gone, _) = SettingsSync.merge(current: fresh, source: [:], previous: added)
        #expect(gone["permissions"] == nil)
    }

    @Test func listsAnEarlierLanesCopiedWholeAreTakenOver() {
        let key = SettingsSync.pathKey(["permissions", "allow"])
        // Lanes 0.9.0 copied whole lists and recorded the list's hash.
        let previous = SettingsSync.State(copied: [key: SettingsSync.hash(["A", "B"])])
        let (merged, state) = SettingsSync.merge(current: object(#"{"permissions":{"allow":["A","B"]}}"#),
                                                 source: object(#"{"permissions":{"allow":["A"]}}"#), previous: previous)
        #expect(list(merged, "allow") == ["A"])
        #expect(state.copied[key] == nil)
        #expect(state.addedToLists[key]?.count == 1)
        // Changed by the account since: all of it counts as the account's own.
        let (kept, _) = SettingsSync.merge(current: object(#"{"permissions":{"allow":["A","B","Mine"]}}"#),
                                           source: object(#"{"permissions":{"allow":["A"]}}"#), previous: previous)
        #expect(list(kept, "allow") == ["A", "B", "Mine"])
    }

    @Test func anEmptyMainSettingsFileCopiesNothing() throws {
        let dir = TempDir("settings")
        let main = dir.mkdir("main"), account = dir.mkdir("account")
        dir.write("main/settings.json", #"{"model":"opus"}"#)
        let (_, state) = try SettingsSync.sync(sourceFolder: main, targetFolder: account, previous: .init())
        // Some editors empty the file before writing the new text.
        dir.write("main/settings.json", "")
        let (outcome, after) = try SettingsSync.sync(sourceFolder: main, targetFolder: account, previous: state)
        if case .skipped = outcome {} else { Issue.record("an empty main settings.json must not strip anything") }
        #expect(after == state)
        #expect(dir.json("account/settings.json")?["model"] as? String == "opus")
    }
}

@Suite("Changing the main folder")
struct MainFolderChangeTests {
    @Test func takesOutWhatCameFromTheOldMainFolder() throws {
        let dir = TempDir("change")
        let oldMain = dir.mkdir("old-main")
        dir.write("old-main/CLAUDE.md", "shared")
        dir.write("old-main/skills/alpha/SKILL.md", "alpha")
        dir.write("old-main/settings.json", #"{"model":"opus","permissions":{"allow":["Read"]}}"#)
        dir.write("old-main/keybindings.json", #"{"k":1}"#)
        let accountFolder = dir.mkdir("accounts/work")
        dir.write("accounts/work/skills/mine/SKILL.md", "mine")
        dir.write("accounts/work/settings.json", #"{"permissions":{"allow":["Mine"]}}"#)
        let account = Account(name: "Work", color: .purple, folder: .custom(path: accountFolder.path), sharing: .all)
        let source = ConfigFolder.custom(path: oldMain.path)
        let (_, state) = try SharingCoordinator.applyFolderItems(account: account, source: source, home: dir.url,
                                                                 state: .init(), settingsAllowed: true)
        #expect(state.source == source)
        #expect(dir.read("accounts/work/CLAUDE.md").map(ClaudeMdImport.contains) == true)
        #expect(EntryLinker.linkDestination(dir.path("accounts/work/skills/alpha")) != nil)
        #expect(dir.json("accounts/work/settings.json")?["model"] as? String == "opus")
        #expect(dir.read("accounts/work/keybindings.json") == #"{"k":1}"#)

        let cleared = try SharingCoordinator.clearFolderItems(account: account, oldSource: source, home: dir.url, state: state)
        #expect(cleared == SharingState())
        #expect(dir.read("accounts/work/CLAUDE.md") == nil)
        #expect(!EntryLinker.exists(dir.path("accounts/work/skills/alpha")))
        #expect(dir.read("accounts/work/skills/mine/SKILL.md") == "mine")
        let settings = dir.json("accounts/work/settings.json")
        #expect(settings?["model"] == nil)
        #expect((settings?["permissions"] as? [String: Any])?["allow"] as? [String] == ["Mine"])
        #expect(dir.read("accounts/work/keybindings.json") == nil)
    }

    @Test func worksEvenWhenTheOldMainFolderIsGone() throws {
        let dir = TempDir("change")
        let oldMain = dir.mkdir("old-main")
        dir.write("old-main/skills/alpha/SKILL.md", "alpha")
        let accountFolder = dir.mkdir("accounts/work")
        let account = Account(name: "Work", color: .purple, folder: .custom(path: accountFolder.path), sharing: .all)
        let source = ConfigFolder.custom(path: oldMain.path)
        let (_, state) = try SharingCoordinator.applyFolderItems(account: account, source: source, home: dir.url,
                                                                 state: .init(), settingsAllowed: true)
        try FileManager.default.removeItem(at: oldMain)
        _ = try SharingCoordinator.clearFolderItems(account: account, oldSource: source, home: dir.url, state: state)
        #expect(!EntryLinker.exists(dir.path("accounts/work/skills/alpha")))
        #expect(dir.read("accounts/work/CLAUDE.md") == nil)
    }

    @Test func neverTouchesTheStandardFolder() throws {
        let dir = TempDir("change")
        let block = ClaudeMdImport.adding(importLine: "@~/main/CLAUDE.md", to: "")
        dir.write(".claude/CLAUDE.md", block)
        let account = Account(name: "Default", color: .blue, folder: .standard, sharing: .all)
        let cleared = try SharingCoordinator.clearFolderItems(account: account, oldSource: .custom(path: dir.path("main").path),
                                                              home: dir.url, state: SharingState(links: ["skills/alpha"]))
        #expect(cleared == SharingState())
        #expect(dir.read(".claude/CLAUDE.md") == block)
    }

    @Test func theStateRemembersItsMainFolderAndReadsOlderFiles() throws {
        let old = try JSONDecoder().decode(SharingState.self, from: Data(#"{"settings":{"copied":{}},"links":["skills/a"]}"#.utf8))
        #expect(old.source == nil)
        #expect(old.links == ["skills/a"])
        var state = old
        state.source = .custom(path: "/Users/example/.claude-main")
        state.settings.addedToLists = ["k": ["h"]]
        #expect(try JSONDecoder().decode(SharingState.self, from: JSONEncoder().encode(state)) == state)
    }

    @Test func theMainFolderMustBeAClaudeFolderOfItsOwn() {
        let dir = TempDir("mainfolder")
        dir.write(".claude/settings.json", "{}")
        _ = dir.mkdir(".claude/skills")
        let account = dir.mkdir("accounts/work")
        dir.write("accounts/work/settings.json", "{}")
        _ = dir.mkdir("accounts/work/skills")
        _ = dir.mkdir("Library/Stuff")
        let empty = dir.mkdir("empty")
        func problem(_ url: URL) -> String? {
            SharingCoordinator.mainFolderProblem(url, home: dir.url, accountFolders: [account])
        }
        #expect(problem(dir.url) != nil)
        #expect(problem(dir.path("Library/Stuff")) != nil)
        #expect(problem(dir.path(".claude/skills")) != nil)
        #expect(problem(dir.path("accounts/work/skills")) != nil)
        #expect(problem(dir.path("accounts")) != nil)
        #expect(problem(empty) != nil)
        #expect(problem(dir.path("missing")) != nil)
        #expect(problem(dir.path(".claude")) == nil)
        #expect(problem(account) == nil)
    }
}
