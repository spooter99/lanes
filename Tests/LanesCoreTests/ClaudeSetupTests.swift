import Foundation
import Testing
@testable import LanesCore

@Suite("What's set up for Claude, read from its files")
struct ClaudeSetupTests {
    @Test func theAccountsSettingsWithoutTheirValues() {
        let dir = TempDir()
        dir.write("settings.json", #"""
        {"model":"opus","env":{"ANTHROPIC_MODEL":"secret-model","MY_KEY":"sk-secret"},"autoMemoryDirectory":"~/mem",
         "hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"TOKEN=sk-secret node ~/.claude/hooks/check.js --key sk-secret"}]}],
                  "Stop":[{"hooks":[{"type":"http","url":"https://hooks.example.com/x?key=sk-secret"},{"type":"command","command":"/usr/bin/afplay /tmp/done.aiff"}]}]},
         "permissions":{"allow":["Bash(ls *)","Read(~/a)"]}}
        """#)
        dir.write("main/settings.json", #"{"permissions":{"allow":["Bash(ls *)"]}}"#)
        let setup = ClaudeSetup.read(accountFolder: dir.url, mainFolder: dir.path("main"), passed: ["CLAUDE_CODE_EFFORT_LEVEL", "PATH"])
        #expect(setup.says.model == "opus")
        #expect(setup.variables == ["ANTHROPIC_MODEL", "CLAUDE_CODE_EFFORT_LEVEL"])
        #expect(setup.sharedRules.allow == ["Bash(ls *)"])
        #expect(setup.memoryFolder == "~/mem")
        #expect(setup.hooks.map(\.runs) == ["node check.js", "hooks.example.com", "afplay"])
        #expect(setup.hooks[0].matcher == "Bash")
        #expect(setup.hooks[0].when == "Before Claude uses a tool")
        #expect(!"\(setup)".contains("secret"))
    }

    @Test func noFileAndABrokenOne() {
        let dir = TempDir()
        #expect(ClaudeSetup.read(accountFolder: dir.url) == ClaudeSetup())
        dir.write("settings.json", #"{"model":"opus",}}"#)
        #expect(ClaudeSetup.read(accountFolder: dir.url).unreadable)
    }

    // MARK: Connections

    private let config = #"""
    {"oauthAccount":{"emailAddress":"secret@example.com"},"mcpServers":{
      "notion":{"type":"http","url":"https://user:sk-secret@mcp.notion.com/mcp?key=sk-secret","headers":{"Authorization":"Bearer sk-secret"}},
      "airtable":{"command":"npx","args":["-y","airtable-mcp-server","--api-key","sk-secret"],"env":{"AIRTABLE_API_KEY":"sk-secret"}},
      "local":{"command":"/opt/tools/bin/server","args":["--token=sk-secret"]},"odd":{"command":"npx","args":["--token","sk-secret"]},"broken":"no"},
     "projects":{"/p/shop":{"mcpServers":{"postgres":{"command":"uvx","args":["postgres-mcp","postgres://u:sk-secret@db/x"]}}},"/p/empty":{},
                 "/p/api":{"mcpServers":{"sentry":{"type":"http","url":"https://mcp.sentry.dev/mcp"}}}}}
    """#

    @Test func connectionsWithoutTheirKeys() {
        let dir = TempDir()
        let file = dir.write(".claude.json", config)
        let all = ClaudeConnection.own(globalConfig: file, folders: ["/p/shop"])
        #expect(all.map(\.name) == ["airtable", "local", "notion", "odd", "postgres", "sentry"])
        #expect(all.map(\.reaches) == ["npx airtable-mcp-server", "server", "mcp.notion.com", "npx", "uvx postgres-mcp", "mcp.sentry.dev"])
        #expect(all.map(\.origin) == [.account, .account, .account, .account, .folder("/p/shop"), .folder("/p/api")])
        #expect(!"\(all)".contains("secret"))
        #expect(ClaudeConnection.shared(globalConfig: file).map(\.origin) == Array(repeating: .mainFolder, count: 4))
        #expect(ClaudeConnection.own(globalConfig: dir.path("none.json"), folders: []).isEmpty)
        #expect(all[0].removeArguments == ["mcp", "remove", "--scope", "user", "airtable"])
        #expect(all[4].removeArguments == ["mcp", "remove", "--scope", "local", "postgres"])
    }

    @Test func howConnectionsAreDoing() {
        // The first two lines are as Claude Code 2.1.358 prints them.
        let output = """
        Checking MCP server health…

        files: /usr/bin/true --root /tmp - - Not checked (folder not trusted; run `claude` here)
        web: https://example.invalid/mcp (HTTP) - ✘ Failed to connect — ENOTFOUND: getaddrinfo ENOTFOUND example.invalid
        notion: https://mcp.notion.com/mcp (HTTP) - ✔ Connected
        claude.ai Slack: https://slack.example.com/mcp - ! Needs authentication
        plugin:tools:db: npx db - with - dashes - ✔ Connected
        shop: npx shop - ⏸ Pending approval (run `claude` here and approve when asked)
        off: npx off - ⊘ Disabled for this project (re-enable via /mcp)
        Leading or trailing whitespace in: headers.Authorization
        """
        let states = ClaudeConnection.states(from: output)
        #expect(states.map(\.name) == ["files", "web", "notion", "claude.ai Slack", "plugin:tools:db", "shop", "off"])
        #expect(states.map(\.state) == [.notChecked, .failed("Failed to connect — ENOTFOUND: getaddrinfo ENOTFOUND example.invalid"), .connected, .needsSignIn, .connected, .waitsForYes, .off])
        #expect(ClaudeConnection.states(from: "No MCP servers configured. Use `claude mcp add` to add a server.").isEmpty)
    }

    @Test func addingOneKeepsKeysOffTheCommandLine() throws {
        var new = ClaudeConnection.New()
        new.name = "notion"
        new.target = "https://mcp.notion.com/mcp"
        new.secrets = [("Authorization", "Bearer sk-secret"), ("", "")]
        #expect(new.problem(existing: []) == nil)
        #expect(ClaudeConnection.addArguments(new) == ["mcp", "add-json", "--scope", "user", "notion", "-"])
        #expect(String(decoding: new.json, as: UTF8.self) == #"{"headers":{"Authorization":"Bearer sk-secret"},"type":"http","url":"https://mcp.notion.com/mcp"}"#)
        #expect(new.shown == #"{"headers":{"Authorization":"••••"},"type":"http","url":"https://mcp.notion.com/mcp"}"#)

        new.isSite = false
        new.target = #"npx -y my-server --name "My Files""#
        new.secrets = [("API_KEY", "sk-secret")]
        new.folder = "/p/shop"
        #expect(new.problem(existing: []) == nil)
        #expect(ClaudeConnection.addArguments(new) == ["mcp", "add-json", "--scope", "local", "notion", "-"])
        #expect(String(decoding: new.json, as: UTF8.self) == #"{"args":["-y","my-server","--name","My Files"],"command":"npx","env":{"API_KEY":"sk-secret"},"type":"stdio"}"#)
    }

    @Test func whatCantBeAddedSaysWhy() {
        var new = ClaudeConnection.New()
        new.target = "https://x.example.com"
        #expect(new.problem(existing: []) != nil)
        for name in ["my server", "--scope", "workspace", "taken"] {
            new.name = name
            #expect(new.problem(existing: ["taken"]) != nil, "\(name)")
        }
        new.name = "x"
        #expect(new.problem(existing: []) == nil)
        new.target = "x.example.com"
        #expect(new.problem(existing: []) != nil)
        new.isSite = false
        new.secrets = [("API KEY", "1")]
        #expect(new.problem(existing: [])?.contains("API KEY") == true)
    }

    // MARK: Plugins, skills, notes

    @Test func pluginsAndWhatTheyHold() {
        let dir = TempDir()
        let folder = dir.mkdir("plugins/cache/acme/review/1.2.0")
        dir.write("plugins/cache/acme/review/1.2.0/.claude-plugin/plugin.json", #"{"name":"review","description":"Reviews a change"}"#)
        dir.write("plugins/cache/acme/review/1.2.0/.mcp.json", #"{"mcpServers":{"db":{"command":"npx","args":["db-mcp"]}}}"#)
        dir.write("plugins/cache/acme/review/1.2.0/skills/look/SKILL.md", "---\ndescription: Looks\n---\n")
        dir.write("plugins/installed_plugins.json", #"{"version":2,"plugins":{"review@acme":[{"scope":"user","installPath":"\#(folder.path)","version":"1.2.0"}],"gone@acme":[{"scope":"user","installPath":"/nowhere","version":"1"}]}}"#)
        var settings = ClaudeChoices()
        settings.plugins = ["review@acme": true, "team@other": true]
        let found = ClaudePlugin.list(accountFolder: dir.url, settings: settings)
        #expect(found.map(\.id) == ["gone@acme", "review@acme", "team@other"])
        #expect(found.map { $0.folder != nil } == [false, true, false])
        #expect(found[1].what == "Reviews a change")
        #expect(found[1].holds == ["1 skill", "1 connection"])
        #expect(found[1].connections[0].fullName == "plugin:review:db")
        #expect(ClaudePlugin.list(accountFolder: dir.path("none"), settings: ClaudeChoices()).isEmpty)
    }

    @Test func thePersonsOwnFiles() {
        let dir = TempDir()
        dir.write("skills/deploy/SKILL.md", "---\nname: other\ndescription: >\n  Ships the site\nuser-invocable: false\n---\nbody")
        dir.write("skills/empty/notes.txt", "x")
        dir.write("commands/tidy.md", "# Tidy up\nmore")
        dir.write("agents/a.md", "---\nname: reviewer\ndescription: \"Reads changes\"\n---\n")
        dir.write("output-styles/calm.md", "---\nname: Calm\n---\nBe calm.")
        #expect(ClaudeFile.list(.skill, in: dir.url).map { [$0.name, $0.what, "\($0.hidden)"] } == [["deploy", "Ships the site", "true"]])
        #expect(ClaudeFile.list(.command, in: dir.url).map { [$0.name, $0.what] } == [["tidy", "Tidy up"]])
        #expect(ClaudeFile.list(.agent, in: dir.url).map { [$0.name, $0.what] } == [["reviewer", "Reads changes"]])
        #expect(ClaudeFile.list(.style, in: dir.url).map(\.name) == ["Calm"])
    }

    @Test func instructionsAndNotes() throws {
        let dir = TempDir()
        dir.write("shop/AGENTS.md", "Agents")
        #expect(ClaudeNote.instructions(project: dir.path("shop")).map(\.title) == ["AGENTS.md"])
        dir.write("shop/CLAUDE.md", "Use pnpm")
        dir.write("shop/.claude/rules/tests.md", "---\npaths:\n  - \"*.ts\"\n---\nTest it")
        #expect(ClaudeNote.instructions(project: dir.path("shop")).map(\.title) == ["CLAUDE.md", "rules/tests.md"])

        dir.write("cfg/CLAUDE.md", ClaudeMdImport.adding(importLine: "@~/.claude/CLAUDE.md", to: ""))
        #expect(ClaudeNote.instructions(accountFolder: dir.path("cfg")).map(\.what) == ["Has Claude read the main folder's too"])

        let folder = try #require(ClaudeNote.memoryFolder(project: dir.path("shop"), configFolder: dir.path("cfg"), setting: nil, home: dir.url))
        #expect(folder.path == dir.path("cfg/projects/" + ProjectKey.sanitize(dir.path("shop").path) + "/memory").path)
        #expect(ClaudeNote.memoryFolder(project: dir.path("shop"), configFolder: dir.path("cfg"), setting: "~/mem", home: dir.url)?.path == dir.path("mem").path)
        dir.write("mem/MEMORY.md", "- [Tests](testing.md)")
        dir.write("mem/uses_pnpm.md", "---\ndescription: pnpm, not npm\ntype: feedback\n---\n\nUse pnpm.")
        let notes = ClaudeNote.memory(in: dir.path("mem"))
        #expect(notes.map { [$0.title, $0.what] } == [["The list of notes", "Claude reads this first"], ["Uses pnpm", "pnpm, not npm"]])
        #expect(ClaudeNote.read(notes[1].file)?.text == "Use pnpm.")
        #expect(ClaudeNote.read(notes[1].file, most: 5)?.cut == true)
        #expect(ClaudeNote.memory(in: dir.path("none")).isEmpty)
    }

    @Test func aCommandInWords() {
        #expect(CommandWords.split(#"npx -y "my server" 'a b'\ c "" "#) == ["npx", "-y", "my server", "a b c", ""])
    }
}
