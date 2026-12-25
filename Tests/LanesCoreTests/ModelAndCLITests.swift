import Foundation
import Testing
@testable import LanesCore

@Suite("Accounts and saved state")
struct AccountTests {
    @Test func roundTripsAndKeepsFilePrivate() throws {
        let dir = TempDir("store")
        let store = AccountStore(file: dir.path("Lanes/accounts.json"))
        #expect(try store.load() == LanesState())
        var state = LanesState()
        state.accounts.append(Account(name: "Work", color: .purple, folder: .custom(path: "/x/work"),
                                      email: "a@example.com", sharing: .all))
        state.accounts.append(Account(name: "Main", color: .blue, folder: .standard))
        state.preferences.keepAwake = true
        try store.save(state)
        let loaded = try store.load()
        #expect(loaded.accounts.map(\.name) == ["Work", "Main"])
        #expect(loaded.accounts[0].sharing == .all)
        #expect(loaded.accounts[1].folder == .standard)
        #expect(loaded.preferences.keepAwake)
        let mode = try FileManager.default.attributesOfItem(atPath: store.file.path)[.posixPermissions] as? NSNumber
        #expect(mode?.intValue == 0o600)
    }

    @Test func toleratesMissingKeysAndRefusesNewerFormat() throws {
        let dir = TempDir("store")
        let file = dir.write("accounts.json", """
        {"version":1,"accounts":[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"Old","folder":{"standard":{}}}],
         "preferences":{}}
        """)
        let state = try AccountStore(file: file).load()
        #expect(state.accounts.first?.color == .blue)
        #expect(state.accounts.first?.sharing == SharingChoices.none)
        #expect(!state.preferences.resumeSessionsOnLaunch)
        dir.write("newer.json", #"{"version":99,"accounts":[],"preferences":{}}"#)
        #expect(throws: StoreError.newerVersion(99)) { try AccountStore(file: dir.path("newer.json")).load() }
    }

    @Test func nameFollowsTheSignedInEmail() {
        var account = Account(name: "Account 1", color: .blue, folder: .standard)
        #expect(account.displayName(signedInEmail: nil) == "Account 1")
        #expect(account.displayName(signedInEmail: "me@example.com") == "me@example.com")
        account.email = "hint@example.com"
        #expect(account.displayName(signedInEmail: nil) == "hint@example.com")
        account.nameFollowsEmail = false
        #expect(account.displayName(signedInEmail: "me@example.com") == "Account 1")
    }

    @Test func folderSlugs() {
        #expect(Account.folderSlug(for: "Account 2") == "account-2")
        #expect(Account.folderSlug(for: "  Work / Personal!  ") == "work-personal")
        #expect(Account.folderSlug(for: "حساب") == "account")
    }

    @Test func folderLocations() {
        let home = URL(fileURLWithPath: "/Users/example")
        #expect(ConfigFolder.standard.url(home: home).path == "/Users/example/.claude")
        #expect(ConfigFolder.standard.globalConfigFile(home: home).path == "/Users/example/.claude.json")
        let work = ConfigFolder.custom(path: "/Users/example/.claude-accounts/work")
        #expect(work.globalConfigFile(home: home).path == "/Users/example/.claude-accounts/work/.claude.json")
        #expect(work.environmentValue == "/Users/example/.claude-accounts/work")
        #expect(ConfigFolder.standard.environmentValue == nil)
    }

    @Test func colours() {
        #expect(AccountColor.firstUnused(among: [.blue, .purple]) == .pink)
        #expect(Set(AccountColor.allCases.map(\.hex)).count == AccountColor.allCases.count)
    }

    @Test func displayPaths() {
        let paths = AppPaths(home: URL(fileURLWithPath: "/Users/example"), appSupport: URL(fileURLWithPath: "/a"),
                             logs: URL(fileURLWithPath: "/l"))
        #expect(paths.displayPath("/Users/example/.claude-account2") == "~/.claude-account2")
        #expect(paths.displayPath("/Users/exampleX/x") == "/Users/exampleX/x")
        let test = AppPaths.standard(environment: ["LANES_TEST_HOME": "/tmp/lanes-home"])
        #expect(test.accountsFile.path == "/tmp/lanes-home/Library/Application Support/Lanes/accounts.json")
        #expect(test.accountsRoot.path == "/tmp/lanes-home/.claude-accounts")
    }
}

@Suite("Reading Claude Code's output")
struct ClaudeOutputTests {
    @Test func signedIn() throws {
        let status = try AuthStatus.parse(Data(Fixtures.authSignedIn.utf8))
        #expect(status.loggedIn)
        #expect(status.isClaudeAISignIn)
        #expect(status.planName == "Max")
        #expect(status.email == "person@example.com")
        #expect(status.signInWarning == nil)
        #expect(status.loginExpiresAt != nil)
        #expect(status.expiresSoon(now: status.loginExpiresAt!.addingTimeInterval(-86_400)))
        #expect(!status.expiresSoon(now: status.loginExpiresAt!.addingTimeInterval(-10 * 86_400)))
    }

