import Foundation
import Testing
@testable import LanesCore

@Suite("Clean start-up settings")
struct EnvironmentTests {
    let home = URL(fileURLWithPath: "/Users/example")

    func inputs(shell: [String: String]?, lanes: [String: String] = [:], folder: ConfigFolder = .custom(path: "/Users/example/.claude-accounts/work"),
                allowed: Set<String> = [], browser: BrowserChoice = .systemDefault) -> LaunchEnvironment.Inputs {
        LaunchEnvironment.Inputs(lanesEnvironment: lanes, shellEnvironment: shell, home: home, userName: "example",
                                 folder: folder, browser: browser, browserScript: "/Apps/Lanes.app/Contents/Resources/bin/lanes-open-url",
                                 claudeExecutable: "/Users/example/.local/bin/claude", allowed: allowed,
                                 localeIdentifier: "en_US", appVersion: "1.0")
    }

    @Test func userAndHomeAlwaysPresent() {
        // Without USER, Claude Code can't find the sign-in in the Keychain.
        let env = LaunchEnvironment.build(inputs(shell: nil, lanes: [:])).variables
        #expect(env["USER"] == "example")
        #expect(env["LOGNAME"] == "example")
        #expect(env["HOME"] == "/Users/example")
    }

    @Test func passesOnlyTheShortListFromLanesOwnEnvironment() {
        // Lanes started from the Claude app's terminal must not pass that app's variables on.
        let lanes = ["USER": "example", "TMPDIR": "/tmp/x/", "SSH_AUTH_SOCK": "/tmp/agent",
                     "ANTHROPIC_BASE_URL": "http://127.0.0.1:9999", "CLAUDECODE": "1",
                     "CLAUDE_CODE_OAUTH_SCOPES": "x", "CLAUDE_CODE_USER_EMAIL": "person@example.com", "PATH": "/weird"]
        let env = LaunchEnvironment.build(inputs(shell: ["PATH": "/opt/homebrew/bin:/usr/bin:/bin"], lanes: lanes)).variables
        #expect(env["ANTHROPIC_BASE_URL"] == nil)
        #expect(env["CLAUDECODE"] == nil)
        #expect(env["CLAUDE_CODE_OAUTH_SCOPES"] == nil)
        #expect(env["CLAUDE_CODE_USER_EMAIL"] == nil)
        #expect(env["SSH_AUTH_SOCK"] == "/tmp/agent")
        #expect(env["TMPDIR"] == "/tmp/x/")
        #expect(env["PATH"]?.hasPrefix("/opt/homebrew/bin") == true)
    }

    @Test func leavesOutSignInAndRemoteControlBreakers() {
        let shell = ["ANTHROPIC_API_KEY": "sk-test", "ANTHROPIC_AUTH_TOKEN": "t", "ANTHROPIC_BASE_URL": "https://proxy",
                     "CLAUDE_CODE_OAUTH_TOKEN": "o", "CLAUDE_CODE_USE_BEDROCK": "1", "DISABLE_GROWTHBOOK": "1",
                     "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC": "1", "CLAUDE_CONFIG_DIR": "/elsewhere",
                     "BROWSER": "firefox", "GOPATH": "/go", "HTTPS_PROXY": "http://corp:8080",
                     "ANTHROPIC_DEFAULT_HAIKU_MODEL": "claude-haiku-x"]
        let result = LaunchEnvironment.build(inputs(shell: shell))
        let env = result.variables
        for name in ["ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "ANTHROPIC_BASE_URL", "CLAUDE_CODE_OAUTH_TOKEN",
                     "CLAUDE_CODE_USE_BEDROCK", "DISABLE_GROWTHBOOK", "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC"] {
            #expect(env[name] == nil, "\(name) should be left out")
        }
        // Lanes' own values replace these.
        #expect(env["CLAUDE_CONFIG_DIR"] == "/Users/example/.claude-accounts/work")
        #expect(env["BROWSER"] == "/Apps/Lanes.app/Contents/Resources/bin/lanes-open-url")
        // Ordinary variables and model choices pass.
        #expect(env["GOPATH"] == "/go")
        #expect(env["HTTPS_PROXY"] == "http://corp:8080")
        #expect(env["ANTHROPIC_DEFAULT_HAIKU_MODEL"] == "claude-haiku-x")
        // The person sees what was left out, with a reason.
        let names = result.leftOut.map(\.name)
        #expect(names.contains("ANTHROPIC_API_KEY"))
        #expect(names.contains("DISABLE_GROWTHBOOK"))
        #expect(!names.contains("GOPATH"))
        #expect(result.leftOut.allSatisfy { !$0.reason.isEmpty })
    }

