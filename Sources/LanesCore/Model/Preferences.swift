import Foundation

/// App-wide choices, saved with the accounts.
public struct Preferences: Codable, Equatable, Sendable {
    /// The main ("brain") folder the accounts share from. Nil means `~/.claude`.
    public var shareSourcePath: String?
    /// A Claude Code path the person picked. Nil means "find it".
    public var claudePathOverride: String?
    /// Resume the sessions that were running when Lanes last quit.
    public var resumeSessionsOnLaunch: Bool
    /// Keep the Mac awake while any session is working.
    public var keepAwake: Bool
    /// Option key sends Meta (Claude Code's Option shortcuts need it).
    public var optionAsMeta: Bool
    public var terminalFontSize: Double
    /// The words of a chat, and what's written to it.
    public var chatFontSize: Double = 14
    public static let chatFontSizes = 11.0...24.0
    /// Lanes' theme, terminals included: like the Mac, light, dark, or glass (see-through, over a
    /// blur of what's behind the window).
    public var appearance: Appearance
    /// "Allow settings sharing". On by default since Lanes' check passed on Claude Code
    /// 2.1.318 (Tests/LanesCoreTests/SettingsSharingCheck.swift; PLAN.md decision 5).
    public var settingsSharingVerified: Bool

    /// Quiet neutral greys with a clay accent, or Lanes' own purple.
    public var palette: Palette
    /// Conversations open as a chat; the terminal is one key away (and the other way round when off).
    public var openAsChat: Bool

    /// Hours a quiet conversation keeps its program running; 0: always.
    public var sleepAfterHours: Double
    /// Days Claude Code keeps conversations, for accounts whose own settings don't say.
    public var keepDays: Int
    /// Search looks inside conversations, not only at their names. Keeps an index on this Mac.
    public var searchInside: Bool
    /// New sessions keep running when Lanes quits, crashes or updates (`Keeper`).
    public var keepSessions: Bool

    /// How Claude Code works for every account that doesn't say otherwise (`Account.claude`).
    public var claude = ClaudeChoices()
    /// When Lanes tells you something while you're looking elsewhere: a conversation waits for you, or finished.
    public var notifyWaiting = true
    public var notifyFinished = true
    public var notifySound = true
    /// How many conversations wait for you, on the Dock's icon.
    public var dockBadge = true
    /// How much of Claude's work a chat shows, as in Claude's app.
    public var chatDetail = ChatDetail.normal
    /// The other makers' agents: what each starts with, by maker.
    public var makers: [String: MakerSettings] = [:]
    /// How the sidebar groups and orders conversations.
    public var sidebar = SidebarArrangement()

    public enum ChatDetail: String, Codable, CaseIterable, Sendable {
        /// Only what's said, and what came out of it.
        case summary
        /// The steps too, folded.
        case normal
        /// Every step open, with what it gave back.
        case verbose

        /// The one ⌃O goes to from here.
        public var next: ChatDetail {
            switch self {
            case .summary: .normal
            case .normal: .verbose
            case .verbose: .summary
            }
        }
    }

    public enum Palette: String, Codable, CaseIterable, Sendable { case calm, purple }

    /// A terminal's colours.
    public enum TerminalTheme: String, Codable, CaseIterable, Sendable {
        /// The purple palette's.
        case night, day
        /// The calm palette's.
        case dark, light
        /// Green text on black.
        case matrix
    }

    public enum Appearance: String, Codable, CaseIterable, Sendable {
        /// Light or dark, as the Mac is set.
        case system, light, dark
        /// See-through, over a blur of what's behind the window; light or dark as the Mac is set.
        case glass
        /// Green text on black, terminals included.
        case matrix
    }

    public init(shareSourcePath: String? = nil, claudePathOverride: String? = nil,
                resumeSessionsOnLaunch: Bool = false, keepAwake: Bool = false, optionAsMeta: Bool = true,
                terminalFontSize: Double = 13, appearance: Appearance = .system,
                settingsSharingVerified: Bool = true, palette: Palette = .calm, openAsChat: Bool = true,
                sleepAfterHours: Double = 12, keepDays: Int = 90, searchInside: Bool = false,
                keepSessions: Bool = false) {
        self.shareSourcePath = shareSourcePath
        self.claudePathOverride = claudePathOverride
        self.resumeSessionsOnLaunch = resumeSessionsOnLaunch
        self.keepAwake = keepAwake
        self.optionAsMeta = optionAsMeta
        self.terminalFontSize = terminalFontSize
        self.appearance = appearance
        self.settingsSharingVerified = settingsSharingVerified
        self.palette = palette
        self.openAsChat = openAsChat
        self.sleepAfterHours = sleepAfterHours
        self.keepDays = keepDays
        self.searchInside = searchInside
        self.keepSessions = keepSessions
    }