    @Test func planLabelFromTheReadableStatus() throws {
        let text = "Login method: Claude Ultra account\nOrganization: x\nEmail: y\n"
        #expect(AuthStatus.planLabel(fromText: text) == "Ultra")
        #expect(AuthStatus.planLabel(fromText: "Login method: Claude Team Premium account") == "Team Premium")
        #expect(AuthStatus.planLabel(fromText: "Login method: API key") == nil)
        var status = try AuthStatus.parse(Data(Fixtures.authSignedIn.utf8))
        #expect(status.planName == "Max")
        status.planLabel = "Ultra"
        #expect(status.planName == "Ultra")
    }

    @Test func signedOutAndOtherMethods() throws {
        let out = try AuthStatus.parse(Data(Fixtures.authSignedOut.utf8))
        #expect(!out.loggedIn)
        #expect(out.planName == nil)
        #expect(out.signInWarning == nil)
        let key = AuthStatus(loggedIn: true, authMethod: "api_key")
        #expect(key.signInWarning?.contains("API key") == true)
        let noisy = try AuthStatus.parse(Data(("Some notice\n" + Fixtures.authSignedOut).utf8))
        #expect(noisy.authMethod == "none")
        #expect(throws: (any Error).self) { try AuthStatus.parse(Data("nope".utf8)) }
    }

    @Test func sessionsList() throws {
        let list = try AgentSession.parseList(Data(Fixtures.agents.utf8))
        #expect(list.count == 3)
        #expect(list[0].kind == .background)
        #expect(list[0].backgroundId == "12ce392b")
        #expect(list[0].needsAttention)
        #expect(list[1].pid == 40039)
        #expect(list[1].status == "idle")
        #expect(list[1].sessionId == "22222222-2222-2222-2222-222222222222")
        #expect(list[2].waitingFor == "permission prompt")
        #expect(list[2].needsAttention)
        #expect(try AgentSession.parseList(Data("[]".utf8)).isEmpty)
    }

    @Test func versions() {
        #expect(ClaudeVersion(parsing: "2.1.318 (Claude Code)") == ClaudeVersion(2, 1, 318))
        #expect(ClaudeVersion(parsing: "garbage") == nil)
        #expect(ClaudeVersion(2, 1, 279) < ClaudeVersion.minimumSupported)
        #expect(ClaudeVersion(2, 2, 0) > ClaudeVersion(2, 1, 999))
    }

    @Test func locatorCandidates() {
        let home = URL(fileURLWithPath: "/Users/example")
        let list = ClaudeLocator.candidates(home: home, override: "~/bin/claude", shellPath: "/opt/homebrew/bin:/usr/bin")
        #expect(list.first == ("~/bin/claude" as NSString).expandingTildeInPath)
        #expect(list[1] == "/Users/example/.local/bin/claude")
        #expect(list.filter { $0 == "/opt/homebrew/bin/claude" }.count == 1)
    }