    @Test func shellAgentWinsButIdentityStays() {
        let lanes = ["USER": "example", "SSH_AUTH_SOCK": "/launchd/agent"]
        let shell = ["SSH_AUTH_SOCK": "/1password/agent.sock", "USER": "someone-else", "HOME": "/elsewhere"]
        let env = LaunchEnvironment.build(inputs(shell: shell, lanes: lanes)).variables
        #expect(env["SSH_AUTH_SOCK"] == "/1password/agent.sock")
        #expect(env["USER"] == "example")
        #expect(env["HOME"] == "/Users/example")
    }

    @Test func personCanLetAVariableThrough() {
        let env = LaunchEnvironment.build(inputs(shell: ["ANTHROPIC_API_KEY": "sk-test"], allowed: ["ANTHROPIC_API_KEY"])).variables
        #expect(env["ANTHROPIC_API_KEY"] == "sk-test")
    }

    @Test func standardFolderHasNoConfigDir() {
        let env = LaunchEnvironment.build(inputs(shell: ["CLAUDE_CONFIG_DIR": "/x"], folder: .standard)).variables
        #expect(env["CLAUDE_CONFIG_DIR"] == nil)
    }

    @Test func terminalAndLanguage() {
        let env = LaunchEnvironment.build(inputs(shell: ["TERM": "dumb", "TERM_PROGRAM": "iTerm.app"])).variables
        #expect(env["TERM"] == "xterm-256color")
        #expect(env["COLORTERM"] == "truecolor")
        #expect(env["TERM_PROGRAM"] == "Lanes")
        #expect(env["LANG"] == "en_US.UTF-8")
        let withLang = LaunchEnvironment.build(inputs(shell: ["LANG": "ar_JO.UTF-8"])).variables
        #expect(withLang["LANG"] == "ar_JO.UTF-8")
    }

    @Test func pathFallbackAndClaudeFolder() {
        let none = LaunchEnvironment.build(inputs(shell: nil)).variables
        #expect(none["PATH"]?.contains("/opt/homebrew/bin") == true)
        #expect(none["PATH"]?.contains("/Users/example/.local/bin") == true)
        let shellPath = LaunchEnvironment.build(inputs(shell: ["PATH": "/usr/bin:/bin"])).variables
        #expect(shellPath["PATH"] == "/usr/bin:/bin:/Users/example/.local/bin")
    }

    @Test func browserVariables() {
        let chrome = BrowserChoice(bundleIdentifier: "com.google.Chrome", profileDirectory: "Profile 1", displayName: "Chrome")
        let env = LaunchEnvironment.build(inputs(shell: [:], browser: chrome)).variables
        #expect(env["LANES_BROWSER_BUNDLE_ID"] == "com.google.Chrome")
        #expect(env["LANES_BROWSER_PROFILE"] == "Profile 1")
    }

    @Test func envpIsSortedKeyEqualsValue() {
        let envp = LaunchEnvironment.build(inputs(shell: ["B": "2", "A": "1=x"])).envp
        #expect(envp == envp.sorted())
        #expect(envp.contains("A=1=x"))
    }

    @Test func parsesShellOutputBetweenMarkers() {
        var data = Data("Welcome banner\n__LANES_ENV_BEGIN__".utf8)
        data.append(Data("PATH=/a:/b\0MULTI=line1\nline2\0EQ=a=b\0".utf8))
        data.append(Data("__LANES_ENV_END__trailing".utf8))
        let env = ShellEnvironment.parse(data)
        #expect(env?["PATH"] == "/a:/b")
        #expect(env?["MULTI"] == "line1\nline2")
        #expect(env?["EQ"] == "a=b")
        #expect(ShellEnvironment.parse(Data("no markers".utf8)) == nil)
    }

    @Test func capturesALoginShellWithoutLeakingLanesEnvironment() async throws {
        // A fake home whose zsh start-up files export a variable, so the person's real files aren't run.
        let dir = TempDir("shell")
        dir.write(".zprofile", "export LANES_TEST_FROM_PROFILE=yes\nexport PATH=/opt/test/bin:$PATH\n")
        dir.write(".zshrc", "echo 'noise from zshrc'\nexport FROM_ZSHRC=1\n")
        let base = ShellEnvironment.baseEnvironment(from: ["USER": "example", "ANTHROPIC_API_KEY": "leak"],
                                                    home: dir.url, userName: "example", shell: "/bin/zsh",
                                                    localeIdentifier: "en_US")
        #expect(base["ANTHROPIC_API_KEY"] == nil)
        let env = await ShellEnvironment.capture(shell: "/bin/zsh", base: base, timeout: 15)
        let captured = try #require(env)
        #expect(captured["LANES_TEST_FROM_PROFILE"] == "yes")
        #expect(captured["FROM_ZSHRC"] == "1")
        #expect(captured["PATH"]?.hasPrefix("/opt/test/bin") == true)
        #expect(captured["ANTHROPIC_API_KEY"] == nil)
    }
}
