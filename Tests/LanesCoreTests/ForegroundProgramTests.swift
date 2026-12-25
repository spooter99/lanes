import Foundation
import Testing
@testable import LanesCore

@Suite("Claude Code started by hand in a terminal")
struct ForegroundProgramTests {
    @Test func knowsClaudeCodesInstalls() {
        #expect(ForegroundProgram.isClaude(path: "/Users/me/.local/share/claude/versions/2.1.333", claudePath: nil))
        #expect(ForegroundProgram.isClaude(path: "/opt/homebrew/bin/claude", claudePath: nil))
        #expect(!ForegroundProgram.isClaude(path: "/bin/zsh", claudePath: nil))
        #expect(!ForegroundProgram.isClaude(path: "/usr/bin/vim", claudePath: "/usr/local/bin/claude"))
        #expect(!ForegroundProgram.isClaude(path: "/Users/me/app/versions/1.0", claudePath: nil))
    }

    @Test func theFileLanesRunsCountsThroughItsLink() throws {
        let dir = TempDir("fg")
        let real = dir.path("2.1.333-real")
        try Data("x".utf8).write(to: real)
        let link = dir.path("my-claude-link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        // Lanes runs the link; the process runs the file it points to.
        #expect(ForegroundProgram.isClaude(path: real.path, claudePath: link.path))
    }

    @Test func readsARunningProgramsFile() throws {
        let path = try #require(ForegroundProgram.executablePath(getpid()))
        #expect(path.hasPrefix("/"))
        #expect(ForegroundProgram.executablePath(-1) == nil)
    }
}

@Suite("How Lanes looks")
struct AppearanceTests {
    @Test func glassIsKeptAndOlderSettingsMatchTheMac() throws {
        var preferences = Preferences()
        #expect(preferences.appearance == .system)
        preferences.appearance = .glass
        let data = try JSONEncoder().encode(preferences)
        #expect(try JSONDecoder().decode(Preferences.self, from: data).appearance == .glass)
        // Settings saved before the choice existed, or by a newer Lanes with another look.
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        object.removeValue(forKey: "appearance")
        #expect(try JSONDecoder().decode(Preferences.self, from: JSONSerialization.data(withJSONObject: object)).appearance == .system)
        object["appearance"] = "sparkly"
        #expect(try JSONDecoder().decode(Preferences.self, from: JSONSerialization.data(withJSONObject: object)).appearance == .system)
    }
}

extension AppearanceTests {
    @Test func terminalsFollowTheTheme() {
        var preferences = Preferences()
        for (palette, dark, light) in [(Preferences.Palette.purple, Preferences.TerminalTheme.night, Preferences.TerminalTheme.day),
                                       (.calm, .dark, .light)] {
            preferences.palette = palette
            for (appearance, whenDark, whenLight) in [(Preferences.Appearance.system, dark, light), (.glass, dark, light),
                                                      (.dark, dark, dark), (.light, light, light), (.matrix, .matrix, .matrix)] {
                preferences.appearance = appearance
                #expect(preferences.terminalTheme(macIsDark: true) == whenDark)
                #expect(preferences.terminalTheme(macIsDark: false) == whenLight)
            }
        }
    }
}