    enum CodingKeys: String, CodingKey {
        case shareSourcePath, claudePathOverride, resumeSessionsOnLaunch, keepAwake, optionAsMeta,
             terminalFontSize, chatFontSize, appearance, settingsSharingVerified, palette, openAsChat, sleepAfterHours, keepDays, searchInside, keepSessions,
             claude, notifyWaiting, notifyFinished, notifySound, dockBadge, chatDetail, makers, sidebar
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Preferences()
        shareSourcePath = try c.decodeIfPresent(String.self, forKey: .shareSourcePath)
        claudePathOverride = try c.decodeIfPresent(String.self, forKey: .claudePathOverride)
        resumeSessionsOnLaunch = (try? c.decode(Bool.self, forKey: .resumeSessionsOnLaunch)) ?? d.resumeSessionsOnLaunch
        keepAwake = (try? c.decode(Bool.self, forKey: .keepAwake)) ?? d.keepAwake
        optionAsMeta = (try? c.decode(Bool.self, forKey: .optionAsMeta)) ?? d.optionAsMeta
        terminalFontSize = (try? c.decode(Double.self, forKey: .terminalFontSize)) ?? d.terminalFontSize
        chatFontSize = (try? c.decode(Double.self, forKey: .chatFontSize)) ?? d.chatFontSize
        appearance = (try? c.decode(Appearance.self, forKey: .appearance)) ?? d.appearance
        settingsSharingVerified = (try? c.decode(Bool.self, forKey: .settingsSharingVerified)) ?? d.settingsSharingVerified
        palette = (try? c.decode(Palette.self, forKey: .palette)) ?? d.palette
        openAsChat = (try? c.decode(Bool.self, forKey: .openAsChat)) ?? d.openAsChat
        sleepAfterHours = (try? c.decode(Double.self, forKey: .sleepAfterHours)) ?? d.sleepAfterHours
        keepDays = (try? c.decode(Int.self, forKey: .keepDays)) ?? d.keepDays
        searchInside = (try? c.decode(Bool.self, forKey: .searchInside)) ?? d.searchInside
        keepSessions = (try? c.decode(Bool.self, forKey: .keepSessions)) ?? d.keepSessions
        claude = (try? c.decode(ClaudeChoices.self, forKey: .claude)) ?? d.claude
        notifyWaiting = (try? c.decode(Bool.self, forKey: .notifyWaiting)) ?? d.notifyWaiting
        notifyFinished = (try? c.decode(Bool.self, forKey: .notifyFinished)) ?? d.notifyFinished
        notifySound = (try? c.decode(Bool.self, forKey: .notifySound)) ?? d.notifySound
        dockBadge = (try? c.decode(Bool.self, forKey: .dockBadge)) ?? d.dockBadge
        chatDetail = (try? c.decode(ChatDetail.self, forKey: .chatDetail)) ?? d.chatDetail
        makers = (try? c.decode([String: MakerSettings].self, forKey: .makers)) ?? d.makers
        sidebar = (try? c.decode(SidebarArrangement.self, forKey: .sidebar)) ?? d.sidebar
    }

    /// The terminals' colours: the theme's, or the Mac's for Match the Mac and Glass.
    public func terminalTheme(macIsDark: Bool) -> TerminalTheme {
        let (dark, light): (TerminalTheme, TerminalTheme) = palette == .calm ? (.dark, .light) : (.night, .day)
        return switch appearance {
        case .light: light
        case .dark: dark
        case .matrix: .matrix
        case .system, .glass: macIsDark ? dark : light
        }
    }

    /// The main folder as a `ConfigFolder`.
    public func shareSource(home: URL) -> ConfigFolder {
        guard let path = shareSourcePath else { return .standard }
        let standard = ConfigFolder.standard.url(home: home).standardizedFileURL.path
        return URL(fileURLWithPath: path).standardizedFileURL.path == standard ? .standard : .custom(path: path)
    }
}
