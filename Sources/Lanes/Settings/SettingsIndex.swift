import SwiftUI
import LanesCore

/// One setting: the words on its row, and the others someone might look for it by. The pages are
/// made from these, so the search always leads to a row that's there.
struct Setting: Identifiable, Equatable {
    let part: SettingsPart
    let title: String
    var detail: String?
    var words = ""
    /// A keyboard shortcut's keys.
    var keys: String?
    /// One account's own.
    var account: UUID?
    /// A section's heading rather than a row.
    var heading = false

    var id: String { "\(part.rawValue) \(account?.uuidString ?? "") \(title)" }

    init(_ part: SettingsPart, _ title: String, _ detail: String? = nil, words: String = "", keys: String? = nil, account: UUID? = nil, heading: Bool = false) {
        self.part = part
        self.title = title
        self.detail = detail
        self.words = words
        self.keys = keys
        self.account = account
        self.heading = heading
    }

    // MARK: Codex, Grok and Gemini

    static let useCodex = agent(.codex, "gpt chatgpt")
    static let useGrok = agent(.grok, "x")
    static let useGemini = agent(.google, "agy")

    private static func agent(_ maker: Maker, _ words: String) -> Setting {
        Setting(.agents, "Use \(maker.name) in Lanes", words: "\(maker.company) \(maker.program) \(maker.command) \(words) other agent model effort mode install update sign in out plan limits program")
    }

    static func use(_ maker: Maker) -> Setting? { switch maker { case .claude: nil; case .codex: useCodex; case .grok: useGrok; case .google: useGemini } }

    // MARK: General

    static let openAtLogin = Setting(.general, "Open Lanes at login", words: "start startup launch automatically boot")
    static let pickUp = Setting(.general, "Pick up where you left off", "Continue the conversations that were running when Lanes last quit.",
                                words: "resume reopen restore restart sessions launch")
    static let keepAwake = Setting(.general, "Keep the Mac awake", "While there's work going on.", words: "sleep caffeinate energy power battery")
    static let keepRunning = Setting(.general, "Keep conversations running when Lanes quits",
                                     "Experimental. New ones go on while Lanes is closed or updated, and it finds them again when it opens. Hold Option while quitting to stop them. macOS may ask again about folders.",
                                     words: "background sessions keeper close update quit")
    static let claudeCode = Setting(.general, "Claude Code", words: "version update upgrade install cli latest")
    static let claudePlace = Setting(.general, "Where it is", words: "claude code path program folder binary look again choose find")
    static let lanes = Setting(.general, "Lanes", words: "version about what's new changes release")

    // MARK: Look

    static let theme = Setting(.look, "Theme", words: "appearance light dark glass matrix mode night day match mac system", heading: true)
    static let colours = Setting(.look, "Colours", "Quiet greys, or Lanes' own purple.", words: "colors palette calm purple accent")
    static let chatSize = Setting(.look, "Text size in chats", "⌘+ and ⌘− change it too, and ⌘0 brings back the usual size.", words: "font bigger smaller zoom")

    // MARK: Conversations

    static let asChat = Setting(.conversations, "Open conversations as a chat", "With Claude, Claude Code itself still runs underneath. ⌥⌘T switches between the chat and its terminal.",
                                words: "terminal view default")
    static let chatDetail = Setting(.conversations, "How much a chat shows", words: "detail verbose summary normal everything steps tools thinking transcript output")
    static let sleepAfter = Setting(.conversations, "Put quiet conversations to sleep", "Frees their memory and keeps their place. Writing to one wakes it. Right-click one to keep it running.",
                                    words: "idle ram stop pause hours")
    static let keepFor = Setting(.conversations, "Keep conversations for", "With Claude: Claude Code deletes older ones. An account's own settings win.", words: "history delete days cleanup retention old")
    static let searchInside = Setting(.conversations, "Search inside conversations", "⌘K finds what was said, not only names. The index stays on this Mac, and goes when you turn this off.",
                                      words: "find words index")