    @Test func locatesFakeInstallations() async throws {
        let dir = TempDir("locate")
        func fake(_ name: String, version: String) -> String {
            let file = dir.write(name, "#!/bin/sh\necho '\(version) (Claude Code)'\n")
            try! FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
            return file.path
        }
        let old = fake("old/claude", version: "2.0.10")
        let new = fake("new/claude", version: "2.1.318")
        let env = ["PATH": "/usr/bin:/bin"]
        let found = await ClaudeLocator.locate(home: dir.url, override: old, shellPath: dir.path("new").path, environment: env)
        #expect(found == .found(ClaudeInstallation(path: new, version: ClaudeVersion(2, 1, 318))))
        let tooOld = await ClaudeLocator.locate(home: dir.url, override: old, shellPath: nil, environment: env)
        if case .tooOld(let install) = tooOld { #expect(install.path == old) } else { Issue.record("expected tooOld") }
        let none = await ClaudeLocator.locate(home: dir.path("empty"), override: nil, shellPath: "/nonexistent", environment: env)
        if case .notFound(let searched) = none { #expect(!searched.isEmpty) } else if case .found = none {
            // A real Homebrew install on this Mac is acceptable here.
        }
    }

    @Test func loginArguments() {
        #expect(ClaudeCommands.login(email: nil) == ["auth", "login", "--claudeai"])
        #expect(ClaudeCommands.login(email: " a@example.com ") == ["auth", "login", "--claudeai", "--email", "a@example.com"])
        #expect(ClaudeCommands.login(email: "") == ["auth", "login", "--claudeai"])
    }

    @Test func sessionArguments() {
        let id = UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF")!
        let args = ClaudeCommands.session(.init(name: "shop", start: .new(conversationId: id), remoteControl: true,
                                                chrome: true, settingsJSON: "{\"a\":1}", mcpConfigFile: "/x/mcp.json"))
        #expect(args == ["--session-id", "6f9619ff-8b86-d011-b42d-00c04fc964ff", "--settings", "{\"a\":1}",
                         "--mcp-config", "/x/mcp.json", "--chrome", "--name", "shop", "--remote-control", "shop"])
        // --mcp-config takes several values, so it's never the last flag.
        let mcpIndex = args.firstIndex(of: "--mcp-config")!
        #expect(args[mcpIndex + 2].hasPrefix("--"))
        let resume = ClaudeCommands.session(.init(name: "--danger\nname", start: .resume(conversationId: "abc"), remoteControl: false))
        #expect(resume == ["--resume", "abc", "--name", "danger name"])
        // Picking from Claude Code's list: `--resume` alone, and a flag follows, so nothing is read as an id.
        let pick = ClaudeCommands.session(.init(name: "app", start: .pick, remoteControl: true, settingsJSON: "{}"))
        #expect(pick == ["--resume", "--settings", "{}", "--name", "app", "--remote-control", "app"])
        #expect(ClaudeCommands.session(.init(name: "app", start: .pick, remoteControl: false)) == ["--resume", "--name", "app"])
        // No name: Claude Code names the conversation, and claude.ai shows that name.
        let unnamed = ClaudeCommands.session(.init(name: nil, start: .new(conversationId: id), remoteControl: true))
        #expect(unnamed == ["--session-id", "6f9619ff-8b86-d011-b42d-00c04fc964ff", "--remote-control"])
    }

    @Test func conversationNamesFromTheTerminalTitle() {
        #expect(SessionTitle.fromTerminalTitle("✳ Fix the login bug") == "Fix the login bug")
        #expect(SessionTitle.fromTerminalTitle("⠐ Fix the login bug") == "Fix the login bug")
        #expect(SessionTitle.fromTerminalTitle("✳ Claude Code") == nil)
        #expect(SessionTitle.fromTerminalTitle("  ") == nil)
        #expect(SessionTitle.fromTerminalTitle("Release notes 2.0") == "Release notes 2.0")
        let record = SessionRecord(accountId: UUID(), name: "app", folder: "/x/app", conversationId: "c",
                                   remoteControl: true, browserControl: false)
        #expect(record.displayTitle == "app")
        var named = record
        named.autoTitle = "Fix the login bug"
        #expect(named.displayTitle == "Fix the login bug")
        named.customTitle = "Login"
        #expect(named.displayTitle == "Login")
    }
}

