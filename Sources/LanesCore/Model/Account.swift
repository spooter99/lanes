import Foundation

/// The colour that marks everything belonging to an account.
/// Stored by name so the palette can be tuned without breaking saved files.
public enum AccountColor: String, Codable, CaseIterable, Sendable {
    case blue, purple, pink, red, orange, yellow, green, teal, graphite

    /// sRGB hex, tuned to read well on both light and dark backgrounds.
    public var hex: UInt32 {
        switch self {
        case .blue: return 0x3B82F6
        case .purple: return 0x8B5CF6
        case .pink: return 0xEC4899
        case .red: return 0xEF4444
        case .orange: return 0xF97316
        case .yellow: return 0xEAB308
        case .green: return 0x22C55E
        case .teal: return 0x14B8A6
        case .graphite: return 0x64748B
        }
    }

    public var displayName: String { rawValue.capitalized }

    /// The next colour not already used, for a new account.
    public static func firstUnused(among used: [AccountColor]) -> AccountColor {
        allCases.first { !used.contains($0) } ?? .blue
    }
}

/// Where an account's Claude Code keeps its sign-in, settings and history.
public enum ConfigFolder: Codable, Equatable, Hashable, Sendable {
    /// `~/.claude`, the folder plain `claude` uses. Claude Code is started with
    /// no `CLAUDE_CONFIG_DIR` at all, so it shares Terminal's sign-in.
    case standard
    /// Any other folder, passed to Claude Code as `CLAUDE_CONFIG_DIR`.
    case custom(path: String)

    /// The folder on disk.
    public func url(home: URL) -> URL {
        switch self {
        case .standard: return home.appendingPathComponent(".claude", isDirectory: true)
        case .custom(let path): return URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
        }
    }

    /// Claude Code's global state file (`.claude.json`) for this folder: `~/.claude.json`
    /// for the standard folder, inside the folder otherwise (documented in claude-directory).
    public func globalConfigFile(home: URL) -> URL {
        switch self {
        case .standard: return home.appendingPathComponent(".claude.json")
        case .custom: return url(home: home).appendingPathComponent(".claude.json")
        }
    }

    /// The value for `CLAUDE_CONFIG_DIR`, or nil for the standard folder.
    public var environmentValue: String? {
        switch self {
        case .standard: return nil
        case .custom(let path): return path
        }
    }

    public var isStandard: Bool { self == .standard }
}

/// The browser an account's links open in: its sign-in page, MCP sign-ins,
/// claude.ai/code, and links clicked in its terminal.
public struct BrowserChoice: Codable, Equatable, Hashable, Sendable {
    /// e.g. "com.apple.Safari". Nil means the Mac's default browser.
    public var bundleIdentifier: String?
    /// A Chrome-family profile folder, e.g. "Profile 1". Nil means the browser decides.
    public var profileDirectory: String?
    /// What the person sees, e.g. "Chrome — Work". Only for display.
    public var displayName: String

    public init(bundleIdentifier: String?, profileDirectory: String? = nil, displayName: String) {
        self.bundleIdentifier = bundleIdentifier
        self.profileDirectory = profileDirectory
        self.displayName = displayName
    }

    public static let systemDefault = BrowserChoice(bundleIdentifier: nil, displayName: "Default browser")

    /// Claude in Chrome runs in Chrome-family browsers only (Anthropic's chrome docs).
    public var supportsClaudeInChrome: Bool {
        guard let id = bundleIdentifier else { return false }
        return BrowserChoice.chromeFamily.contains(id)
    }

    public static let chromeFamily: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.dev", "com.google.Chrome.canary",
        "com.microsoft.edgemac", "com.microsoft.edgemac.Beta", "com.brave.Browser",
        "company.thebrowser.Browser", "com.vivaldi.Vivaldi", "com.operasoftware.Opera", "org.chromium.Chromium",
    ]
}

/// What the person told Lanes about one browser connected to an account.
public struct BrowserLabel: Codable, Equatable, Hashable, Sendable {
    /// Their name for it; nil keeps the extension's ("Browser 1").
    public var name: String?
    /// The profile on this Mac it is. Clicking the browser opens it.
    public var profile: BrowserChoice?
    /// True when they said it's on another computer, false when on this one; nil: as Claude Code says.
    public var elsewhere: Bool?

    public init(name: String? = nil, profile: BrowserChoice? = nil, elsewhere: Bool? = nil) {
        self.name = name
        self.profile = profile
        self.elsewhere = elsewhere
    }

    public var isEmpty: Bool { name == nil && profile == nil && elsewhere == nil }
}

/// What an account shares with the main ("brain") folder. Each item is the
/// person's choice (PLAN.md §4.6).
public struct SharingChoices: Codable, Equatable, Hashable, Sendable {
    /// Each session's memory folder points at the main folder's memory for that project.
    public var memory: Bool
    /// CLAUDE.md import line, and rules.
    public var instructions: Bool
    /// Skills, agents, commands and output styles, linked one by one.
    public var skills: Bool
    /// settings.json (and keybindings) copied one way at each session start.
    public var settings: Bool
    /// The main folder's MCP servers, given to each session.
    public var mcpServers: Bool