    static let projectCopies = Setting(.conversations, "Copies of your projects", words: "worktree git own copy disk space size clean up remove agents lost work", heading: true)

    // MARK: Notifications

    static let whenWaiting = Setting(.notifications, "When a conversation needs you", "A permission, a question or a sign-in.", words: "notify alert permission question waiting banner")
    static let whenFinished = Setting(.notifications, "When one has finished", "After more than 20 seconds of work, with what was done.", words: "claude agent finishes notify alert done complete ready banner")
    static let sound = Setting(.notifications, "Play a sound", "With each notification.", words: "mute quiet silent noise")
    static let badge = Setting(.notifications, "Number on the Dock icon", "How many conversations need you.", words: "badge count red app")

    // MARK: Terminal

    static let terminalSize = Setting(.terminal, "Text size in terminals", "In a terminal, ⌘+ and ⌘− change it too.", words: "font bigger smaller zoom")
    static let optionAsMeta = Setting(.terminal, "Use Option as the Meta key", "Claude Code's Option shortcuts need this. Turn it off to type characters like © and ñ with Option.",
                                      words: "alt keyboard special characters accents")

    // MARK: Privacy and data

    static let lists = Setting(.privacy, "Lanes' own lists", words: "data folder application support files storage preferences finder")
    static let copies = Setting(.privacy, "Daily copies", words: "backup safety restore lists finder")
    static let index = Setting(.privacy, "Search index", words: "clear delete size data words")
    static let saved = Setting(.privacy, "Your conversations with Claude", "Claude Code saves these in each account's own folder. Lanes shows them and never changes them.", words: "history transcripts data files storage")
    static let agentChats = Setting(.privacy, "Conversations with other agents", "Lanes keeps its own copy of what's said, only on this Mac. Each agent's program keeps its own too.", words: "codex grok gemini chats history files storage")
    static let projectFiles = Setting(.privacy, "What projects keep", "Each project's instructions, notes and files, and what its chats start from, only on this Mac.", words: "project memory instructions files storage finder")
    static let never = Setting(.privacy, "What it never does", words: "trust tokens keychain passwords tracking telemetry analytics sends private security", heading: true)
    static let report = Setting(.privacy, "Report a problem", "You see everything it says before it goes anywhere.", words: "bug help support issue feedback github")

    // MARK: Accounts

    static let mainFolder = Setting(.accounts, "Main folder", words: "same brain memory shared share source instructions skills")
    static let shareSettings = Setting(.accounts, "Share settings too", "The main folder's settings are copied in when a session starts. Sign\u{2011}in settings never are.", words: "same brain copy preferences")

    static let ofLanes = [openAtLogin, pickUp, keepAwake, keepRunning, claudeCode, claudePlace, lanes, theme, colours, chatSize, asChat, chatDetail, sleepAfter, keepFor,
                          searchInside, projectCopies, whenWaiting, whenFinished, sound, badge, terminalSize, optionAsMeta, lists, copies, index, saved, agentChats, projectFiles, never, report, mainFolder, shareSettings]

    static let ofAgents = [useCodex, useGrok, useGemini]

