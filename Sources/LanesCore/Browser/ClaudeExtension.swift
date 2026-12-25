import Foundation

/// Which Chrome-family browser profiles have the Claude extension (Claude in Chrome) installed.
/// Read from folder names only: the extension's folder under a profile's `Extensions`, and the
/// ids that Claude's own native-messaging files allow. Never the extension's data, its sign-in,
/// or anything else in the profile.
public enum ClaudeExtension {
    /// The Claude extension's id, used when no native-messaging file names one.
    public static let fallbackIds = ["fcoeoabgfenejglbffodgkkbkcdhcgfn"]

    /// The native-messaging files Claude Code and the Claude app install for the extension.
    static let hostFiles = ["com.anthropic.claude_code_browser_extension.json",
                            "com.anthropic.claude_browser_extension.json"]

    /// Short names for the browsers `ChromiumProfiles` knows.
    static let browserNames: [String: String] = [
        "com.google.Chrome": "Chrome",
        "com.google.Chrome.beta": "Chrome Beta",
        "com.google.Chrome.dev": "Chrome Dev",
        "com.google.Chrome.canary": "Chrome Canary",
        "com.microsoft.edgemac": "Edge",
        "com.microsoft.edgemac.Beta": "Edge Beta",
        "com.brave.Browser": "Brave",
        "com.vivaldi.Vivaldi": "Vivaldi",
        "org.chromium.Chromium": "Chromium",
    ]

    /// One browser profile with the extension installed.
    public struct Install: Equatable, Identifiable, Sendable {
        public let browser: String
        /// e.g. "com.google.Chrome".
        public let bundleIdentifier: String
        public let profile: ChromiumProfiles.Profile
        public var id: String { "\(bundleIdentifier)/\(profile.directory)" }
        public var displayName: String { "\(browser): \(profile.displayName)" }
        /// The profile as an account's browser choice, to open it.
        public var choice: BrowserChoice {
            BrowserChoice(bundleIdentifier: bundleIdentifier, profileDirectory: profile.directory,
                          displayName: "\(browser) (\(profile.name))")
        }
    }

    /// An account's own profiles first: the one Lanes opens its pages in, then any signed in to
    /// Chrome with the account's email. The others belong to other people or other accounts.
    public static func split(_ installs: [Install], browser: BrowserChoice,
                             email: String?) -> (mine: [Install], others: [Install]) {
        let email = email?.trimmingCharacters(in: .whitespaces).lowercased()
        func own(_ install: Install) -> Bool {
            install.bundleIdentifier == browser.bundleIdentifier && install.profile.directory == browser.profileDirectory
        }
        func sameEmail(_ install: Install) -> Bool {
            guard let email, !email.isEmpty, let profileEmail = install.profile.email else { return false }
            return profileEmail.trimmingCharacters(in: .whitespaces).lowercased() == email
        }
        let mine = installs.filter(own) + installs.filter { !own($0) && sameEmail($0) }
        return (mine, installs.filter { !own($0) && !sameEmail($0) })
    }

    public static func installs(home: URL) -> [Install] {
        ChromiumProfiles.localStateFolders.keys.sorted().flatMap { bundleId -> [Install] in
            guard let localState = ChromiumProfiles.localStateFile(bundleIdentifier: bundleId, home: home) else { return [] }
            let dataFolder = localState.deletingLastPathComponent()
            let ids = extensionIds(dataFolder: dataFolder)
            let browser = browserNames[bundleId] ?? bundleId
            return ChromiumProfiles.profiles(bundleIdentifier: bundleId, home: home).compactMap { profile in
                let extensions = dataFolder.appendingPathComponent(profile.directory).appendingPathComponent("Extensions")
                let found = ids.contains { id in
                    var isFolder: ObjCBool = false
                    return FileManager.default.fileExists(atPath: extensions.appendingPathComponent(id).path,
                                                          isDirectory: &isFolder) && isFolder.boolValue
                }
                return found ? Install(browser: browser, bundleIdentifier: bundleId, profile: profile) : nil
            }
        }
    }

    /// The extension ids Claude's native-messaging files allow in this browser, plus the fallback.
    static func extensionIds(dataFolder: URL) -> [String] {
        var ids = Set(fallbackIds)
        let hosts = dataFolder.appendingPathComponent("NativeMessagingHosts")
        for file in hostFiles {
            guard let data = try? Data(contentsOf: hosts.appendingPathComponent(file)),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let origins = object["allowed_origins"] as? [String] else { continue }
            for origin in origins {
                let id = origin.replacingOccurrences(of: "chrome-extension://", with: "")
                    .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                // An extension id is 32 letters from a to p.
                if id.count == 32, id.allSatisfy({ ("a"..."p").contains($0) }) { ids.insert(id) }
            }
        }
        return ids.sorted()
    }
}