    public init(memory: Bool, instructions: Bool, skills: Bool, settings: Bool, mcpServers: Bool) {
        self.memory = memory
        self.instructions = instructions
        self.skills = skills
        self.settings = settings
        self.mcpServers = mcpServers
    }

    public static let none = SharingChoices(memory: false, instructions: false, skills: false, settings: false, mcpServers: false)
    public static let all = SharingChoices(memory: true, instructions: true, skills: true, settings: true, mcpServers: true)

    /// True when something is written into the account's own folder (not only passed at launch).
    public var writesIntoAccountFolder: Bool { instructions || skills || settings }
}

/// One Claude account in Lanes.
public struct Account: Codable, Identifiable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var color: AccountColor
    public var folder: ConfigFolder
    public var browser: BrowserChoice
    /// Optional. Pre-fills the sign-in page (`claude auth login --email`). Stored only on this Mac.
    public var email: String?
    public var sharing: SharingChoices
    /// Start sessions with `--chrome` (Claude in Chrome).
    public var browserControl: Bool
    /// Variables from the person's shell that Lanes normally leaves out but
    /// they chose to let through for this account (PLAN.md §4.2).
    public var allowedVariables: [String]
    /// "Apply now": write sharing into the folder even while a session that Lanes
    /// didn't start runs in it. Reset after it's used.
    public var applySharingNow: Bool
    /// Show the account by the email it's signed in with (the default), instead of `name`.
    public var nameFollowsEmail: Bool
    /// What the person told Lanes about the account's connected browsers (Claude in Chrome),
    /// by the extension's device id: their names, and where each one is.
    public var browserLabels: [String: BrowserLabel]
    /// How Claude Code works for this account, where it differs from every account's (`Preferences.claude`).
    public var claude = ClaudeChoices()
    /// Its sessions on other computers that the person keeps at hand.
    public var remoteSessions: [RemoteSession] = []
    public var createdAt: Date

    public init(id: UUID = UUID(), name: String, color: AccountColor, folder: ConfigFolder,
                browser: BrowserChoice = .systemDefault, email: String? = nil,
                sharing: SharingChoices = .none, browserControl: Bool = false,
                allowedVariables: [String] = [], applySharingNow: Bool = false,
                nameFollowsEmail: Bool = true, browserLabels: [String: BrowserLabel] = [:],
                createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.color = color
        self.folder = folder
        self.browser = browser
        self.email = email
        self.sharing = sharing
        self.browserControl = browserControl
        self.allowedVariables = allowedVariables
        self.applySharingNow = applySharingNow
        self.nameFollowsEmail = nameFollowsEmail
        self.browserLabels = browserLabels
        self.createdAt = createdAt
    }

    /// The name to show: the signed-in email when the account follows it, else its own name.
    public func displayName(signedInEmail: String?) -> String {
        if nameFollowsEmail, let email = (signedInEmail ?? self.email)?.trimmingCharacters(in: .whitespaces), !email.isEmpty {
            return email
        }
        return name
    }

    // Tolerant decoding: files written by older versions may miss newer keys.
    enum CodingKeys: String, CodingKey {
        case id, name, color, folder, browser, email, sharing, browserControl, allowedVariables, applySharingNow,
             nameFollowsEmail, browserLabels, claude, remoteSessions, createdAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        color = (try? c.decode(AccountColor.self, forKey: .color)) ?? .blue
        folder = try c.decode(ConfigFolder.self, forKey: .folder)
        browser = (try? c.decode(BrowserChoice.self, forKey: .browser)) ?? .systemDefault
        email = try c.decodeIfPresent(String.self, forKey: .email)
        sharing = (try? c.decode(SharingChoices.self, forKey: .sharing)) ?? .none
        browserControl = (try? c.decode(Bool.self, forKey: .browserControl)) ?? false
        allowedVariables = (try? c.decode([String].self, forKey: .allowedVariables)) ?? []
        applySharingNow = (try? c.decode(Bool.self, forKey: .applySharingNow)) ?? false
        nameFollowsEmail = (try? c.decode(Bool.self, forKey: .nameFollowsEmail)) ?? true
        browserLabels = (try? c.decode([String: BrowserLabel].self, forKey: .browserLabels)) ?? [:]
        claude = (try? c.decode(ClaudeChoices.self, forKey: .claude)) ?? ClaudeChoices()
        remoteSessions = (try? c.decode([RemoteSession].self, forKey: .remoteSessions)) ?? []
        createdAt = (try? c.decode(Date.self, forKey: .createdAt)) ?? Date()
    }

    /// A short folder-safe name made from the account name, for a new folder.
    public static func folderSlug(for name: String) -> String {
        let lowered = name.lowercased()
        var slug = ""
        var lastWasDash = false
        for scalar in lowered.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) && scalar.isASCII {
                slug.unicodeScalars.append(scalar)
                lastWasDash = false
            } else if !lastWasDash && !slug.isEmpty {
                slug.append("-")
                lastWasDash = true
            }
        }
        while slug.hasSuffix("-") { slug.removeLast() }
        return slug.isEmpty ? "account" : String(slug.prefix(40))
    }
}