    /// Claude Code's own parts, by the titles their pages use.
    static let ofClaude = [
        Setting(.claude, "Model", words: "opus sonnet haiku fable default choose"),
        Setting(.claude, "How hard it thinks", words: "effort thinking reasoning level high low"),
        Setting(.claude, "Think before answering", words: "extended thinking"),
        Setting(.claude, "Fast mode", words: "speed quick credits"),
        Setting(.claude, "Style", words: "output answers tone explanatory learning concise"),
        Setting(.claude, "Language", words: "arabic english answers translate"),
        Setting(.claude, "Begin in", words: "mode permission ask first accept edits plan auto default start"),
        Setting(.claude, "Claude can use Chrome", words: "browser extension control web"),
        Setting(.claude, "A copy of the project begins from", words: "worktree branch git own copy"),
        Setting(.claude, "Connect to claude.ai", words: "remote control phone app web mobile"),
        Setting(.claude, "Make room by itself", words: "compact context full auto summary"),
        Setting(.claude, "Let changes be taken back", words: "checkpoint rewind undo files"),
        Setting(.claude, "Go on after a limit", words: "usage continue wait resume"),
        Setting(.claude, "Claude's name on commits", words: "co-authored-by attribution git"),
        Setting(.claude, "“Generated with Claude Code” on pull requests", words: "attribution pr github"),
        Setting(.claude, "A link to the conversation in both", words: "commits pull requests attribution session"),
        Setting(.claude, "Suggest what to say next", words: "prompt suggestions"),
        Setting(.claude, "Say where you were", words: "recap away summary"),
        Setting(.permissions, "Rules", words: "allow deny ask always never commands bash tools", heading: true),
        Setting(.permissions, "Other folders", words: "additional directories add outside", heading: true),
        Setting(.permissions, "Run commands in a sandbox", words: "safe isolate network bash"),
        Setting(.connections, "Connections", words: "mcp servers tools connectors services add"),
        Setting(.connections, "Use the ones you added on claude.ai", words: "connectors mcp"),
        Setting(.plugins, "Plugins", words: "marketplace install extensions", heading: true),
        Setting(.plugins, "Skills", words: "agents commands slash helpers", heading: true),
        Setting(.instructions, "For every project", words: "claude.md instructions rules prompt personal", heading: true),
        Setting(.instructions, "In your projects", words: "claude.md instructions rules folder", heading: true),
        Setting(.instructions, "Let Claude remember", words: "memory forget notes auto"),
        Setting(.instructions, "What runs by itself", words: "hooks automation scripts", heading: true),
    ]

    /// What's on an account's own page.
    static func of(_ account: UUID) -> [Setting] {
        func row(_ title: String, _ words: String, heading: Bool = false) -> Setting { Setting(.accounts, title, words: words, account: account, heading: heading) }
        return [
            row("Sign-in", "log out in email plan login again"), row("Name and colour", "rename color email"), row("Checkup", "doctor health problems claude"),
            row("Usage", "limit weekly hours left credits", heading: true),
            row("Project memory", "share"), row("Instructions", "share claude.md rules"), row("Skills, agents and commands", "share"),
            row("Settings", "share model permissions plugins"), row("MCP servers", "share connections tools"),
            row("Opens in", "browser chrome safari profile links"), row("Claude can use this browser", "chrome extension control"),
            row("Folder", "finder config directory variables environment", heading: true), row("Remove account", "delete sign out trash"),
        ]
    }

    /// What the words lead to, the closest first.
    static func find(_ query: String, accounts: [UUID]) -> [Setting] {
        let all = ofLanes + ofAgents + ofClaude + accounts.flatMap(of) + Shortcut.all.map(\.setting)
        let found = all.enumerated().compactMap { n, setting in
            // A part's own name finds what's in it, after anything called that itself.
            WordFinder.score(query, name: setting.title, words: "\(setting.words) \(setting.detail ?? "") \(setting.part.name)").map { (score: $0, n: n, setting: setting) }
        }
        return found.sorted { ($0.score, $1.n) > ($1.score, $0.n) }.prefix(14).map(\.setting)
    }
}

extension SettingRow {
    init(_ setting: Setting, detail: String? = nil, @ViewBuilder control: () -> Control) {
        self.init(title: setting.title, detail: detail ?? setting.detail, control: control)
    }
}

extension SwitchRow {
    init(_ setting: Setting, detail: String? = nil, isOn: Binding<Bool>) { self.init(title: setting.title, detail: detail ?? setting.detail, isOn: isOn) }
}

extension AppModel {
    /// One of the preferences, for a control.
    func binding<T>(_ key: WritableKeyPath<Preferences, T>) -> Binding<T> {
        Binding(get: { self.preferences[keyPath: key] }, set: { value in self.updatePreferences { $0[keyPath: key] = value } })
    }
}