@Suite("Usage, links and browsers")
struct SmallReadersTests {
    @Test func statusLineReport() throws {
        let report = try #require(UsageReport.parse(Data(Fixtures.statusLine.utf8), modifiedAt: Date()))
        #expect(report.fiveHour?.usedPercent == 23.5)
        #expect(report.fiveHour?.resetsAt == Date(timeIntervalSince1970: 1738425600))
        #expect(report.sevenDay?.usedPercent == 100)
        #expect(report.atLimit)
        #expect(report.model == "Opus")
        #expect(UsageReport.parse(Data("{}".utf8), modifiedAt: Date())?.fiveHour == nil)
    }

    @Test func whatIsLeftSaysSoWithOneWindowOrTwo() {
        func report(_ five: Double?, _ week: Double?) -> UsageReport {
            UsageReport(fiveHour: five.map { .init(usedPercent: $0, resetsAt: nil) }, sevenDay: week.map { .init(usedPercent: $0, resetsAt: nil) },
                        model: nil, sessionId: nil, updatedAt: Date())
        }
        #expect(report(38, 21).leftInWords == "5-hour 62%, week 79% left")
        #expect(report(38, nil).leftInWords == "5-hour 62% left")
        #expect(report(nil, 104).leftInWords == "week 0% left")
        #expect(report(nil, nil).leftInWords == "")
    }

    @Test func usageIsKeptAcrossReportsWithoutLimits() {
        let now = Date()
        let old = UsageReport(fiveHour: nil, sevenDay: .init(usedPercent: 88, resetsAt: now.addingTimeInterval(3600)),
                              model: "Opus", sessionId: "a", updatedAt: now.addingTimeInterval(-60))
        let newer = UsageReport(fiveHour: nil, sevenDay: nil, model: "Opus", sessionId: "a", updatedAt: now)
        let merged = old.merged(withNewer: newer)
        #expect(merged.sevenDay?.usedPercent == 88)
        #expect(merged.updatedAt == now)
        let expired = UsageReport(fiveHour: .init(usedPercent: 50, resetsAt: now.addingTimeInterval(-1)), sevenDay: nil,
                                  model: nil, sessionId: nil, updatedAt: now)
        #expect(!expired.droppingExpired(now: now).hasLimits)
    }


    @Test func remoteLinks() {
        #expect(ClaudeSessionFiles.remoteURL(sessionId: "session_01ABCdef").absoluteString == "https://claude.ai/code/session_01ABCdef")
        #expect(ClaudeSessionFiles.remoteURL(sessionId: "../evil").absoluteString == "https://claude.ai/code")
        #expect(ClaudeSessionFiles.remoteSessionId(inLink: "https://claude.ai/code/session_01XYZ?from=cli") == "session_01XYZ")
        #expect(ClaudeSessionFiles.remoteSessionId(inLink: "https://example.com/code/session_1") == nil)
    }

    @Test func transcriptOfAPickedConversation() {
        let dir = TempDir("transcript")
        dir.write("config/projects/-Users-example-app/abc-123.jsonl", "{}")
        let config = dir.path("config")
        #expect(ClaudeSessionFiles.hasTranscript(configFolder: config, conversationId: "abc-123"))
        #expect(!ClaudeSessionFiles.hasTranscript(configFolder: config, conversationId: "not-there"))
        #expect(!ClaudeSessionFiles.hasTranscript(configFolder: config, conversationId: ""))
        #expect(!ClaudeSessionFiles.hasTranscript(configFolder: config, conversationId: "../abc-123"))
        #expect(!ClaudeSessionFiles.hasTranscript(configFolder: dir.path("nothing"), conversationId: "abc-123"))
    }

