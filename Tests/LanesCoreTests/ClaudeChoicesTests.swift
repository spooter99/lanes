import Foundation
import Testing
@testable import LanesCore

@Suite("Claude Code's settings, chosen in Lanes")
struct ClaudeChoicesTests {
    private func json(_ choices: ClaudeChoices) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: choices.settings, options: [.sortedKeys, .withoutEscapingSlashes]), as: UTF8.self)
    }

    @Test func nothingChosenSaysNothing() throws {
        #expect(ClaudeChoices().isEmpty)
        #expect(ClaudeChoices().settings.isEmpty)
        #expect(String(decoding: try JSONEncoder().encode(ClaudeChoices()), as: UTF8.self) == "{}")
    }

    @Test func choicesAreTheDocumentedKeys() throws {
        var choices = ClaudeChoices()
        choices.model = "opus"
        choices.effort = .xhigh
        choices.startMode = .manual
        choices.outputStyle = "Concise"
        choices.language = "french"
        choices.compactAt = 300_000
        choices.copyFrom = .head
        choices.switches = [.thinking: false, .commitName: false, .sessionLink: false, .sandbox: true, .claudeAiConnectors: false]
        choices.rules = PermissionRules(allow: ["Bash(npm test *)"], deny: ["Read(./.env)"])
        choices.folders = ["~/notes"]
        choices.servers = ["github": false, "docs.search": false, "notion": true]
        choices.plugins = ["review@acme.tools": false]
        choices.skills = ["my.skill": false, "deploy": true]
        #expect(try json(choices) == #"{"alwaysThinkingEnabled":false,"attribution":{"commit":"","sessionUrl":false},"autoCompactWindow":300000,"#
            + #""deniedMcpServers":[{"serverName":"docs.search"},{"serverName":"github"}],"disableClaudeAiConnectors":true,"effortLevel":"xhigh","#
            + #""enabledPlugins":{"review@acme.tools":false},"language":"french","model":"opus","outputStyle":"Concise","#
            + #""permissions":{"additionalDirectories":["~/notes"],"allow":["Bash(npm test *)"],"defaultMode":"default","deny":["Read(./.env)"]},"#
            + #""sandbox":{"enabled":true},"skillOverrides":{"deploy":"on","my.skill":"off"},"worktree":{"baseRef":"head"}}"#)
        // Remote Control is a flag of each session, never one of these keys.
        choices = ClaudeChoices()
        choices.remoteControl = false
        #expect(choices.settings.isEmpty)
    }

    @Test func theyReadBackTheSame() {
        var choices = ClaudeChoices()
        for item in ClaudeChoices.Switch.allCases { choices.switches[item] = !item.usual }
        choices.model = "claude-opus-5-5"
        choices.startMode = .bypass
        choices.rules = PermissionRules(allow: ["Read"], ask: ["Bash(git push *)"], deny: ["WebFetch"])
        choices.plugins = ["a@b": true]
        choices.skills = ["x": false]
        #expect(ClaudeChoices(settings: choices.settings) == choices)
    }

    @Test func anAccountsChoicesWinOneByOne() {
        var all = ClaudeChoices(), own = ClaudeChoices()
        all.model = "opus"
        all.effort = .high
        all.switches = [.recap: false, .checkpoints: false]
        all.servers = ["github": false, "notion": false]
        all.rules = PermissionRules(allow: ["Bash(ls *)"], deny: ["Read(.env)"])
        all.folders = ["/a"]
        own.model = "haiku"
        own.switches = [.recap: true]
        own.servers = ["github": true]
        own.rules = PermissionRules(allow: ["Bash(ls *)", "Bash(npm test *)"])
        own.folders = ["/b"]
        let both = all.with(own)
        #expect(both.model == "haiku")
        #expect(both.effort == .high)
        #expect(both.switches == [.recap: true, .checkpoints: false])
        // Back on for this account: Claude Code has no way to take a name off its list, so it isn't put on it.
        #expect((both.settings["deniedMcpServers"] as? [[String: String]]) == [["serverName": "notion"]])
        #expect(both.rules == PermissionRules(allow: ["Bash(ls *)", "Bash(npm test *)"], deny: ["Read(.env)"]))
        #expect(both.folders == ["/a", "/b"])
        #expect(all.with(ClaudeChoices()) == all)
    }

    @Test func aFileSaysMoreThanLanesKeeps() {
        let file: [String: Any] = ["model": "sonnet", "includeCoAuthoredBy": false, "env": ["API_KEY": "sk-secret-1"], "apiKeyHelper": "secret-2",
                                   "permissions": ["allow": ["Bash(ls)"], "defaultMode": "from the future"], "skillOverrides": ["a": "name-only", "b": "off"]]
        let read = ClaudeChoices(settings: file)
        #expect(read.model == "sonnet")
        #expect(read.startMode == nil)
        #expect(read.switches == [.commitName: false, .pullRequestName: false])
        #expect(read.skills == ["a": true, "b": false])
        #expect(!"\(read)".contains("secret"))
        #expect(ClaudeChoices(settings: ["attribution": false]).switches == [.commitName: false, .pullRequestName: false, .sessionLink: false])
        // Not yes or no, not a list: left out, not a crash.
        #expect(ClaudeChoices(settings: ["fastMode": "yes", "permissions": "all", "enabledPlugins": ["x"], "autoCompactWindow": "big"]).isEmpty)
    }

    @Test func onOverAnOffIsClaudesOwnWords() throws {
        var all = ClaudeChoices(), own = ClaudeChoices()
        all.switches = [.commitName: false]
        own.switches = [.commitName: true]
        #expect(try json(all.with(own)) == #"{"attribution":{"commit":"Co-Authored-By: Claude <noreply@anthropic.com>"}}"#)
    }

    @Test func modelAndModeStayWithAnEarlierConversation() {
        var choices = ClaudeChoices()
        choices.model = "opus"
        choices.startMode = .plan
        choices.language = "french"
        #expect(choices.whenResumed.model == nil)
        #expect(choices.whenResumed.startMode == nil)
        #expect(choices.whenResumed.language == "french")
    }

    @Test func whereAValueComesFrom() {
        #expect(ClaudeChoiceSource.of("a", everyAccount: "b", account: "c") == ("a", .here))
        #expect(ClaudeChoiceSource.of(nil, everyAccount: "b", account: "c") == ("b", .everyAccount))
        #expect(ClaudeChoiceSource.of(nil, everyAccount: nil, account: "c") == ("c", .account))
        #expect(ClaudeChoiceSource.of(String?.none, everyAccount: nil, account: nil) == (nil, .usual))
    }

    // MARK: Saved files

    /// An accounts.json from 0.10, before any of this.
    private let old = #"""
    {"version":1,"accounts":[{"id":"11111111-1111-1111-1111-111111111111","name":"Work","color":"teal","folder":{"custom":{"path":"/tmp/w"}},
     "browser":{"displayName":"Default browser"},"sharing":{"memory":true,"instructions":true,"skills":true,"settings":true,"mcpServers":true},
     "browserControl":false,"allowedVariables":[],"applySharingNow":false,"createdAt":"2026-11-04T10:00:00Z"}],
     "preferences":{"resumeSessionsOnLaunch":true,"terminalFontSize":15,"appearance":"dark"}}
    """#

    @Test func anOlderFileOpens() throws {
        let dir = TempDir()
        let state = AccountStore(file: dir.write("accounts.json", old)).loadOrSetAside().state
        #expect(state.accounts.map(\.name) == ["Work"])
        #expect(state.accounts[0].claude.isEmpty)
        #expect(state.preferences.claude.isEmpty)
        #expect(state.preferences.terminalFontSize == 15)
    }

    @Test func aFileWithThingsFromTheFutureKeepsTheRest() throws {
        let dir = TempDir()
        let newer = #"{"model":"opus","effort":"boundless","startMode":"plan","switches":{"thinking":false,"telepathy":true},"rules":{"allow":["Read"],"maybe":[]},"plugins":{"a@b":true},"skills":7,"mood":{"x":1}}"#
        let text = old.replacingOccurrences(of: #""browserControl":false"#, with: #""browserControl":false,"claude":\#(newer)"#)
            .replacingOccurrences(of: #""appearance":"dark""#, with: #""appearance":"dark","claude":\#(newer)"#)
        let state = AccountStore(file: dir.write("accounts.json", text)).loadOrSetAside().state
        for claude in [state.accounts[0].claude, state.preferences.claude] {
            #expect(claude.model == "opus")
            #expect(claude.effort == nil)
            #expect(claude.startMode == .plan)
            #expect(claude.switches == [.thinking: false])
            #expect(claude.rules.allow == ["Read"])
            #expect(claude.plugins == ["a@b": true])
            #expect(claude.skills.isEmpty)
        }
    }

    @Test func savedAndOpenedAgain() throws {
        var choices = ClaudeChoices()
        choices.model = "opus"
        choices.switches = [.fastMode: true]
        choices.remoteControl = false
        choices.rules.deny = ["Read(.env)"]
        choices.servers = ["github": false]
        let data = try JSONEncoder().encode(choices)
        #expect(try JSONDecoder().decode(ClaudeChoices.self, from: data) == choices)
        // By name, so a newer Lanes and a person can read it.
        #expect(String(decoding: data, as: UTF8.self).contains(#""switches":{"fastMode":true}"#))
    }
}

@Suite("Permission rules")
struct PermissionRuleTests {
    private let home = URL(fileURLWithPath: "/Users/sam")

    @Test func fromPlainWords() {
        #expect(PermissionRule.run(" npm test ") == "Bash(npm test *)")
        #expect(PermissionRule.run("git log * main") == "Bash(git log * main)")
        #expect(PermissionRule.run("  ") == "")
        #expect(PermissionRule.files("/Users/sam/notes", change: false, home: home, isFolder: true) == "Read(~/notes/**)")
        #expect(PermissionRule.files("/Users/samantha/x.txt", change: false, home: home) == "Read(//Users/samantha/x.txt)")
        #expect(PermissionRule.files("/etc/hosts", change: true, home: home) == "Edit(//etc/hosts)")
        #expect(PermissionRule.files("/Users/sam", change: false, home: home, isFolder: true) == "Read(~/**)")
        #expect(PermissionRule.files(".env", change: false, home: home) == "Read(.env)")
        #expect(PermissionRule.files("secrets/", change: false, home: home) == "Read(secrets/**)")
        #expect(PermissionRule.fetch("https://Docs.Swift.org/book?x=1") == "WebFetch(domain:docs.swift.org)")
        #expect(PermissionRule.fetch("*.swift.org") == "WebFetch(domain:*.swift.org)")
        #expect(PermissionRule.connection("github") == "mcp__github__*")
        #expect(PermissionRule.connection("plugin:my-plugin:database tools") == "mcp__plugin_my-plugin_database_tools__*")
        #expect(PermissionRule.connection("claude.ai Slack") == "mcp__claude_ai_Slack__*")
    }

    @Test func whatTheBuilderMakesIsAlwaysAccepted() {
        for rule in [PermissionRule.run("npm test"), PermissionRule.files("/Users/sam/a (b)", change: true, home: home, isFolder: true), PermissionRule.files("/opt/x", change: false, home: home),
                     PermissionRule.fetch("example.com/x"), PermissionRule.connection("a.b c")] {
            for answer in PermissionRules.Answer.allCases { #expect(PermissionRule.problem(rule, as: answer) == nil, "\(rule)") }
        }
    }

    @Test(arguments: ["Bash", "Bash(npm run build)", "Bash(npm run *)", "Read(./.env)", "Read(~/.zshrc)", "Edit(//tmp/x)", "Edit(./Finance (2024)/**)", "WebFetch(domain:example.com)", "WebSearch",
                      "mcp__github", "mcp__github__*", "mcp__github__get_*", "Agent(Explore)", "Skill(deploy *)", "Write", "Write(*)", "Bash(grep \"a|b\" *)"])
    func rulesFromTheDocsAreFine(_ rule: String) {
        #expect(PermissionRule.problem(rule, as: .allow) == nil)
        #expect(PermissionRule.problem(rule, as: .deny) == nil)
    }

    @Test(arguments: ["", "Bash(ls) x", "Bash(ls", "ls -la", "Bash()", "bash(ls *)", "Bsh", "Write(docs/**)", "Grep(docs/**)", "Read(/Users/sam/x)", "Bash(command:rm *)", "Bash(cd x && rm y)",
                      "WebFetch(example.com)", "WebFetch(domain:example.com/x)", "WebSearch(cats)", "*", "B*", "mcp__*", "mcp__github__create_issue(repo:x)"])
    func whatClaudeCodeWouldIgnoreIsCaught(_ rule: String) {
        #expect(PermissionRule.problem(rule, as: .allow) != nil)
    }

    @Test func denyingTakesMore() {
        for rule in ["*", "mcp__*", "mcp__github__create_issue(repo:x)", "Agent(model:opus)"] { #expect(PermissionRule.problem(rule, as: .deny) == nil, "\(rule)") }
        #expect(PermissionRule.problem("mcp__github(repo:x)", as: .deny) != nil)
        #expect(PermissionRule.problem("bash", as: .deny)?.contains("Did you mean Bash?") == true)
        #expect(PermissionRule.problem("Read(/etc/hosts)", as: .deny)?.contains("Read(//etc/hosts)") == true)
    }

    @Test(arguments: [("Bash(npm test *)", "Commands that start with npm test"), ("Bash(npm run:*)", "Commands that start with npm run"), ("Bash(npm run build)", "The command npm run build"),
                      ("Bash(git * main)", "Commands like git * main"), ("Bash", "Every command"), ("Read(~/notes/**)", "Reading files in ~/notes"), ("Read(./.env)", "Reading .env"),
                      ("Edit(//tmp/x)", "Changing /tmp/x"), ("WebFetch(domain:swift.org)", "Opening swift.org"), ("WebFetch(domain:*.swift.org)", "Opening any site under swift.org"),
                      ("mcp__github__*", "Everything github offers"), ("mcp__github", "Everything github offers"), ("mcp__github__create_issue", "github: create issue"),
                      ("mcp__claude_ai_Slack__*", "Everything Slack (claude.ai) offers"), ("Something(odd)", "Something(odd)")])
    func readBackInPlainWords(_ rule: String, _ words: String) {
        #expect(PermissionRule.words(rule) == words)
    }
}
