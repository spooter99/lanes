import Foundation
import Testing
@testable import LanesCore

/// Runs the real `claude` in throwaway folders: nothing is signed in, and no
/// real account folder is touched. Skipped when Claude Code isn't installed.
///
/// Opt-in: `LANES_TEST_SIGNED_IN_FOLDER=<a signed-in config folder>` also checks
/// that a signed-in account still reads as signed in with Lanes' environment
/// (it only runs `claude auth status`, which reads).
///
/// Opt-in: `LANES_TEST_BROWSERS_FOLDER=<a signed-in config folder, or "standard" for ~/.claude>`
/// runs the connected-browsers check for that account, as Lanes does. It uses one small request
/// on the account, and saves nothing.
@Suite("The real Claude Code CLI", .serialized)
struct RealClaudeTests {
    static let claudePath: String? = {
        let path = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/claude").path
        return FileManager.default.isExecutableFile(atPath: path) ? path : nil
    }()

    func environment(folder: ConfigFolder, browserScript: String? = nil, extra: [String: String] = [:]) -> [String: String] {
        let info = ProcessInfo.processInfo
        return LaunchEnvironment.build(.init(
            lanesEnvironment: info.environment, shellEnvironment: nil,
            home: FileManager.default.homeDirectoryForCurrentUser, userName: info.userName,
            folder: folder, browser: .systemDefault, browserScript: browserScript,
            claudeExecutable: Self.claudePath, localeIdentifier: "en_US", appVersion: "test", extra: extra)).variables
    }

    @Test(.enabled(if: RealClaudeTests.claudePath != nil))
    func signedOutStatusInAThrowawayFolder() async throws {
        let dir = TempDir("cfg")
        let result = await ProcessRunner.run(Self.claudePath!, ClaudeCommands.authStatus,
                                             environment: environment(folder: .custom(path: dir.url.path)), timeout: 30)
        let output = try result.get()
        #expect(output.exitCode == 1)
        let status = try AuthStatus.parse(output.stdout)
        #expect(!status.loggedIn)
        #expect(status.authMethod == "none")
        #expect(status.configDirectory == dir.url.path)
    }

    @Test(.enabled(if: RealClaudeTests.claudePath != nil))
    func emptySessionListInAThrowawayFolder() async throws {
        let dir = TempDir("cfg")
        let output = try await ProcessRunner.run(Self.claudePath!, ClaudeCommands.agentsJSON,
                                                 environment: environment(folder: .custom(path: dir.url.path)), timeout: 30).get()
        #expect(output.exitCode == 0)
        #expect(try AgentSession.parseList(output.stdout).isEmpty)
    }

    @Test(.enabled(if: RealClaudeTests.claudePath != nil))
    func signInLinkGoesToTheAccountsBrowserScript() async throws {
        // A stand-in browser that only records the link: nobody signs in.
        let dir = TempDir("login")
        let log = dir.path("browser.log")
        let script = dir.write("bin with space/fake browser", "#!/bin/sh\nprintf '%s\\n' \"$@\" >> \"\(log.path)\"\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        let folder = dir.mkdir("cfg")
        _ = await ProcessRunner.run(Self.claudePath!, ClaudeCommands.login(email: "someone@example.com"),
                                    environment: environment(folder: .custom(path: folder.path), browserScript: script.path),
                                    timeout: 8)
        let recorded = try #require(try? String(contentsOf: log, encoding: .utf8))
        let url = try #require(URL(string: recorded.trimmingCharacters(in: .whitespacesAndNewlines)))
        #expect(url.scheme == "https")
        #expect(url.path.contains("oauth/authorize"))
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(items.contains { $0.name == "login_hint" })
    }

    @Test(.enabled(if: RealClaudeTests.claudePath != nil && ProcessInfo.processInfo.environment["LANES_TEST_SIGNED_IN_FOLDER"] != nil))
    func signedInAccountStillReadsSignedIn() async throws {
        let path = ProcessInfo.processInfo.environment["LANES_TEST_SIGNED_IN_FOLDER"]!
        let output = try await ProcessRunner.run(Self.claudePath!, ClaudeCommands.authStatus,
                                                 environment: environment(folder: .custom(path: path)), timeout: 30).get()
        let status = try AuthStatus.parse(output.stdout)
        #expect(status.loggedIn)
        #expect(status.isClaudeAISignIn)
    }

    @Test(.enabled(if: RealClaudeTests.claudePath != nil && ProcessInfo.processInfo.environment["LANES_TEST_BROWSERS_FOLDER"] != nil))
    func connectedBrowsersCheckAnswers() async throws {
        let value = ProcessInfo.processInfo.environment["LANES_TEST_BROWSERS_FOLDER"]!
        let folder: ConfigFolder = value == "standard" ? .standard : .custom(path: value)
        let empty = TempDir("browser-check")
        let output = try await ProcessRunner.run(Self.claudePath!, ClaudeCommands.chromeToolServer,
                                                 environment: environment(folder: folder),
                                                 currentDirectory: empty.url, timeout: 20,
                                                 input: ConnectedBrowsers.requests,
                                                 doneWhen: ConnectedBrowsers.answered).get()
        #expect(!output.timedOut)
        let answer = try #require(ConnectedBrowsers.parse(output.stdout), "Claude in Chrome didn't answer")
        if case .browsers(let list) = answer {
            #expect(list.allSatisfy { !$0.deviceId.isEmpty && !$0.name.isEmpty })
        }
    }
}
