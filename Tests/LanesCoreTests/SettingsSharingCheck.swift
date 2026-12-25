import Foundation
import Testing
@testable import LanesCore

/// The check behind "settings sharing" (PLAN.md decision 5), opt-in because it reads
/// the person's real main settings: `LANES_TEST_SHARE_REAL_SETTINGS=1 make test`.
///
/// It copies `~/.claude/settings.json` into a throwaway folder with Lanes' own code
/// (the real file is only read), then asks Claude Code (`claude doctor`) whether it
/// accepts the result, and checks that no sign-in key came across.
@Suite("Settings sharing check (opt-in)", .serialized)
struct SettingsSharingCheck {
    static let enabled = ProcessInfo.processInfo.environment["LANES_TEST_SHARE_REAL_SETTINGS"] == "1"
        && FileManager.default.isExecutableFile(atPath: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/claude").path)

    @Test(.enabled(if: SettingsSharingCheck.enabled))
    func claudeCodeAcceptsTheCopiedSettings() async throws {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let main = home.appendingPathComponent(".claude")
        let dir = TempDir("settings-check")
        let target = dir.mkdir("account")
        dir.write("account/settings.json", #"{"theme":"light","ownSetting":true}"#)

        let (outcome, state) = try SettingsSync.sync(sourceFolder: main, targetFolder: target, previous: .init())
        guard case .updated = outcome else { Issue.record("expected the settings to be copied: \(outcome)"); return }
        let merged = try #require(dir.json("account/settings.json"))
        #expect(merged["ownSetting"] as? Bool == true)
        for key in EnvironmentPolicy.signInSettingsKeys { #expect(merged[key] == nil) }
        #expect(!state.copied.isEmpty)

        let claude = home.appendingPathComponent(".local/bin/claude").path
        let env = ["HOME": home.path, "USER": ProcessInfo.processInfo.userName, "PATH": "/usr/bin:/bin:\(home.path)/.local/bin",
                   "TERM": "xterm-256color", "CLAUDE_CONFIG_DIR": target.path]
        let output = try await ProcessRunner.run(claude, ["doctor"], environment: env, currentDirectory: dir.mkdir("cwd"),
                                                 timeout: 60).get()
        let text = output.stdoutText + output.stderrText
        #expect(!text.localizedCaseInsensitiveContains("settings error"))
        #expect(!text.localizedCaseInsensitiveContains("invalid settings"))
        #expect(!text.contains("Invalid"))
    }
}
