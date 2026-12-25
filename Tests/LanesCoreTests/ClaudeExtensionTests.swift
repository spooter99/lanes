import Foundation
import Testing
@testable import LanesCore

@Suite("The Claude extension in browser profiles")
struct ClaudeExtensionTests {
    private let claudeId = "fcoeoabgfenejglbffodgkkbkcdhcgfn"
    private let otherId = "ghbmnnjooekpmoecnnnilnnbdlolhkhi"

    private func write(_ object: Any, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: object).write(to: url)
    }

    private func makeChrome(in dir: TempDir, profiles: [String: [String]], hostIds: [String]? = nil) throws {
        let chrome = "Library/Application Support/Google/Chrome"
        let cache = Dictionary(uniqueKeysWithValues: profiles.keys.map { ($0, ["name": "Person \($0)"]) })
        let localState: [String: Any] = ["profile": ["info_cache": cache, "profiles_order": profiles.keys.sorted()]]
        try write(localState, to: dir.path("\(chrome)/Local State"))
        for (profile, ids) in profiles {
            for id in ids {
                try FileManager.default.createDirectory(at: dir.path("\(chrome)/\(profile)/Extensions/\(id)/1.0_0"),
                                                        withIntermediateDirectories: true)
            }
        }
        if let hostIds {
            let manifest = ["allowed_origins": hostIds.map { "chrome-extension://\($0)/" }]
            try write(manifest, to: dir.path("\(chrome)/NativeMessagingHosts/com.anthropic.claude_code_browser_extension.json"))
        }
    }

    @Test func findsOnlyProfilesWithTheExtension() throws {
        let dir = TempDir("ext")
        try makeChrome(in: dir, profiles: ["Default": [claudeId, otherId], "Profile 1": [otherId], "Profile 3": [claudeId]])
        let found = ClaudeExtension.installs(home: dir.url)
        #expect(found.map(\.profile.directory) == ["Default", "Profile 3"])
        #expect(found.allSatisfy { $0.browser == "Chrome" && $0.bundleIdentifier == "com.google.Chrome" })
        // Each can be opened as its profile.
        #expect(found.first?.choice.profileDirectory == "Default")
        #expect(found.first?.choice.bundleIdentifier == "com.google.Chrome")
    }

    @Test func anAccountsOwnProfilesComeFirst() {
        func install(_ directory: String, email: String?) -> ClaudeExtension.Install {
            .init(browser: "Chrome", bundleIdentifier: "com.google.Chrome",
                  profile: .init(directory: directory, name: "Person \(directory)", email: email))
        }
        let all = [install("Default", email: "me@example.com"), install("Profile 1", email: "work@example.com"),
                   install("Lanes work", email: nil), install("Profile 2", email: "Work@Example.com "),
                   install("Profile 3", email: nil)]
        let lanesProfile = BrowserChoice(bundleIdentifier: "com.google.Chrome", profileDirectory: "Lanes work", displayName: "")
        let split = ClaudeExtension.split(all, browser: lanesProfile, email: "work@example.com")
        // The profile Lanes opens the account's pages in, then the ones signed in with its email.
        #expect(split.mine.map(\.profile.directory) == ["Lanes work", "Profile 1", "Profile 2"])
        #expect(split.others.map(\.profile.directory) == ["Default", "Profile 3"])
        // No email and the Mac's default browser: none are the account's.
        let none = ClaudeExtension.split(all, browser: BrowserChoice(bundleIdentifier: nil, displayName: "Default"), email: nil)
        #expect(none.mine.isEmpty)
        #expect(none.others.count == all.count)
    }

    @Test func takesTheIdFromClaudesNativeMessagingFile() throws {
        let dir = TempDir("ext-host")
        let newId = "abcdefghijklmnopabcdefghijklmnop"
        try makeChrome(in: dir, profiles: ["Default": [newId]], hostIds: [newId])
        #expect(ClaudeExtension.installs(home: dir.url).map(\.profile.directory) == ["Default"])
    }

    @Test func ignoresIdsThatAreNotExtensionIds() throws {
        let dir = TempDir("ext-bad")
        try makeChrome(in: dir, profiles: ["Default": ["not-an-extension-id"]], hostIds: ["not-an-extension-id", "../../etc"])
        #expect(ClaudeExtension.installs(home: dir.url).isEmpty)
    }

    @Test func noBrowserMeansNothing() {
        #expect(ClaudeExtension.installs(home: TempDir("ext-none").url).isEmpty)
    }
}
