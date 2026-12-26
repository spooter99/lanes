import AppKit
import Foundation
import Testing
@testable import Lanes
@testable import LanesCore

@Suite("Settings")
@MainActor
struct SettingsTests {
    @Test func aSettingIsFoundByWhatSomeoneWouldCallIt() {
        func first(_ words: String) -> String? { Setting.find(words, accounts: []).first?.title }
        #expect(first("sleep") == Setting.sleepAfter.title)
        #expect(first("dark mode") == Setting.theme.title)
        #expect(first("badge") == Setting.badge.title)
        #expect(first("same brain") == Setting.mainFolder.title)
        #expect(first("telemetry") == Setting.never.title)
        #expect(first("openai") == Setting.useCodex.title && first("antigravity") == Setting.useGemini.title && first("grok") == Setting.useGrok.title)
        #expect(first("sidebar") == "Show or hide the sidebar")
        #expect(first("mcp") != nil && first("xyzzy") == nil && first("  ") == nil)
        // One account's own come once for each.
        let two = [UUID(), UUID()]
        #expect(Setting.find("sign out", accounts: two).filter { $0.title == "Sign-in" }.compactMap(\.account) == two)
    }

    @Test func everySettingFindsItselfAndIsListedOnce() {
        let all = Setting.ofLanes + Setting.ofAgents + Setting.ofClaude + Shortcut.all.map(\.setting)
        #expect(Set(all.map(\.id)).count == all.count)
        for setting in all { #expect(Setting.find(setting.title, accounts: []).contains(setting), "\(setting.title)") }
        #expect(Set(all.map(\.part)) == Set(SettingsPart.allCases))
        #expect(Set(SettingsPart.lanes + SettingsPart.claudeCode + SettingsPart.others + [.accounts]) == Set(SettingsPart.allCases))
    }

    @Test func leavingSettingsShowsWhatWasAskedFor() async throws {
        let home = try TestHome()
        let model = await home.open()
        let account = try await home.account(in: model)
        model.openSettings(account: account)
        #expect(model.settingsPart == .accounts && model.settingsAccount == account)
        model.openSettings(.keyboard)
        #expect(model.settingsPart == .keyboard && model.settingsAccount == nil)
        model.openPage(.home)
        #expect(model.settingsPart == nil)
        model.prepareToQuit()
    }

    @Test func notificationsSayWhatWaitsAndWhatFinished() async throws {
        let home = try TestHome()
        var said: [String] = []
        try await nobodyListens()
        Notifier.shared.instead = { title, body in if title == "Notes" { said.append(body) } }
        defer { Notifier.shared.instead = nil }
        let model = await home.open { $0.notifyWaiting = false }
        let id = try await home.account(in: model)
        var account = try #require(model.account(id))
        account.name = "Notes"
        account.nameFollowsEmail = false
        model.updateAccount(account)
        model.worthSaying = 0.3
        let session = try #require(model.startSession(accountId: id, folder: home.project, remoteControl: false, message: "Run the tests"))

        // Turned off: a permission waits without a word.
        try await wait("a permission") { model.activity(of: session.id).needsYou }
        #expect(said.isEmpty)
        session.terminal.send(txt: "1")
        try await wait("the end to be said") { !said.isEmpty }
        #expect(said.count == 1 && said[0].hasSuffix(" finished.\nRan the tests; all 12 pass"))

        // The other way round.
        said = []
        model.updatePreferences { $0.notifyWaiting = true; $0.notifyFinished = false }
        model.sendMessage("Again", to: session.id)
        try await wait("a permission") { model.activity(of: session.id).needsYou }
        #expect(said.count == 1 && said[0].contains("needs your permission.\nRun npm test"))
        session.terminal.send(txt: "1")
        try await wait("the end") { session.programStatus?.state == "done" }
        try await Task.sleep(nanoseconds: 1_800_000_000)
        #expect(said.count == 1)

        // Short work ends quietly.
        said = []
        model.worthSaying = 60
        model.updatePreferences { $0.notifyFinished = true; $0.notifyWaiting = false }
        model.sendMessage("Make a page", to: session.id)
        try await wait("work") { session.programStatus?.state == "working" }
        try await wait("the end") { session.programStatus?.state == "done" }
        try await Task.sleep(nanoseconds: 1_800_000_000)
        #expect(said.isEmpty)
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)
    }

    @Test func optionAsMetaChangesTerminalsThatAreOpen() async throws {
        let home = try TestHome()
        let model = await home.open()
        let account = try await home.account(in: model)
        let session = try #require(model.startSession(accountId: account, folder: home.project, remoteControl: false, message: nil))
        #expect(session.terminal.optionAsMetaKey)
        model.updatePreferences { $0.optionAsMeta = false }
        #expect(!session.terminal.optionAsMetaKey)
        model.prepareToQuit()
        await model.finishQuitting(limit: 5)
    }
}