    @Test func conversationTitlesFromClaudeCodesFile() throws {
        let dir = TempDir("titles")
        let file = dir.write("config/projects/-x-app/abc.jsonl", "")
        func append(_ line: String) throws {
            let handle = try FileHandle(forWritingTo: file)
            try handle.seekToEnd()
            try handle.write(contentsOf: Data((line + "\n").utf8))
            try handle.close()
        }
        try append(#"{"type":"user","message":{"content":"plan the -title\" release"}}"#)
        try append(#"{"type":"ai-title","aiTitle":"Plan the release notes"}"#)
        var titles = TranscriptTitles().updated(from: file)
        #expect(titles.best(ignoring: nil) == "Plan the release notes")
        // The Claude app's title, then the folder name an earlier Lanes forced with --name.
        try append(#"{"type":"custom-title","customTitle":"Acme main conversation"}"#)
        try append(#"{"type":"custom-title","customTitle":"app"}"#)
        titles = titles.updated(from: file)
        #expect(titles.best(ignoring: nil) == "app")
        #expect(titles.best(ignoring: "app") == "Acme main conversation")
        // A line still being written waits for the next read.
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(#"{"type":"custom-title","customTitle":"Half"#.utf8))
        try handle.close()
        let before = titles
        titles = titles.updated(from: file)
        #expect(titles.best(ignoring: "app") == before.best(ignoring: "app"))
        try append(#" written"}"#)
        titles = titles.updated(from: file)
        #expect(titles.best(ignoring: "app") == "Half written")
        #expect(ClaudeSessionFiles.transcript(configFolder: dir.path("config"), conversationId: "abc") == file)
        #expect(ClaudeSessionFiles.transcript(configFolder: dir.path("config"), conversationId: "../abc") == nil)
    }

    @Test func savedConversationsForAFolder() {
        let dir = TempDir("count")
        let project = dir.mkdir("dev/app")
        let key = ProjectKey.sanitize(project.path)
        dir.write("config/projects/\(key)/one.jsonl", "{}")
        dir.write("config/projects/\(key)/two.jsonl", "{}")
        dir.write("config/projects/\(key)/notes.txt", "")
        _ = dir.mkdir("config/projects/\(key)/one")
        #expect(ClaudeSessionFiles.conversationCount(configFolder: dir.path("config"), projectFolder: project) == 2)
        #expect(ClaudeSessionFiles.conversationCount(configFolder: dir.path("empty"), projectFolder: project) == 0)
    }

    @Test func remoteIdFromSessionFile() throws {
        let dir = TempDir("sessions")
        dir.write("sessions/123.json", #"{"pid":123,"bridgeSessionId":"session_01abc","status":"idle"}"#)
        dir.write("sessions/124.json", #"{"pid":124,"bridgeSessionId":"not-a-session"}"#)
        #expect(ClaudeSessionFiles.remoteSessionId(configFolder: dir.url, pid: 123) == "session_01abc")
        #expect(ClaudeSessionFiles.remoteSessionId(configFolder: dir.url, pid: 124) == nil)
        #expect(ClaudeSessionFiles.remoteSessionId(configFolder: dir.url, pid: 999) == nil)
    }

    @Test func chromeProfiles() {
        let localState = """
        {"profile":{"profiles_order":["Profile 1","Default"],
         "info_cache":{"Default":{"name":"Person 1","user_name":""},
                       "Profile 1":{"name":"Work","user_name":"w@example.com"}}}}
        """
        let profiles = ChromiumProfiles.parse(localState: Data(localState.utf8))
        #expect(profiles.map(\.directory) == ["Profile 1", "Default"])
        #expect(profiles[0].displayName == "Work (w@example.com)")
        #expect(profiles[1].displayName == "Person 1")
        #expect(ChromiumProfiles.parse(localState: Data("{}".utf8)).isEmpty)
    }

    @Test func claudeInChromeBrowsers() {
        #expect(BrowserChoice(bundleIdentifier: "com.google.Chrome", displayName: "Chrome").supportsClaudeInChrome)
        #expect(!BrowserChoice(bundleIdentifier: "com.apple.Safari", displayName: "Safari").supportsClaudeInChrome)
        #expect(!BrowserChoice.systemDefault.supportsClaudeInChrome)
    }
}
