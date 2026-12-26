import AppKit
import Observation
import LanesCore

/// What the main window shows when no conversation is open.
enum Page: Hashable {
    /// Accounts, Claude Code, and adding an account.
    case home
    /// Starting a session (or resuming an earlier conversation).
    case newSession
    /// One account's settings.
    case account(UUID)
    /// Sessions that start by themselves.
    case schedules
    /// Sessions on other computers.
    case remote
    /// Every saved conversation, of one account or all.
    case history(UUID?)
    /// Every project.
    case projects
    /// One project whose conversation hasn't begun, or that has none.
    case project(UUID)
}

/// How a conversation is doing, for the sidebar and the pane headers.
enum ConversationActivity: Equatable {
    case working
    /// Waiting for the person: a permission, a question, a sign-in.
    case needsYou(String)
    /// Finished while the person wasn't looking.
    case unseen
    case idle
    case stopped
}

/// Live state of one account, refreshed by the status loop.
struct AccountStatus: Equatable {
    var auth: AuthStatus?
    var authError: String?
    var checkingAuth = false
    var authCheckedAt: Date?
    var agents: [AgentSession] = []
    /// When `claude agents --json` last answered for this account. Until it has,
    /// Lanes can't know whether a session it didn't start is running there.
    var agentsCheckedAt: Date?
    var usage: UsageReport?
    /// The browsers connected to the account (Claude in Chrome), from Lanes' last check.
    var browsers: [ConnectedBrowser]?
    var browsersCheckedAt: Date?
    var checkingBrowsers = false
    var browsersError: String?
}

/// Everything the windows show, and every action they take.
@MainActor
@Observable
final class AppModel {
    let paths: AppPaths
    @ObservationIgnored private let store: AccountStore
    @ObservationIgnored private let registry: SessionRegistry
    /// The conversations other makers' agents have a part in.
    @ObservationIgnored private let sharedRegistry: SessionRegistry
    @ObservationIgnored private let copies: SafetyCopies
    /// The makers beside Claude, and what's open with them.
    let crew = Crew()
    /// Tasks given to several agents at once.
    let together = Together()
    /// The person's projects; nil when their file can't be read, and then nothing is saved over it.
    var projects: [LanesProject]?
    /// What goes on between a project's conversation and its chats.
    let leadDesk = LeadDesk()
    @ObservationIgnored let projectStore: ProjectStore
    /// What a Lanes from before the other makers would leave out of the lists it shares with this one.
    @ObservationIgnored private var keepsake: Keepsake

    private(set) var state: LanesState
    var loadError: String?

    /// nil while Lanes is still looking.
    private(set) var claude: ClaudeLookup?
    private(set) var shellEnvironment: [String: String]?
    private(set) var shellReadFailed = false

    var statuses: [UUID: AccountStatus] = [:]
    /// What each session last told its status line about itself (model, context, changes, pull request).
    private(set) var reports: [UUID: SessionReport] = [:]
    /// Each status file as last read, so a file that hasn't changed isn't read again.
    @ObservationIgnored private var readReports: [String: (modified: Date, usage: UsageReport?)] = [:]
    /// Each conversation's chat, made when it's first shown.
    @ObservationIgnored var chats: [UUID: ChatStore] = [:]
    /// What's written and not sent.
    @ObservationIgnored let drafts: DraftKeeper
    /// Panes switched to the terminal (false) or the chat (true) by hand.
    var viewChoice: [UUID: Bool] = [:]
    /// What to say over the screen of a command that waits for Claude Code to start.
    @ObservationIgnored var aboutNext: [UUID: String] = [:]
    /// Conversations Claude Code has no file for: nothing was said in them, or it deleted the file.
    private(set) var unsaved: Set<UUID> = []
    /// The dates the lists are ordered by. Held still while the pointer is over the sidebar, so
    /// rows don't move as you reach for one.
    private(set) var orderDates: [UUID: Date] = [:]
    @ObservationIgnored var holdOrder = false
    @ObservationIgnored private var shellFingerprint = ""
    @ObservationIgnored private var readingShell = false
    @ObservationIgnored private var endedAt: [UUID: Date] = [:]
    /// Programs of Lanes' own that have ended since `claude agents` was last asked: its last answer
    /// still names them, and they aren't somebody else's.
    @ObservationIgnored private var endedPids: [Int32: (account: UUID, at: Date)] = [:]
    @ObservationIgnored private var checkSoon = false
    @ObservationIgnored private var claudeCheckedAt = Date()
    @ObservationIgnored private var extensionsCheckedAt = Date.distantPast
    /// Every conversation Claude Code has saved for each account, whoever started it.
    private(set) var history: [UUID: ConversationHistory] = [:]
    @ObservationIgnored private var readingHistory = false
    @ObservationIgnored var searchIndex: ConversationSearch?
    var indexing = false
    /// Sessions Lanes starts by itself.
    var schedules: [Schedule] = []
    @ObservationIgnored private var historyCheckedAt = Date.distantPast
    /// Every live terminal: Claude sessions, the person's terminals, sign-ins and Lanes' own shells.
    private(set) var terminals: [UUID: TerminalSession] = [:]
    /// Claude sessions and terminals Lanes started, running or not (sessions.json).
    private(set) var records: [SessionRecord] = []
    /// The conversations and terminals open in the main window, in order: one fills it,
    /// two to eight share it as a grid.
    var selectedSessions: [UUID] = []
    static let maxPanes = 8
    /// Of several panes: the one with the cursor, and the one that fills the window for now.
    var focusedPane: UUID?
    var filledPane: UUID?
    /// What the window shows when no conversation is open.
    var page: Page = .home
    /// The account, the kind of start, and Claude or a terminal, that the New Session page begins with.
    var newSessionPreset: (accountId: UUID?, earlier: Bool, kind: SessionRecord.Kind) = (nil, false, .claude)
    /// Counts the requests for the New Session page, so a page already showing starts over with the new preset.
    private(set) var newSessionRequest = 0
    /// The conversation being renamed (the window shows the rename dialog).
    var renaming: UUID?
    /// Conversations that finished while nobody was looking at them.
    private(set) var unseen: Set<UUID> = []
    @ObservationIgnored private(set) var lastProgramState: [UUID: String] = [:]
    @ObservationIgnored private var waitingSince: [UUID: Date] = [:]
    /// How long each has been at what it was last asked.
    @ObservationIgnored private var workTimes: [UUID: WorkTime] = [:]
    /// What a conversation is about until its agent has given it a name: its first message.
    var firstWords: [UUID: String] = [:]
    /// Claude Code's own line about what it finished, for each session.
    private(set) var outcomes: [UUID: String] = [:]
    var sidebarShown = true
    /// The ⌘K panel is open.
    var showPalette = false
    /// Settings lies over the window while it's open, at this part. What's under it stays as it is.
    var settingsPart: SettingsPart? { didSet { if settingsPart == nil { markSeen() } } }
    /// The account whose settings show, at `.accounts`.
    var settingsAccount: UUID?
    /// A setting to go to once Settings shows.
    var settingsGoTo: Setting?
    /// Counts ⌘F in Settings: each puts the cursor in its search.
    var settingsFinds = 0
    var paletteText = ""
    /// Conversations that another process has open too (another Lanes pane, Terminal, the Claude app).
    private(set) var sharedConversations: Set<UUID> = []
    @ObservationIgnored private var warnedShared: Set<UUID> = []
    /// What Lanes has read of each conversation's file (by conversation id), and where the file is.
    @ObservationIgnored private var transcriptTitles: [String: TranscriptTitles] = [:]
    @ObservationIgnored private var transcriptPaths: [String: URL] = [:]
    @ObservationIgnored private var readingTitles = false
    /// When Claude Code last saved each conversation (by conversation id): its file's modification
    /// date, read with the titles. Only the date is read here, never what's in the file.
    private(set) var transcriptSaved: [String: Date] = [:]
    /// Browser profiles with the Claude extension installed (folder names only), read every minute.
    private(set) var claudeExtensionInstalls: [ClaudeExtension.Install] = []
    @ObservationIgnored private var readingExtensions = false
    /// The account that Claude Code's parts of Settings are about; nil: every account.
    var claudeScope: UUID?
    /// The choices each session started with, to tell which don't have the latest.
    @ObservationIgnored var startedChoices: [UUID: ClaudeChoices] = [:]
    /// How each account's connections are doing, as Claude Code last said when asked.
    var connectionChecks: [UUID: ConnectionCheck] = [:]
    /// Accounts whose connected browsers Lanes has checked by itself since it opened.
    @ObservationIgnored private var browsersCheckedOnce: Set<UUID> = []
    /// Sessions shown in their own window instead of the main one.
    var poppedOut: Set<UUID> = []
    /// Sessions that were running when Lanes last quit, waiting for "Resume".
    var resumable: [SessionRecord] = []
    /// They're being resumed now, a few at a time.
    private(set) var resumingAll = false
    /// The account the window asks about removing (from its page or the sidebar).
    var removingAccount: UUID?
    /// An account to sign in as soon as its page shows (Add Account's "Add and sign in").
    var pendingSignIn: UUID?
    /// A short message at the top of the window.
    var banner: String?
    /// Sharing that waits for a session started outside Lanes to end.
    private(set) var sharingWaiting: Set<UUID> = []
    private(set) var sharingReports: [UUID: SharingCoordinator.FolderReport] = [:]
    /// Lanes sessions that Claude Code moved to its background service (record id → background id).
    private(set) var movedToBackground: [UUID: String] = [:]
    /// "New Session…" asked for while the main window was closed; the window picks it up.
    var pendingNewSession = false
    /// "Add Account…" asked for, the same way.
    var pendingAddAccount = false
    @ObservationIgnored private var sharingStates: [UUID: SharingState] = [:]
    /// A saved file Lanes couldn't use and must not write over (see `init`).
    @ObservationIgnored private var accountsReadOnly = false
    @ObservationIgnored private var sessionsReadOnly = false
    @ObservationIgnored private var sharedReadOnly = false
    /// Each background session's `claude attach` tab (record id → terminal id), so Resume reuses it.
    @ObservationIgnored private var attachTerminals: [UUID: UUID] = [:]
    /// Sessions started from Claude Code's list of earlier conversations, in this run of Lanes.
    @ObservationIgnored private var pickedRecords: Set<UUID> = []
    @ObservationIgnored private var restartAfterExit: Set<UUID> = []
    @ObservationIgnored private var resumeAttempt: [UUID: Date] = [:]
    @ObservationIgnored private var loopTask: Task<Void, Never>?
    @ObservationIgnored private var foregroundTask: Task<Void, Never>?
    @ObservationIgnored private var appearanceObservation: NSKeyValueObservation?
    /// Terminals where Claude Code runs in the foreground now (the person typed `claude`):
    /// they show as Claude sessions until it quits.
    private(set) var claudeInside: Set<UUID> = []
    /// The program in the foreground of each such terminal.
    @ObservationIgnored private var foregroundJobs: [UUID: Int32] = [:]
    @ObservationIgnored private var bootstrapped = false
    @ObservationIgnored private(set) var isQuitting = false

    /// The one model the app's windows, menu bar and delegate share.
    static let shared: AppModel = {
        // Before any saved file is read: a second copy hands over to the one already open.
        OnlyCopy.claim(paths: .standard())
        return AppModel()
    }()

    init(paths: AppPaths = .standard()) {
        self.paths = paths
        let firstPreview = paths.copyAccountsForPreview()
        copies = SafetyCopies(folder: paths.copiesDirectory)
        drafts = DraftKeeper(file: paths.draftsFile, others: paths.otherDraftsFile)
        keepsake = Keepsake.load(paths.keepsakeFile)
        store = AccountStore(file: paths.accountsFile, copies: copies)
        registry = SessionRegistry(file: paths.sessionsFile, copies: copies)
        sharedRegistry = SessionRegistry(file: paths.sharedSessionsFile, copies: copies)
        projectStore = ProjectStore(root: paths.projectsDirectory)
        // A file Lanes can't read is moved aside, never deleted. One it must keep (from a
        // newer Lanes, or one it couldn't move) makes Lanes stop saving over it.
        var problems: [String] = []
        let accounts = store.loadOrSetAside()
        state = accounts.state
        keepsake.complete(&state.preferences)
        accountsReadOnly = accounts.readOnly
        if let problem = accounts.problem { problems.append(problem) }
        let sessions = registry.loadOrSetAside()
        records = keepsake.complete(sessions.records)
        sessionsReadOnly = sessions.readOnly
        let shared = sharedRegistry.loadOrSetAside()
        // One that has just changed hands can be in both, if Lanes ended between saving them.
        let known = Set(shared.records.map(\.id))
        records = records.filter { !known.contains($0.id) } + shared.records
        sharedReadOnly = shared.readOnly
        if shared.readOnly || shared.setAside != nil { problems.append("Lanes couldn't read its list of the conversations with other agents" + (shared.setAside.map { "; the file is kept as \($0.lastPathComponent)." } ?? ", so it won't change it until the file is fixed.")) }
        if sessions.fromNewerLanes {
            problems.append("Your conversations were saved by a newer Lanes. Update Lanes to see them. Until then, it won't change that list.")
        } else if let copy = sessions.restoredFrom {
            problems.append("Lanes couldn't read its list of conversations, so it went back to its copy from \(copy.deletingLastPathComponent().lastPathComponent).")
        } else if let kept = sessions.setAside {
            problems.append("Lanes couldn't read its saved sessions; the file is kept as \(kept.lastPathComponent).")
        } else if sessions.readOnly {
            problems.append("Lanes couldn't read its saved sessions or move the file aside, so it won't save sessions until the file is fixed.")
        }
        projects = projectStore.load()
        if projects == nil { problems.append("Lanes couldn't read your projects, so it won't change them until projects.json is fixed.") }
        sharingStates = Self.loadSharingStates(paths.sharingStateFile,
                                               currentSource: state.preferences.shareSource(home: paths.home))
        try? AppPaths.ensurePrivateDirectory(paths.statusDirectory)
        try? AppPaths.ensurePrivateDirectory(paths.liveDirectory)
        together.open(paths.togetherFile)
        loadError = problems.isEmpty ? nil : problems.joined(separator: " ")
        banner = loadError
        if firstPreview, banner == nil {
            banner = "This is a preview of the next Lanes. Your accounts are here, its list of conversations is its own, and the Lanes you use isn't touched."
        }
        drafts.isApart = { [weak self] id in self?.record(id).map { $0.isShared || !$0.hasClaude } ?? true }
        // Before anything is saved, so the first copy is the list as it was.
        saveCopies()
        loadSchedules()
    }

    private func saveCopies() {
        copies.save([paths.accountsFile, paths.sessionsFile, paths.sharedSessionsFile, projectStore.file, paths.sharingStateFile, paths.schedulesFile, paths.togetherFile])
    }

    func transcriptPath(_ conversation: String) -> URL? { transcriptPaths[conversation] }

    // MARK: Basics

    var accounts: [Account] { state.accounts }
    var preferences: Preferences { state.preferences }

    var claudePath: String? {
        if case .found(let install) = claude { return install.path }
        return nil
    }

    func account(_ id: UUID) -> Account? { state.accounts.first { $0.id == id } }

    /// The name shown everywhere: the signed-in email unless the person named the account.
    /// (With a debug aid that writes files on, emails show as "…@domain".)
    func displayName(_ account: Account) -> String {
        Redaction.text(account.displayName(signedInEmail: statuses[account.id]?.auth?.email))
    }

    func displayName(_ id: UUID?) -> String {
        if let maker = id.flatMap(Maker.init(lane:)) { return maker.name }
        guard let id, let account = account(id) else { return "" }
        return displayName(account)
    }

    func status(_ id: UUID) -> AccountStatus { statuses[id] ?? AccountStatus() }

    var appVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? LanesCore.version
    }

    /// A locale the system has (e.g. "en_US"), for LANG. A Mac set to English with a Jordan
    /// region would otherwise give "en_JO", which macOS doesn't ship, and tools complain.
    static var localeIdentifier: String {
        let language = Locale.current.language.languageCode?.identifier ?? "en"
        let region = Locale.current.region?.identifier ?? "US"
        for candidate in ["\(language)_\(region)", language == "en" ? "en_US" : "\(language)_\(language.uppercased())", "en_US"] {
            if FileManager.default.fileExists(atPath: "/usr/share/locale/\(candidate).UTF-8") { return candidate }
        }
        return "en_US"
    }

    // MARK: Start-up

    /// Runs once per launch (the app delegate calls it), whatever windows open or close.
    func bootstrap() async {
        guard !bootstrapped else { return }
        bootstrapped = true
        applyAppearance()
        Notifier.shared.onOpen = { [weak self] id in self?.openFromNotification(id) }
        await readShellSettings()
        await locateClaude()
        Task { await findMakers() }
        mendProjects()
        reconnectKept()
        Task { await takeBackLeft() }
        openLeadDesk()
        cleanLiveFiles()

        // Sessions that were running when Lanes quit (and aren't running now).
        resumable = records.filter { $0.maker == .claude && $0.running && terminals[$0.id]?.isRunning != true && account($0.accountId) != nil }
        if !resumable.isEmpty {
            if preferences.resumeSessionsOnLaunch {
                // A conversation may be open in Terminal or the Claude app by now: ask Claude Code
                // first, and leave those (and any account it didn't answer for) to the Resume bar.
                // A terminal opens again in its folder; nothing else can have it open.
                var answered: Set<UUID> = []
                if claudePath != nil {
                    for id in Set(resumable.filter { $0.kind == .claude }.map(\.accountId)) {
                        if await refreshSessions(id) { answered.insert(id) }
                    }
                }
                let free = resumable.filter { $0.kind == .terminal || (answered.contains($0.accountId) && !openElsewhere($0)) }
                resumingAll = true
                Task {
                    await resume(free)
                    resumingAll = false
                }
            }
        }
        startStatusLoop()
    }

    /// Opens windows onto the sessions that kept running while Lanes was closed.
    private func reconnectKept() {
        let alive = Keeper.keys(in: paths.keeperDirectory)
        guard !alive.isEmpty, let program = Helpers.keeper else { return }
        let keeper = Keeper(program: program, folder: paths.keeperDirectory)
        for record in records where alive.contains(record.id.uuidString) && terminals[record.id] == nil {
            guard let account = account(record.accountId) else { continue }
            let session = TerminalSession(id: record.id, kind: .claude, accountId: account.id, name: record.name,
                                          folder: URL(fileURLWithPath: record.folder, isDirectory: true), preferences: preferences)
            session.record = record
            session.remoteSessionId = record.remoteSessionId
            wire(session)
            terminals[record.id] = session
            session.startKept(by: keeper, executable: nil, arguments: [], environment: launchEnvironment(for: account).envp)
            updateRecord(record.id) { $0.running = true }
        }
        log.info("Reconnected to sessions that kept running")
    }

    /// Reads what the person's shell sets (PATH and so on), as a new Terminal window would.
    func readShellSettings() async {
        guard !readingShell else { return }
        readingShell = true
        defer { readingShell = false }
        shellFingerprint = ShellStartupFiles.fingerprint(home: paths.home)
        let info = ProcessInfo.processInfo
        let base = ShellEnvironment.baseEnvironment(from: info.environment, home: paths.home, userName: info.userName,
                                                    shell: loginShell, localeIdentifier: Self.localeIdentifier)
        if let env = await ShellEnvironment.capture(shell: loginShell, base: base) {
            shellEnvironment = env
            shellReadFailed = false
        } else {
            // What was read before still beats a standard PATH.
            shellReadFailed = shellEnvironment == nil
            log.notice("Couldn't read the shell's start-up variables")
        }
    }

    /// Looks for Claude Code. Quietly: the windows keep showing the last answer meanwhile.
    func locateClaude(quietly: Bool = false) async {
        if !quietly { claude = nil }
        claudeCheckedAt = Date()
        let env = LaunchEnvironment.build(.init(lanesEnvironment: ProcessInfo.processInfo.environment,
                                                shellEnvironment: shellEnvironment, home: paths.home,
                                                userName: ProcessInfo.processInfo.userName, folder: .standard,
                                                browser: .systemDefault, browserScript: nil, claudeExecutable: nil,
                                                localeIdentifier: Self.localeIdentifier, appVersion: appVersion)).variables
        let found = await ClaudeLocator.locate(home: paths.home, override: preferences.claudePathOverride,
                                               shellPath: shellEnvironment?["PATH"], environment: env)
        // One slow or failed answer doesn't mean Claude Code went away.
        if quietly, case .notFound = found { return }
        if claude != found { claude = found }
    }

    // MARK: Saving

    func updatePreferences(_ change: (inout Preferences) -> Void) {
        let appearance = state.preferences.appearance
        let palette = state.preferences.palette
        let fontSize = state.preferences.terminalFontSize
        let optionAsMeta = state.preferences.optionAsMeta
        change(&state.preferences)
        save()
        if state.preferences.terminalFontSize != fontSize {
            for session in terminals.values { session.terminal.setFontSize(state.preferences.terminalFontSize) }
        }
        if state.preferences.optionAsMeta != optionAsMeta {
            for session in terminals.values { session.terminal.optionAsMetaKey = state.preferences.optionAsMeta }
        }
        if state.preferences.appearance != appearance || state.preferences.palette != palette { applyAppearance() }
    }

    /// The theme, for the whole app: light, dark, or as the Mac is set (Match the Mac and Glass).
    /// `LanesLook` does the windows; terminals change at once.
    func applyAppearance() {
        switch state.preferences.appearance {
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark, .matrix: NSApp.appearance = NSAppearance(named: .darkAqua)
        case .system, .glass: NSApp.appearance = nil
        }
        refreshTerminalLook()
        // The Mac switching between light and dark changes terminals that follow it.
        if appearanceObservation == nil {
            appearanceObservation = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
                Task { @MainActor in self?.refreshTerminalLook() }
            }
        }
    }

    /// Every terminal in the theme's colours, see-through in the Glass look.
    private func refreshTerminalLook() {
        let theme = state.preferences.terminalTheme(macIsDark: Theme.macIsDark)
        let glass = state.preferences.appearance == .glass
        for session in terminals.values {
            session.terminal.applyColors(theme)
            if session.terminal.isGlass != glass { session.terminal.setGlass(glass) }
        }
    }

    private func save() {
        guard !accountsReadOnly else {
            banner = "This change won't be kept: Lanes isn't saving its accounts. " + (loadError ?? "")
            return
        }
        keep { $0.keep(state.preferences) }
        do {
            try store.save(state)
        } catch {
            banner = "Lanes couldn't save its accounts: \(error.localizedDescription)"
        }
    }

    /// What's in the two files: most changes are to one of them, and each is written whole.
    @ObservationIgnored private var savedRecords: (claudes: [SessionRecord]?, shared: [SessionRecord]?)

    private func saveRecords() {
        // Only while every list could be read: what belongs to a conversation Lanes can't see now isn't nobody's.
        if loadError == nil {
            // A project's first page has a box of its own.
            drafts.keepOnly(records.map(\.id) + (projects ?? []).map(\.id))
            together.keepOnly(Set(records.map(\.id)))
        }
        // A Lanes from before other makers would read theirs as Claude's: they have a file of their own. While that one
        // can't be written, they're in the other rather than nowhere.
        let shared = sharedReadOnly ? [] : records.filter { $0.isShared || !$0.hasClaude }, apart = Set(shared.map(\.id)), claudes = records.filter { !apart.contains($0.id) }
        do {
            // First, so one that changes hands is never in neither.
            if !sharedReadOnly, savedRecords.shared != shared, !shared.isEmpty || FileManager.default.fileExists(atPath: paths.sharedSessionsFile.path) {
                try sharedRegistry.save(shared)
                savedRecords.shared = shared
            }
            if !sessionsReadOnly, savedRecords.claudes != claudes {
                keep { $0.keep(claudes) }
                try registry.save(claudes)
                savedRecords.claudes = claudes
            }
        } catch {
            savedRecords = (nil, nil)
            banner = "Lanes couldn't save its sessions: \(error.localizedDescription)"
        }
    }

    /// Written before the list it's about, and only when it changed.
    func keep(_ change: (inout Keepsake) -> Void) {
        let before = keepsake
        change(&keepsake)
        guard keepsake != before else { return }
        do { try keepsake.save(to: paths.keepsakeFile) } catch { log.error("What an older Lanes leaves out couldn't be saved: \(error.localizedDescription)") }
    }

    func complete(_ schedules: [Schedule]) -> [Schedule] { keepsake.complete(schedules) }

    private static func loadSharingStates(_ file: URL, currentSource: ConfigFolder) -> [UUID: SharingState] {
        guard let data = try? Data(contentsOf: file),
              let raw = try? JSONDecoder().decode([String: SharingState].self, from: data) else { return [:] }
        var out: [UUID: SharingState] = [:]
        for (key, var value) in raw {
            guard let id = UUID(uuidString: key) else { continue }
            // Saved before Lanes recorded where items came from: the main folder then is the current one.
            if value.source == nil { value.source = currentSource }
            out[id] = value
        }
        return out
    }

    private func saveSharingStates() {
        var raw: [String: SharingState] = [:]
        for (key, value) in sharingStates { raw[key.uuidString] = value }
        if let data = try? JSONEncoder().encode(raw) {
            try? AppPaths.ensurePrivateDirectory(paths.appSupport)
            try? PrivateFile.write(data, to: paths.sharingStateFile)
        }
    }

    // MARK: Accounts

    func addAccount(_ account: Account) {
        state.accounts.append(account)
        save()
        openPage(.account(account.id))
        Task {
            await refreshAuth(account.id)
            await refreshSessions(account.id)
            applySharingIfSafe(account.id)
        }
    }

    func updateAccount(_ updated: Account) {
        guard let index = state.accounts.firstIndex(where: { $0.id == updated.id }) else { return }
        let sharingChanged = state.accounts[index].sharing != updated.sharing
            || state.accounts[index].applySharingNow != updated.applySharingNow
        state.accounts[index] = updated
        save()
        if sharingChanged { applySharingIfSafe(updated.id) }
    }

    /// Puts an account where another one is (a drag in the sidebar).
    func moveAccount(_ id: UUID, to target: UUID) {
        guard id != target, let from = state.accounts.firstIndex(where: { $0.id == id }),
              let to = state.accounts.firstIndex(where: { $0.id == target }) else { return }
        state.accounts.insert(state.accounts.remove(at: from), at: to)
        save()
    }

    /// Moves an account one place up (-1) or down (1).
    func moveAccount(_ id: UUID, by step: Int) {
        guard let from = state.accounts.firstIndex(where: { $0.id == id }),
              state.accounts.indices.contains(from + step) else { return }
        state.accounts.swapAt(from, from + step)
        save()
    }

    /// Why an account can't be signed out and trashed, or nil if it can.
    func trashBlocker(_ account: Account) -> String? {
        if paths.isPreview { return Self.previewLeavesAlone }
        if account.folder.isStandard {
            return "This is the folder plain `claude` and the Claude app use, so Lanes never removes it."
        }
        let main = EntryLinker.canonicalPath(preferences.shareSource(home: paths.home).url(home: paths.home))
        if EntryLinker.canonicalPath(account.folder.url(home: paths.home)) == main {
            return "The other accounts share from this folder, so Lanes never removes it."
        }
        // Moving it to the Trash would take a folder inside it along, or part of the one around it.
        let others = accounts.filter { $0.id != account.id }.map { $0.folder.url(home: paths.home) }
            + [ConfigFolder.standard.url(home: paths.home), preferences.shareSource(home: paths.home).url(home: paths.home)]
        if others.contains(where: { SharingCoordinator.nested($0, account.folder.url(home: paths.home)) }) {
            return "This folder holds another account's or your main Claude folder, or is inside one, so Lanes never removes it."
        }
        return outsideSessionBlocker(account.id)
    }

    /// Why Lanes mustn't sign out, trash or change the account's folder right now, or nil.
    /// Needs a recent answer from `claude agents` that shows no session Lanes didn't start.
    func outsideSessionBlocker(_ id: UUID) -> String? {
        switch SessionGuard.blocker(checkedAt: status(id).agentsCheckedAt, external: externalSessions(id)) {
        case .notChecked?:
            return "Lanes is still checking whether a session it didn't start is running in this account."
        case .outsideSession?:
            return "A session that Lanes didn't start is running in this account. Signing it out would sign that session out too."
        case nil:
            return nil
        }
    }

    /// Stops these terminals and waits (up to ~8 s) for their programs to exit.
    private func stopAndWait(_ sessions: [TerminalSession]) async {
        for session in sessions where session.isRunning { session.stop() }
        for _ in 0..<32 where sessions.contains(where: \.isRunning) {
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
    }

    static let previewLeavesAlone = "This is a preview, so it leaves your accounts' folders and sign-ins alone. Do that in the Lanes you use."

    /// Removes the account from Lanes. With `signOutAndTrash`, also signs it out and
    /// moves its folder to the Trash (never deletes it).
    func removeAccount(_ account: Account, signOutAndTrash: Bool) async {
        let name = displayName(account)
        // Wait for Claude Code to exit, so it can't recreate the folder.
        await stopAndWait(terminals.values.filter { $0.accountId == account.id })
        // Another agent can be at work in one of its conversations.
        for session in crew.open where record(session.id)?.accountId == account.id { await session.close() }
        if signOutAndTrash {
            // Check again right before: a session may have started since the dialog opened.
            await refreshSessions(account.id)
            if let blocker = trashBlocker(account) {
                banner = "Lanes removed \(name) but didn't sign it out or move its folder to the Trash. \(blocker)"
            } else if let claude = claudePath {
                let result = await ProcessRunner.run(claude, ClaudeCommands.logout,
                                                     environment: launchEnvironment(for: account).variables, timeout: 30)
                if case .success(let output) = result, output.exitCode == 0 {
                    let folder = account.folder.url(home: paths.home)
                    do {
                        try FileManager.default.trashItem(at: folder, resultingItemURL: nil)
                    } catch {
                        banner = "Signed out, but Lanes couldn't move the folder to the Trash: \(error.localizedDescription)"
                    }
                } else {
                    banner = "Claude Code couldn't sign this account out, so Lanes kept its folder. It was removed from Lanes only."
                }
            } else {
                banner = "Claude Code isn't installed, so Lanes couldn't sign \(name) out and kept its folder. It was removed from Lanes only."
            }
        }
        for record in records where record.accountId == account.id { removeSessionFiles(record.id); chats[record.id] = nil; forgetSharedChat(record.id) }
        // Close its panes first, while its records still say which they are: a conversation
        // that hasn't run since Lanes opened has a record but no terminal.
        selectedSessions.removeAll { id in terminals[id]?.accountId == account.id
            || records.contains { $0.id == id && $0.accountId == account.id } }
        state.accounts.removeAll { $0.id == account.id }
        statuses[account.id] = nil
        records.removeAll { $0.accountId == account.id }
        for schedule in schedules where schedule.accountId == account.id { removeSchedule(schedule.id) }
        history[account.id] = nil
        resumable.removeAll { $0.accountId == account.id }
        terminals = terminals.filter { $0.value.accountId != account.id }
        sharingStates[account.id] = nil
        saveSharingStates()
        saveRecords()
        save()
        if page == .account(account.id) { page = .home }
    }

    // MARK: Environment

    func launchEnvironment(for account: Account, extra: [String: String] = [:]) -> LaunchEnvironment {
        LaunchEnvironment.build(.init(
            lanesEnvironment: ProcessInfo.processInfo.environment, shellEnvironment: shellEnvironment,
            home: paths.home, userName: ProcessInfo.processInfo.userName, folder: account.folder,
            browser: account.browser, browserScript: Helpers.openURL, claudeExecutable: claudePath,
            allowed: Set(account.allowedVariables), localeIdentifier: Self.localeIdentifier,
            appVersion: appVersion, extra: extra))
    }

    /// Sign-in variables the person's shell sets, which an account shell brings back
    /// (including CLAUDE_CONFIG_DIR, which would point `claude` at another account).
    func shellSignInVariables() -> [String] {
        (shellEnvironment ?? [:]).keys.filter { EnvironmentPolicy.isSignInVariable($0) || $0 == "CLAUDE_CONFIG_DIR" }.sorted()
    }

    /// Deletes a session's private files: its MCP file (it can hold keys) and status report.
    private func removeSessionFiles(_ id: UUID) {
        let fm = FileManager.default
        try? fm.removeItem(at: SharingCoordinator.mcpFile(paths: paths, sessionKey: id.uuidString))
        try? fm.removeItem(at: paths.statusDirectory.appendingPathComponent("\(id.uuidString).json"))
        try? fm.removeItem(at: liveFile(id))
    }

    /// Changes the main folder (nil: `~/.claude`). Each account's folder follows once that's
    /// safe: what came from the old main folder is taken out, then the new one is shared
    /// (`applySharingIfSafe`). Returns why the folder can't be the main folder, or nil.
    @discardableResult
    func changeShareSource(to path: String?) -> String? {
        var newPath = path
        if let path {
            let url = URL(fileURLWithPath: path, isDirectory: true)
            let folders = accounts.map { $0.folder.url(home: paths.home) }
            if let problem = SharingCoordinator.mainFolderProblem(url, home: paths.home, accountFolders: folders) {
                return problem
            }
            if EntryLinker.canonicalPath(url) == EntryLinker.canonicalPath(ConfigFolder.standard.url(home: paths.home)) {
                newPath = nil
            }
        }
        updatePreferences { $0.shareSourcePath = newPath }
        for account in accounts { applySharingIfSafe(account.id) }
        return nil
    }

    // MARK: Status loop

    func startStatusLoop() {
        loopTask?.cancel()
        foregroundTask?.cancel()
        // Each second: is Claude Code running in one of Lanes' terminals? (Less often with none, or out of sight.)
        foregroundTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.refreshForegroundJobs()
                let matters = NSApp.isSeen && self?.terminals.values.contains { $0.kind == .terminal && $0.isRunning } == true
                try? await Task.sleep(nanoseconds: matters ? 1_000_000_000 : 3_000_000_000)
            }
        }
        loopTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let everyone = self.checkSoon
                self.checkSoon = false
                for id in self.state.accounts.map(\.id) {
                    // A check that failed is made again soon: the Mac may only have been busy.
                    if Self.isOld(self.statuses[id]?.authCheckedAt, self.statuses[id]?.authError != nil ? 45 : NSApp.isSeen ? 900 : 7_200) { await self.refreshAuth(id) }
                    if everyone || Self.isOld(self.statuses[id]?.agentsCheckedAt, self.asksAgain(id, isSeen: NSApp.isSeen)) { await self.refreshSessions(id) }
                }
                // What isn't running hardly changes: a look at all of it once a minute, and on coming back.
                let all = everyone || Self.isOld(self.allReadAt, 60)
                if all { self.allReadAt = Date() }
                self.readReportFiles(runningOnly: !all)
                self.refreshTitles(all: all)
                self.cleanSessionFiles()
                if Self.isOld(self.extensionsCheckedAt, 120) {
                    self.extensionsCheckedAt = Date()
                    self.refreshExtensionInstalls()
                }
                if Self.isOld(self.claudeCheckedAt, NSApp.isSeen ? 600 : 3_600) { await self.locateClaude(quietly: true) }
                // Lanes began to quit while Claude Code was being asked: nothing may start now.
                guard !Task.isCancelled else { return }
                if !self.shellFingerprint.isEmpty, self.shellFingerprint != ShellStartupFiles.fingerprint(home: self.paths.home) {
                    await self.readShellSettings()
                }
                if Self.isOld(self.historyCheckedAt, 60) { self.readHistory() }
                self.sleepQuietConversations()
                self.restMakers()
                self.runSchedules()
                self.retryWaitingSharing()
                self.updatePower()
                self.saveCopies()
                for chat in self.chats.values { chat.rest() }
                // Slower while Lanes is in the background, and at once on coming back.
                for second in 1...(NSApp.isActive ? 6 : 20) where !self.checkSoon && !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    if second % 2 == 0 { self.readReportFiles(runningOnly: true); }
                }
            }
        }
    }

    /// When everything in the list was last looked at, not only what runs.
    @ObservationIgnored private var allReadAt: Date?
    /// When something last happened in an account: a conversation began, ended or went on.
    @ObservationIgnored private var stirredAt: [UUID: Date] = [:]

    /// How old an answer about what runs in an account gets before Claude Code is asked again. Each question starts it
    /// once, which is most of what Lanes costs the Mac: so it's asked often only while the answer can change what's on
    /// screen, and hardly while nobody sees Lanes. Whatever acts on the answer asks again first when it's older than
    /// `SessionGuard.maxCheckAge`.
    func asksAgain(_ id: UUID, isSeen: Bool, now: Date = Date()) -> TimeInterval {
        // Something waits until nothing runs there.
        if sharingWaiting.contains(id) { return isSeen ? 18 : 60 }
        let stirred = stirredAt[id] ?? .distantPast
        guard isSeen, looksOften(id) || settingsPart != nil else {
            // Something went on there since, like another conversation begun in the same place from the person's phone.
            let isBehind = stirred > status(id).agentsCheckedAt ?? .distantPast
            return isSeen ? (isBehind ? 18 : 60) : (isBehind ? 60 : 240)
        }
        return now.timeIntervalSince(stirred) < 20 ? 5 : 15
    }

    /// Whether what runs in the account can change what's on screen now.
    func looksOften(_ id: UUID) -> Bool {
        if page == .account(id) || resumable.contains(where: { $0.accountId == id }) { return true }
        return records.contains { $0.accountId == id && (selectedSessions.contains($0.id) || poppedOut.contains($0.id) || pickedRecords.contains($0.id)) }
    }

    private static func isOld(_ date: Date?, _ seconds: TimeInterval) -> Bool {
        date.map { abs(Date().timeIntervalSince($0)) > seconds } ?? true
    }

    /// Lanes came to the front: look at the sessions now instead of at the next round.
    func becameActive() {
        checkSoon = true
        markSeen()
    }

    func refreshAuth(_ id: UUID) async {
        guard let account = account(id), let claude = claudePath else { return }
        statuses[id, default: AccountStatus()].checkingAuth = true
        let environment = launchEnvironment(for: account).variables
        let result = await ProcessRunner.run(claude, ClaudeCommands.authStatus, environment: environment, timeout: 30)
        var answer = (try? result.get()).flatMap { try? AuthStatus.parse($0.stdout) }
        if answer?.loggedIn == true,
           case .success(let text) = await ProcessRunner.run(claude, ["auth", "status", "--text"], environment: environment, timeout: 30) {
            answer?.planLabel = AuthStatus.planLabel(fromText: text.stdoutText)
        }
        guard self.account(id) != nil else { return }
        // Read only now: the sessions and browsers may have been checked meanwhile.
        var status = statuses[id] ?? AccountStatus()
        status.checkingAuth = false
        status.authCheckedAt = Date()
        switch result {
        case .success(let output):
            if let auth = answer {
                status.auth = auth
                status.authError = nil
                // Remember the signed-in email: it names the account and fills in its next sign-in.
                if let email = auth.email, auth.loggedIn, account.email != email,
                   let index = state.accounts.firstIndex(where: { $0.id == id }) {
                    state.accounts[index].email = email
                    save()
                }
            } else {
                status.authError = output.timedOut ? "Claude Code didn't answer in time." : "Couldn't read the sign-in status."
            }
        case .failure(let error):
            status.authError = error.localizedDescription
        }
        statuses[id] = status
    }

    /// Asks `claude agents --json` what's running in the account. Returns false when it
    /// didn't answer; the guards then wait, because Lanes can't know what's running.
    @discardableResult
    func refreshSessions(_ id: UUID) async -> Bool {
        guard let account = account(id), let claude = claudePath else { return false }
        let asked = Date()
        let result = await ProcessRunner.run(claude, ClaudeCommands.agentsJSON,
                                             environment: launchEnvironment(for: account).variables, timeout: 20)
        guard self.account(id) != nil else { return false }
        guard case .success(let output) = result, output.exitCode == 0,
              let list = try? AgentSession.parseList(output.stdout) else {
            statuses[id, default: AccountStatus()].agentsCheckedAt = nil
            return false
        }
        statuses[id, default: AccountStatus()].agents = list
        statuses[id, default: AccountStatus()].agentsCheckedAt = Date()
        endedPids = endedPids.filter { $0.value.account != id || $0.value.at > asked }
        // Keep each Lanes session's conversation id and claude.ai link current.
        let folder = account.folder.url(home: paths.home)
        for session in terminals.values where session.accountId == id && session.kind == .claude {
            guard let pid = session.pid, session.isRunning,
                  let agent = list.first(where: { $0.pid == pid }) else { continue }
            // (A branch is never the conversation it came from, whatever it reports while it opens.)
            if let conversation = agent.sessionId, conversation != session.record?.conversationId, conversation != session.record?.branchOf {
                // Another conversation now (/clear, or one picked from Claude Code's list): the name
                // Claude Code gave the old one doesn't fit it.
                updateRecord(session.id) { $0.conversationId = conversation; $0.autoTitle = nil; $0.branchOf = nil }
            }
            // The same conversation open in another process: both write to it.
            if let conversation = agent.sessionId,
               list.contains(where: { $0.sessionId == conversation && $0.pid != pid && !SessionGuard.isFinished($0.state) }) {
                if sharedConversations.insert(session.id).inserted, warnedShared.insert(session.id).inserted {
                    banner = "“\(title(of: session.id))” is also open somewhere else: another pane, Terminal or the Claude app. Two copies of one conversation can overwrite each other's work, so close one."
                }
            } else {
                sharedConversations.remove(session.id)
            }
            if session.record?.remoteControl == true,
               let remote = ClaudeSessionFiles.remoteSessionId(configFolder: folder, pid: pid),
               remote != session.remoteSessionId {
                session.remoteSessionId = remote
                updateRecord(session.id) { $0.remoteSessionId = remote }
            }
        }
        // Claude Code started by hand in the shell after a conversation quit: the pane follows
        // that conversation, so Resume later continues it. Only once it has a transcript (the
        // list of earlier conversations reports a temporary id).
        for session in terminals.values where session.accountId == id && session.kind == .terminal
            && claudeInside.contains(session.id) {
            guard let job = foregroundJobs[session.id],
                  let record = records.first(where: { $0.id == session.id }), record.kind == .claude,
                  let conversation = list.first(where: { $0.pid == job })?.sessionId,
                  conversation != record.conversationId,
                  ClaudeSessionFiles.hasTranscript(configFolder: folder, conversationId: conversation) else { continue }
            updateRecord(session.id) { $0.conversationId = conversation; $0.autoTitle = nil }
            pickedRecords.remove(session.id)
        }
        // A Lanes session that Claude Code moved to its background service (← on an empty
        // prompt, /bg): follow it there instead of treating it as someone else's.
        var moved = movedToBackground.filter { entry in records.contains { $0.id == entry.key && $0.accountId != id } }
        for record in records where record.accountId == id && record.kind == .claude && terminals[record.id]?.isRunning != true {
            if let bg = list.first(where: { $0.kind == .background && $0.sessionId == record.conversationId
                                            && !SessionGuard.isFinished($0.state) }),
               let bgId = bg.backgroundId {
                moved[record.id] = bgId
            }
        }
        if moved != movedToBackground { movedToBackground = moved }
        return true
    }

    /// Opens a session that moved to Claude Code's background service, with `claude attach`.
    func openBackground(_ recordId: UUID) {
        if let tabId = attachTerminals[recordId], terminals[tabId]?.isRunning == true {
            show(tabId)
            return
        }
        guard let record = records.first(where: { $0.id == recordId }), let bgId = movedToBackground[recordId],
              let account = account(record.accountId), let claude = claudePath else { return }
        let session = TerminalSession(kind: .shell, accountId: account.id, name: "\(record.name) (background)",
                                      folder: URL(fileURLWithPath: record.folder, isDirectory: true), preferences: preferences)
        wire(session)
        terminals[session.id] = session
        attachTerminals[recordId] = session.id
        session.start(executable: claude, arguments: ["attach", bgId], environment: launchEnvironment(for: account).envp)
        show(session.id)
    }

    /// Sessions in an account that Lanes didn't start (Terminal, the Claude app, background ones).
    /// Any kind Lanes doesn't know counts as running, so the guards fail safe.
    func externalSessions(_ id: UUID) -> [AgentSession] {
        SessionGuard.external(status(id).agents, ownPids: Set(terminals.values.compactMap(\.pid)).union(endedPids.keys),
                              ownBackgroundIds: Set(movedToBackground.values))
    }

    private func readReportFiles(runningOnly: Bool = false) {
        let fm = FileManager.default
        if !loadedUsage { loadSavedUsage() }
        var changed = false
        for account in state.accounts {
            let keys = records.filter { $0.accountId == account.id && $0.kind == .claude && (!runningOnly || terminals[$0.id]?.isRunning == true) }
                .map { $0.id.uuidString }
            if keys.isEmpty, runningOnly { continue }
            var reports: [UsageReport] = []
            for key in keys {
                let file = paths.statusDirectory.appendingPathComponent("\(key).json")
                guard let modified = (try? fm.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date else { continue }
                if readReports[key]?.modified != modified, let data = fm.contents(atPath: file.path) {
                    readReports[key] = (modified, UsageReport.parse(data, modifiedAt: modified))
                    if let id = UUID(uuidString: key), let report = SessionReport.parse(data), self.reports[id] != report {
                        self.reports[id] = report
                    }
                }
                if let usage = readReports[key]?.usage, usage.hasLimits { reports.append(usage) }
            }
            let previous = statuses[account.id]?.usage
            var current = previous
            if let newest = UsageReport.newest(reports) {
                current = previous.map { $0.updatedAt <= newest.updatedAt ? $0.merged(withNewer: newest) : $0 } ?? newest
            }
            current = current?.droppingExpired()
            if current?.hasLimits == false { current = nil }
            if current != previous {
                statuses[account.id, default: AccountStatus()].usage = current
                changed = true
            }
        }
        if changed { saveUsage() }
    }

    /// The session runs an older Claude Code than the one installed now: a restart moves it over.
    func isOutdated(_ id: UUID) -> Bool {
        guard let session = terminals[id], session.kind == .claude, session.isRunning,
              case .found(let installed) = claude, let running = reports[id]?.version,
              // Not a report left from before its last start.
              let written = readReports[id.uuidString]?.modified, let started = session.record?.lastStartedAt,
              written > started else { return false }
        return running < installed.version
    }

    var installedVersion: ClaudeVersion? {
        if case .found(let install) = claude { return install.version }
        return nil
    }

    /// Restarts the account's quiet sessions that run an older Claude Code; busy ones, and any
    /// waiting for an answer, are left alone.
    func restartOutdated(_ accountId: UUID) {
        for session in terminals.values where session.accountId == accountId && isOutdated(session.id) && isQuiet(session.id) {
            restart(session.id)
        }
    }

    func isQuiet(_ id: UUID) -> Bool {
        switch activity(of: id) {
        case .idle, .unseen: return true
        default: return false
        }
    }

    /// Deletes the private MCP files (they can hold keys) that nothing runs with any more.
    private func cleanSessionFiles() {
        let fm = FileManager.default
        let names = ((try? fm.contentsOfDirectory(atPath: paths.mcpDirectory.path)) ?? [])
            .filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) }
        guard !names.isEmpty else { return }
        var running: Set<String> = [], inUse: Set<String> = [], unsure: Set<String> = []
        for record in records where record.kind == .claude {
            let key = record.id.uuidString
            if terminals[record.id]?.isRunning == true { running.insert(key); continue }
            if movedToBackground[record.id] != nil || openElsewhere(record) { inUse.insert(key) }
            // Whether Claude Code took it over shows in the account's next answer.
            let ended = endedAt[record.id] ?? .distantPast
            if let checked = status(record.accountId).agentsCheckedAt, checked > ended.addingTimeInterval(5) { continue }
            unsure.insert(key)
        }
        for key in SessionFiles.removable(files: Set(names), running: running, inUse: inUse, unsure: unsure) {
            try? fm.removeItem(at: paths.mcpDirectory.appendingPathComponent("\(key).json"))
        }
    }

    @ObservationIgnored private var loadedUsage = false

    private func loadSavedUsage() {
        loadedUsage = true
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: paths.usageFile),
              let saved = try? decoder.decode([String: UsageReport].self, from: data) else { return }
        for (key, report) in saved {
            guard let id = UUID(uuidString: key), account(id) != nil else { continue }
            let live = report.droppingExpired()
            if live.hasLimits { statuses[id, default: AccountStatus()].usage = live }
        }
    }

    private func saveUsage() {
        var out: [String: UsageReport] = [:]
        for (id, status) in statuses { if let usage = status.usage { out[id.uuidString] = usage } }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(out) { try? PrivateFile.write(data, to: paths.usageFile) }
    }

    func updatePower() {
        let running = terminals.values.contains { $0.isRunning } || !crew.open.isEmpty
        let working = terminals.values.contains { $0.kind == .claude && $0.programStatus?.state == "working" } || crew.open.contains { $0.state == .working }
        PowerManager.shared.update(sessionsRunning: running, keepAwake: preferences.keepAwake, anyWorking: working)
    }

    // MARK: Sharing

    /// Applies the account's sharing in its folder, unless a session Lanes didn't start is
    /// running there (settings reload live) or Lanes hasn't checked recently; "Apply now"
    /// overrides that. When the main folder changed, what came from the old one goes first.
    @discardableResult
    func applySharingIfSafe(_ id: UUID) -> Bool {
        // What's shared is already in place there, and belongs to the Lanes the person uses.
        guard !paths.isPreview else { return true }
        guard let account = account(id) else { return false }
        let source = preferences.shareSource(home: paths.home)
        var current = sharingStates[id] ?? SharingState()
        let oldSource = current.source.flatMap { SharingCoordinator.sameFolder($0, source, home: paths.home) ? nil : $0 }
        let isSource = SharingCoordinator.isSource(account, source: source, home: paths.home)
        if isSource && oldSource == nil {
            sharingWaiting.remove(id)
            return true
        }
        if outsideSessionBlocker(id) != nil && !account.applySharingNow {
            sharingWaiting.insert(id)
            return false
        }
        // "Apply now" is used up here, whether or not the writes below work. Left on after a
        // failed write, it would let every later write skip the check above.
        if account.applySharingNow, let index = state.accounts.firstIndex(where: { $0.id == id }) {
            state.accounts[index].applySharingNow = false
            save()
        }
        do {
            if let oldSource {
                current = try SharingCoordinator.clearFolderItems(account: account, oldSource: oldSource,
                                                                  home: paths.home, state: current)
                sharingStates[id] = current
                saveSharingStates()
            }
            if isSource {
                sharingReports[id] = nil
            } else {
                let (report, newState) = try SharingCoordinator.applyFolderItems(
                    account: account, source: source, home: paths.home,
                    state: current, settingsAllowed: preferences.settingsSharingVerified)
                sharingStates[id] = newState
                saveSharingStates()
                sharingReports[id] = report
            }
            sharingWaiting.remove(id)
            return true
        } catch {
            banner = "Sharing for \(displayName(account)) didn't finish: \(error.localizedDescription)"
            return false
        }
    }

    private func retryWaitingSharing() {
        for id in sharingWaiting where outsideSessionBlocker(id) == nil {
            applySharingIfSafe(id)
        }
    }

    // MARK: Sessions

    /// Starts a new Claude Code session for an account. With `earlier`, Claude Code first lists the
    /// account's earlier conversations in the folder, and the person picks one to continue.
    @discardableResult
    func startSession(accountId: UUID, folder: URL, name: String? = nil, remoteControl: Bool? = nil,
                      earlier: Bool = false, message: String? = nil, ownCopy: Bool = false, copyNamed: String? = nil, copyFrom: Worktree.Base? = nil,
                      choices: StartChoices = StartChoices(), project: UUID? = nil, leads: Bool = false, together: UUID? = nil, beside: UUID? = nil, onlyLooks: Bool = false,
                      id: UUID = UUID(), copying run: TogetherRun? = nil, waits: Bool = false) -> TerminalSession? {
        guard account(accountId) != nil else { return nil }
        guard claudePath != nil else {
            banner = "Claude Code isn't installed yet. Lanes shows how to install it on its first page."
            return nil
        }
        let conversation = UUID()
        // Without a name from the person, Claude Code names the conversation (its terminal title).
        let chosen = name.map(ClaudeCommands.cleanSessionName).flatMap { $0.isEmpty ? nil : $0 }
        var record = SessionRecord(id: id, accountId: accountId, name: ClaudeCommands.cleanSessionName(folder.folderName),
                                   folder: folder.path,
                                   conversationId: earlier ? "" : conversation.uuidString.lowercased(),
                                   remoteControl: remoteControl ?? startsRemote(accountId),
                                   browserControl: account(accountId)?.browserControl ?? false)
        record.customTitle = chosen
        (record.project, record.leads, record.together, record.beside, record.onlyLooks) = (project, leads, run?.id ?? together, beside, onlyLooks)
        // A project's agent can say how freely it acts: that holds too when it only begins once Lanes was opened again.
        if project != nil { record.mode = choices.mode?.flag }
        records.append(record)
        saveRecords()
        if let run { self.together.add(run) }
        // The first message waits until Claude Code is ready for it.
        if let message = message?.trimmingCharacters(in: .whitespacesAndNewlines), !message.isEmpty {
            let chat = chat(record.id)
            chat.sent(message)
            chat.outbox = [message]
            drafts.save()
            remember(message, asFirstOf: record.id)
        }
        let copy = ownCopy ? copyNamed ?? Worktree.name(for: message.map(LeadWords.words) ?? chosen ?? folder.folderName, id: conversation) : nil
        if waits, let project {
            updateRecord(id) { $0.running = false }
            leadDesk.lineUp(id, project: project) { [weak self] in
                guard let self, let record = self.record(id), launch(record, start: .new(conversationId: conversation), worktree: copy, copyFrom: copyFrom, choices: choices) == nil else { return }
                takeBackUnsent(id)
            }
            return nil
        }
        let session = launch(record, start: earlier ? .pick : .new(conversationId: conversation), worktree: copy, copyFrom: copyFrom, choices: choices)
        // It couldn't start (its folder is gone), and the window says why: there's nothing to keep in the list.
        if session == nil, !isMakingCopy(record.id) { forget(record.id) }
        return session
    }

    /// Carries on in a copy of a conversation, in the same account and folder. The original stays as
    /// it is, running or not.
    @discardableResult
    func branchOff(_ id: UUID) -> TerminalSession? {
        guard let original = records.first(where: { $0.id == id }), original.kind == .claude, !original.isShared, original.hasConversation else { return nil }
        guard claudePath != nil else {
            banner = "Claude Code isn't installed yet. Lanes shows how to install it on its first page."
            return nil
        }
        let conversation = UUID()
        var record = SessionRecord(accountId: original.accountId, name: original.name, folder: original.folder, conversationId: conversation.uuidString.lowercased(),
                                   remoteControl: original.remoteControl, browserControl: original.browserControl)
        record.customTitle = SessionTitle.branch(of: title(of: id), taken: Set(records.filter { $0.accountId == original.accountId }.compactMap(\.customTitle)))
        // A branch of a branch nobody wrote in is one of the conversation they both came from.
        let own = account(original.accountId).map { ClaudeSessionFiles.hasTranscript(configFolder: $0.folder.url(home: paths.home), conversationId: original.conversationId) } ?? false
        let from = own ? original.conversationId : original.branchOf ?? original.conversationId
        (record.branchOf, record.onlyLooks) = (from, original.onlyLooks)
        records.append(record)
        saveRecords()
        return launch(record, start: .branch(of: from, conversationId: conversation))
    }

    /// Opens a terminal for an account in a folder: the person's shell, where `claude` uses that
    /// account. It's kept like a conversation: listed under the account, stopped and started again
    /// there, and offered with the sessions to resume when Lanes opens again (as a new shell in
    /// the same folder). It doesn't need the account signed in, or Claude Code installed.
    @discardableResult
    func startTerminal(accountId: UUID, folder: URL, name: String? = nil) -> TerminalSession? {
        guard account(accountId) != nil else { return nil }
        // Named after the folder, with a number when another of the account's terminals has that name.
        let base = ClaudeCommands.cleanSessionName(folder.folderName)
        let taken = Set(records.filter { $0.accountId == accountId && $0.kind == .terminal }.map(\.name))
        var unique = base
        var number = 2
        while taken.contains(unique) {
            unique = "\(base) \(number)"
            number += 1
        }
        var record = SessionRecord(kind: .terminal, accountId: accountId, name: unique, folder: folder.path,
                                   conversationId: "", remoteControl: false, browserControl: false)
        let typed = name.map { TextSafety.clean($0).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
        record.customTitle = typed.isEmpty ? nil : String(typed.prefix(120))
        records.append(record)
        saveRecords()
        return launchTerminal(record)
    }

    /// Starts a terminal's shell: a login shell in its folder, with its account's environment
    /// (the same as a Claude session's, so `claude` there uses the account).
    private func launchTerminal(_ saved: SessionRecord) -> TerminalSession? {
        // The current record: the one passed in may be an older copy (the Resume bar's).
        guard let record = records.first(where: { $0.id == saved.id }), let account = account(record.accountId) else {
            return nil
        }
        if let existing = terminals[record.id], existing.isRunning {
            showStarted(existing.id)
            return existing
        }
        let folder = URL(fileURLWithPath: record.folder, isDirectory: true)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDir), isDir.boolValue else {
            banner = "The folder \(paths.displayPath(folder)) isn't there any more, so the terminal “\(title(of: record.id))” can't start. Right-click it in the sidebar to remove it from Lanes."
            updateRecord(record.id) { $0.running = false }
            return nil
        }
        let session = TerminalSession(id: record.id, kind: .terminal, accountId: account.id, name: record.name,
                                      folder: folder, preferences: preferences)
        session.record = record
        session.notices = shellNotices(for: account)
        wire(session)
        terminals[record.id] = session
        session.start(executable: loginShell, arguments: ["-l"], environment: launchEnvironment(for: account).envp)
        updateRecord(record.id) {
            $0.running = true
            $0.lastStartedAt = Date()
        }
        show(session.id)
        log.info("Opened a terminal for an account")
        return session
    }

    /// True when the pane is a terminal now: one the person opened, or the shell that follows
    /// when Claude Code quits in a conversation's pane. Not while Claude Code runs in it.
    func isTerminal(_ id: UUID) -> Bool {
        if let session = terminals[id], session.isRunning {
            return session.kind == .terminal && !claudeInside.contains(id)
        }
        return records.first { $0.id == id }?.kind == .terminal
    }

    /// True when the pane is a Claude session now: Lanes started Claude Code there, or the
    /// person did in its terminal. A stopped conversation counts too.
    func showsClaude(_ id: UUID) -> Bool {
        guard maker(of: id) == .claude else { return false }
        if let session = terminals[id], session.isRunning {
            return session.kind == .claude || (session.kind == .terminal && claudeInside.contains(id))
        }
        return records.first { $0.id == id }?.kind == .claude
    }

    /// The shell running in a conversation's pane since Claude Code quit there.
    func isShellAfterClaude(_ id: UUID) -> Bool {
        guard let session = terminals[id], session.kind == .terminal, session.isRunning else { return false }
        return records.first { $0.id == id }?.kind == .claude
    }

    /// True when Terminal, the Claude app or another program has this conversation open now,
    /// by the account's last `claude agents` answer. Resuming it in Lanes too would make two
    /// copies, which can overwrite each other's work. Never for a terminal: it has no conversation.
    func openElsewhere(_ record: SessionRecord) -> Bool {
        guard record.kind == .claude, record.maker == .claude, terminals[record.id]?.isRunning != true else { return false }
        return !SessionGuard.holding(conversation: record.conversationId,
                                     in: externalSessions(record.accountId)).isEmpty
    }

    /// Resume, from a button. The buttons are greyed out while the conversation is open somewhere
    /// else; this checks again in case that changed since, and then only explains.
    func requestResume(_ record: SessionRecord) {
        // Another program may have opened it since: ask before starting a second copy.
        guard record.kind == .claude, !isEmpty(record), !knowsWhatsOpen(record.accountId) else { resumeUnlessOpen(record); return }
        Task {
            await refreshSessions(record.accountId)
            if let now = records.first(where: { $0.id == record.id }) { resumeUnlessOpen(now) }
        }
    }

    func resumeUnlessOpen(_ record: SessionRecord) {
        guard !openElsewhere(record) else {
            banner = "“\(title(of: record.id))” is open somewhere else now, like Terminal or the Claude app. Close it there to continue it here."
            return
        }
        resume(record)
    }

    /// The Resume bar's Resume All: every session that was running when Lanes quit, except
    /// conversations open somewhere else now. Asks Claude Code again first if its answer is old.
    func resumeAll() async {
        guard !resumingAll else { return }
        resumingAll = true
        defer { resumingAll = false }
        for id in Set(resumable.filter { $0.kind == .claude }.map(\.accountId)) where !knowsWhatsOpen(id) {
            await refreshSessions(id)
        }
        await resume(resumable.filter { !openElsewhere($0) })
    }

    /// Resumes these a few at a time, the last used first: each is a program of its own, and dozens
    /// starting at once would hold the Mac up. What's on screen stays, or the first one opens if
    /// nothing is. "Not now" leaves the rest.
    private func resume(_ list: [SessionRecord]) async {
        var missing = 0
        for (index, record) in list.sorted(by: { lastActive($0) > lastActive($1) }).enumerated() {
            while startingCount >= 3, !isQuitting { try? await Task.sleep(nanoseconds: 100_000_000) }
            guard !isQuitting else { return }
            guard resumable.contains(where: { $0.id == record.id }), !openElsewhere(record) else { continue }
            if !FileManager.default.fileExists(atPath: record.folder) { missing += 1 }
            if index == 0, selectedSessions.isEmpty, settingsPart == nil { resume(record) } else { keepingTheScreen { resume(record) } }
        }
        if missing > 1 { banner = "\(missing) of them couldn't start: their folders aren't there any more. They're still in the list." }
    }

    /// Claude Code programs that are still starting up. One that asks something first, or takes long, isn't waited for.
    private var startingCount: Int {
        terminals.values.filter { $0.kind == .claude && $0.runState == .running && !$0.wasReady && $0.programStatus == nil && !$0.slowToStart }.count
    }

    /// Starts something, and leaves the screen as it is.
    func keepingTheScreen<Result>(_ start: () -> Result) -> Result {
        let (open, page, settings, filled) = (selectedSessions, page, settingsPart, filledPane)
        defer { (selectedSessions, self.page, settingsPart, filledPane) = (open, page, settings, filled) }
        return start()
    }

    /// Whether the account's last `claude agents` answer is recent enough to go by.
    func knowsWhatsOpen(_ id: UUID) -> Bool {
        guard let checked = status(id).agentsCheckedAt else { return false }
        return abs(Date().timeIntervalSince(checked)) <= SessionGuard.maxCheckAge
    }

    /// Resumes a saved session's conversation, or opens a terminal again in its folder.
    @discardableResult
    func resume(_ record: SessionRecord) -> TerminalSession? {
        resumable.removeAll { $0.id == record.id }
        // Changing hands: whoever gets it is started there.
        guard !crew.handing.contains(record.id) else { return nil }
        if record.maker != .claude { openMaker(record.id); return nil }
        // It never began: Lanes was closed while it waited for its turn, or for its copy.
        if together.run(of: record.id)?.needsCopy(record.id) == true { startFresh(record.id); return nil }
        if record.kind == .terminal { return launchTerminal(record) }
        // The shell that followed Claude Code there closes first; the conversation then
        // continues in the same pane.
        if let shell = terminals[record.id], shell.kind == .terminal, shell.isRunning {
            restartAfterExit.insert(record.id)
            shell.stop()
            showStarted(record.id)
            return shell
        }
        // A branch nobody wrote in yet has no file of its own: it's made again.
        if let original = record.branchOf, let own = UUID(uuidString: record.conversationId), let account = account(record.accountId),
           !ClaudeSessionFiles.hasTranscript(configFolder: account.folder.url(home: paths.home), conversationId: record.conversationId) {
            return launch(record, start: .branch(of: original, conversationId: own))
        }
        // Nothing picked from Claude Code's list yet: show the list again.
        guard !nothingPicked(record) else { return launch(record, start: .pick) }
        // Claude Code has no file of it: it ended before anything was said (Lanes may have only just opened and not know
        // that yet), or Claude took it over from another agent. There's nothing to resume.
        if record.isShared || record.autoTitle == nil, let own = UUID(uuidString: record.conversationId), !hasSaved(record) { return launch(record, start: .new(conversationId: own)) }
        resumeAttempt[record.id] = Date()
        return launch(record, start: .resume(conversationId: record.conversationId))
    }

    /// True for a session started from Claude Code's list where no conversation was picked: no id
    /// yet, or only the id Claude Code reports while the list is open, which has no transcript.
    /// Never for a terminal, which has no conversation to pick.
    private func nothingPicked(_ record: SessionRecord) -> Bool {
        guard record.kind == .claude, !record.isShared else { return false }
        guard record.hasConversation else { return true }
        guard pickedRecords.contains(record.id), let account = account(record.accountId) else { return false }
        return !ClaudeSessionFiles.hasTranscript(configFolder: account.folder.url(home: paths.home),
                                                 conversationId: record.conversationId)
    }

    private func launch(_ record: SessionRecord, start: ClaudeCommands.SessionStart, worktree: String? = nil, copyFrom: Worktree.Base? = nil,
                        choices: StartChoices = StartChoices()) -> TerminalSession? {
        guard let account = account(record.accountId) else { return nil }
        guard let claude = claudePath else {
            banner = "Claude Code isn't installed yet. Lanes shows how to install it on its first page."
            return nil
        }
        if let existing = terminals[record.id], existing.isRunning {
            showStarted(existing.id)
            return existing
        }
        if movedToBackground[record.id] != nil {
            // It's running in Claude Code's background service; a second copy would share the conversation.
            openBackground(record.id)
            return nil
        }
        if let gone = copyGone(record.id) {
            banner = gone
            updateRecord(record.id) { $0.running = false }
            return nil
        }
        var folder = URL(fileURLWithPath: record.folder, isDirectory: true), choices = choices
        // As it was first asked for: a chat of a project's agent is no freer for having waited.
        if case .new = start, record.maker == .claude { choices.mode = choices.mode ?? record.mode.flatMap(PermissionMode.from(flag:)) }
        if case .new = start, worktree == nil {
            if startsWithCopy(record.id, { [weak self] way in
                guard let self, let record = self.record(record.id) else { return false }
                var choices = choices
                choices.mode = choices.mode ?? way.mode.flatMap(PermissionMode.from(flag:))
                return launch(record, start: start, worktree: way.claudes, copyFrom: way.base, choices: choices) != nil
            }) { return nil }
            // Begun again, it's still in its copy. (One that's picked up goes back there by itself.)
            folder = ownCopy(of: record.id) ?? folder
        }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDir), isDir.boolValue else {
            banner = "The folder \(paths.displayPath(folder)) isn't there any more, so “\(title(of: record.id))” can't start. Right-click it in the sidebar to remove it from Lanes."
            updateRecord(record.id) { $0.running = false }
            return nil
        }
        applySharingIfSafe(account.id)
        let source = preferences.shareSource(home: paths.home)
        let additions = SharingCoordinator.launchAdditions(account: account, source: source, home: paths.home,
                                                           paths: paths, sessionFolder: folder, sessionKey: record.id.uuidString)
        if !additions.notes.isEmpty { banner = additions.notes.joined(separator: " ") }

        // The person's choices for Claude Code first: what Lanes itself needs goes over them.
        let claudeChoices = preferences.claude.with(account.claude)
        var settings: [String: Any] = claudeChoices.settings
        // Claude Code can connect by itself too, when the account's own settings say so.
        if !record.remoteControl { settings["remoteControlAtStartup"] = false }
        settings.merge(additions.settings) { _, lanes in lanes }
        if worktree != nil, let copyFrom {
            var copies = settings["worktree"] as? [String: Any] ?? [:]
            copies["baseRef"] = copyFrom.rawValue
            settings["worktree"] = copies
        }
        var extra: [String: String] = [:]
        if let script = Helpers.statusLine {
            settings["statusLine"] = ["type": "command", "command": Helpers.shellQuote(script)]
            // Kept longer than Claude Code's 30 days, unless the account's own settings say how long.
            if preferences.keepDays != Retention.claudeDefault, Retention.ownSetting(accountFolder: account.folder.url(home: paths.home)) == nil {
                settings["cleanupPeriodDays"] = preferences.keepDays
            }
            extra["LANES_STATUS_DIR"] = paths.statusDirectory.path
            extra["LANES_SESSION_KEY"] = record.id.uuidString
            if let own = SharingCoordinator.ownStatusLineCommand(sessionFolder: folder,
                                                                 accountFolder: account.folder.url(home: paths.home)) {
                extra["LANES_STATUS_CHAIN"] = own
            }
        }
        if let script = Helpers.liveText, preferences.openAsChat, let version = installedVersion, version >= LiveText.since {
            // Adds to the person's own hooks: Claude Code runs them all.
            settings["hooks"] = ["MessageDisplay": [["hooks": [["type": "command", "command": Helpers.shellQuote(script), "timeout": 5]]]]]
            extra["LANES_LIVE_DIR"] = paths.liveDirectory.path
            extra["LANES_SESSION_KEY"] = record.id.uuidString
        }
        let project = projectStart(record)
        if let project { settings["permissions"] = ProjectAccess.permissions(settings["permissions"] as? [String: Any] ?? [:], own: project.own, folders: project.folders) }
        let settingsJSON = (try? JSONSerialization.data(withJSONObject: settings, options: [.sortedKeys, .withoutEscapingSlashes]))
            .flatMap { String(data: $0, encoding: .utf8) }
        var options = ClaudeCommands.SessionOptions(name: record.customTitle, start: start, remoteControl: record.remoteControl,
                                                chrome: account.browserControl, settingsJSON: settingsJSON,
                                                mcpConfigFile: additions.mcpConfigFile?.path, worktree: worktree, choices: choices)
        (options.briefFile, options.onlyLooks) = (project?.brief.path, record.onlyLooks)
        if let project, !project.tools.isEmpty {
            let file = SharingCoordinator.mcpFile(paths: paths, sessionKey: record.id.uuidString)
            if (try? MCPConfigBuilder.add(project.tools, to: file)) != nil {
                options.mcpConfigFile = file.path
                options.allowedTools = project.tools.flatMap { one in one.allowed.map { "mcp__\(one.name)__\($0)" } }
            }
        }
        let args = ClaudeCommands.session(options)
        let env = launchEnvironment(for: account, extra: extra).envp

        let session = TerminalSession(id: record.id, kind: .claude, accountId: account.id, name: record.name,
                                      folder: folder, preferences: preferences)
        session.record = record
        session.remoteSessionId = record.remoteSessionId
        wire(session)
        terminals[record.id] = session
        startedChoices[record.id] = claudeChoices
        if preferences.keepSessions, let program = Helpers.keeper, (try? AppPaths.ensurePrivateDirectory(paths.keeperDirectory)) != nil {
            session.startKept(by: Keeper(program: program, folder: paths.keeperDirectory), executable: claude, arguments: args, environment: env)
        } else {
            session.start(executable: claude, arguments: args, environment: env)
        }
        if start == .pick { pickedRecords.insert(record.id) }
        updateRecord(record.id) {
            $0.asleep = false
            $0.running = true
            $0.lastStartedAt = Date()
            $0.browserControl = account.browserControl
        }
        showStarted(session.id)
        log.info("Started a Claude Code session for an account")
        return session
    }

    func stop(_ id: UUID) {
        if isMakingCopy(id) { dontBegin(id) }
        if maker(of: id) != .claude { closeMaker(id) } else { terminals[id]?.stop() }
    }

    /// Ends Claude Code in a conversation another agent takes over, once it has saved everything. False
    /// when it doesn't end, or runs where Lanes can't end it.
    func closeClaude(_ id: UUID) async -> Bool {
        guard movedToBackground[id] == nil else { return false }
        guard let session = terminals[id] else { return true }
        restartAfterExit.remove(id)
        // One that has only just started can't be told to stop before its process is known.
        for _ in 0..<60 where session.pid == nil && session.isRunning { try? await Task.sleep(nanoseconds: 50_000_000) }
        await stopAndWait([session])
        guard !session.isRunning else { return false }
        if terminals[id] === session { terminals[id] = nil }
        return true
    }

    /// Claude takes a conversation over: with its own thread when it had the conversation before, else with a new one.
    func openClaude(_ id: UUID, model: String?, effort: String?) -> Bool {
        let choices = StartChoices(model: model.flatMap(StartChoices.Model.init), effort: effort.flatMap(StartChoices.Effort.init))
        guard let record = record(id), let conversation = UUID(uuidString: record.conversationId) else { return false }
        return launch(record, start: hasSaved(record) ? .resume(conversationId: record.conversationId) : .new(conversationId: conversation), choices: choices) != nil || isMakingCopy(id)
    }

    func restart(_ id: UUID) {
        guard !crew.handing.contains(id) else { return }
        if maker(of: id) != .claude {
            Task {
                await crew.sessions[id]?.close()
                openMaker(id)
            }
            return
        }
        guard let session = terminals[id] else {
            if let record = records.first(where: { $0.id == id }) { resume(record) }
            return
        }
        if session.isRunning {
            restartAfterExit.insert(id)
            session.stop()
        } else if let record = records.first(where: { $0.id == id }) {
            resume(record)
        }
    }

    /// Something was written to it while it was stopping: it's picked up again once it has ended.
    func continueAfterExit(_ id: UUID) { if !crew.handing.contains(id) { restartAfterExit.insert(id) } }

    /// Forgets a stopped session (its conversation stays in Claude Code's history).
    func forget(_ id: UUID) {
        if isRunning(id) || crew.handing.contains(id) || isMakingCopy(id) { return }
        together.titles[id] = title(of: id)
        if let project = record(id)?.project {
            _ = leadDesk.leaveLine(id)
            leadDesk.change(project, at: place(of: project)) { $0.forget(id) }
        }
        terminals[id] = nil
        chats[id] = nil
        forgetSharedChat(id)
        selectedSessions.removeAll { $0 == id }
        unseen.remove(id)
        records.removeAll { $0.id == id }
        // Out of the Resume bar too, or Resume All would start it again, with no record.
        resumable.removeAll { $0.id == id }
        pickedRecords.remove(id)
        removeSessionFiles(id)
        saveRecords()

    }

    func addRecord(_ record: SessionRecord) {
        records.append(record)
        saveRecords()
    }

    func updateRecord(_ id: UUID, saves: Bool = true, _ change: (inout SessionRecord) -> Void) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        let before = records[index]
        change(&records[index])
        guard records[index] != before else { return }
        terminals[id]?.record = records[index]
        if saves { saveRecords() }
    }

    private func wire(_ session: TerminalSession) {
        session.onExit = { [weak self] session, code in self?.handleExit(session, code: code) }
        session.onStatusChange = { [weak self] session in self?.handleStatusChange(session) }
        session.onOpenLink = { [weak self] session, link in
            guard let self, let account = self.account(session.accountId) else { return }
            Browsers.openClickedLink(link, with: account.browser)
        }
    }

    private func handleExit(_ session: TerminalSession, code: Int32?) {
        defer {
            togetherNews(session.id)
            if session.kind == .claude { noticed(session.id, !session.stoppedByLanes && (code ?? 1) != 0 ? .failed("Claude Code quit.") : nil) }
        }
        switch session.kind {
        case .claude:
            endedAt[session.id] = Date()
            stirredAt[session.accountId] = Date()
            if let pid = session.pid { endedPids[pid] = (session.accountId, Date()) }
            try? FileManager.default.removeItem(at: liveFile(session.id))
            // Lanes' copy is closed, so there's no second copy any more. (The status loop
            // only looks at running sessions, so it wouldn't clear the mark.)
            sharedConversations.remove(session.id)
            if !isQuitting {
                updateRecord(session.id) { $0.running = false }
                takingBack[session.id] = Task { await takeBackUnheard(session.id); takingBack[session.id] = nil }
            }
            if restartAfterExit.remove(session.id) != nil, !isQuitting, let record = records.first(where: { $0.id == session.id }) {
                resume(record)
                takeBackUnsent(session.id)
                return
            }
            // Asleep: its last screen goes too, so it takes no memory. The chat still shows it all.
            if !isQuitting, records.first(where: { $0.id == session.id })?.asleep == true, terminals[session.id] === session {
                terminals[session.id] = nil
                return
            }
            // Claude Code's list of earlier conversations closed without one being picked:
            // there's nothing to keep or resume.
            if !isQuitting, let record = records.first(where: { $0.id == session.id }), nothingPicked(record) {
                forget(session.id)
            }
            // A resume that failed right away: the conversation may be gone. Offer a fresh start.
            var failedResume = false
            if let attempted = resumeAttempt.removeValue(forKey: session.id), Date().timeIntervalSince(attempted) < 8,
               (code ?? 0) != 0 {
                failedResume = true
                banner = "“\(title(of: session.id))” couldn't continue its conversation. Its terminal (⌥⌘T) shows why; ⋯ > Start Fresh begins a new one there."
            }
            if !isQuitting {
                // What was waiting to go, or was in its prompt, goes back in the box.
                flushOutbox(session.id)
                takeBackUnsent(session.id)
            }
            // The person quit Claude Code (Ctrl+C, /exit): the pane carries on as a terminal in
            // its folder, as it would in Terminal. Not when Lanes stopped it. A chat stays the chat:
            // writing to it carries on.
            if !isQuitting, !failedResume, !session.stoppedByLanes, session.startFailure == nil,
               records.contains(where: { $0.id == session.id }) {
                if showsChat(session.id) {
                    if (code ?? 1) != 0 { banner = "Claude Code quit in “\(title(of: session.id))”. Write to it to carry on; its terminal (⌥⌘T) shows what happened." }
                    updatePower()
                    return
                }
                // After SwiftTerm has finished with the ended program.
                Task { @MainActor [weak self] in self?.openShellAfterClaude(session) }
            }
        case .terminal:
            // Like a conversation, it stays in the sidebar and its pane keeps the last output;
            // Restart opens a new shell there.
            if !isQuitting {
                updateRecord(session.id) { $0.running = false }
            }
            claudeInside.remove(session.id)
            foregroundJobs[session.id] = nil
            if restartAfterExit.remove(session.id) != nil, !isQuitting, let record = records.first(where: { $0.id == session.id }) {
                resume(record)
                takeBackUnsent(session.id)
                return
            }
            // The shell after Claude Code ended: the pane is the conversation again, with Resume.
            if records.first(where: { $0.id == session.id })?.kind == .claude, terminals[session.id] === session {
                terminals[session.id] = nil
            }
        case .signIn:
            Task { await refreshAuth(session.accountId) }
        case .shell:
            if code == 0 { closeTab(session.id) }
        }
        updatePower()
    }

    /// A login shell in a conversation's pane after Claude Code quit there, below its last
    /// output, with the account's environment (so `claude` there uses the account).
    private func openShellAfterClaude(_ ended: TerminalSession) {
        guard terminals[ended.id] === ended, !ended.isRunning, !isQuitting,
              let record = records.first(where: { $0.id == ended.id }), let account = account(record.accountId) else { return }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: ended.folder.path, isDirectory: &isDir), isDir.boolValue else { return }
        let shell = TerminalSession(id: ended.id, kind: .terminal, accountId: account.id, name: ended.name,
                                    folder: ended.folder, preferences: preferences, reusing: ended.terminal)
        shell.record = record
        wire(shell)
        terminals[ended.id] = shell
        shell.prepareForShell(note: "Claude Code quit. This is a terminal in its folder now; Resume continues the conversation.")
        shell.start(executable: loginShell, arguments: ["-l"], environment: launchEnvironment(for: account).envp)
        log.info("Opened a terminal where Claude Code quit")
    }

    /// Notices Claude Code running in one of Lanes' terminals (the person typed `claude`), so the
    /// pane shows as a Claude session until it quits. Only local calls, once a second.
    private func refreshForegroundJobs() {
        var inside: Set<UUID> = []
        var jobs: [UUID: Int32] = [:]
        for session in terminals.values where session.kind == .terminal && session.isRunning {
            guard let job = session.foregroundJob else {
                // Back at the shell: whatever Claude Code last reported is over.
                if session.programStatus != nil { session.programStatus = nil }
                continue
            }
            jobs[session.id] = job
            let path = ForegroundProgram.executablePath(job)
            if session.programStatus != nil || path.map({ ForegroundProgram.isClaude(path: $0, claudePath: claudePath) }) == true {
                inside.insert(session.id)
            }
        }
        foregroundJobs = jobs
        if inside != claudeInside { claudeInside = inside }
    }

    private func handleStatusChange(_ session: TerminalSession) {
        stirredAt[session.accountId] = Date()
        chats[session.id]?.lookAgain()
        updatePower()
        togetherNews(session.id)
        // Finished while nobody was looking: the sidebar marks it until it's opened.
        let state = session.programStatus?.state
        let previous = lastProgramState.updateValue(state ?? "", forKey: session.id)
        if state == "working" { outcomes[session.id] = nil }
        if state == "done", let message = session.programStatus?.message, !message.isEmpty { outcomes[session.id] = message }
        if session.kind == .claude, state == "done" || state == "idle" { letGoOfHeard(session.id) }
        if state == "blocked" { if previous != "blocked" { waitingSince[session.id] = Date() } } else { waitingSince[session.id] = nil }
        // Claude Code in a terminal reports the same way (a shell never does).
        let claude = session.kind == .claude || session.kind == .terminal
        if claude, previous == "working", state != "working", !isFrontmost(session.id) {
            unseen.insert(session.id)
        }
        let worked = workTimes[session.id, default: WorkTime()].update(state)
        if claude, state == "done", let worked, worked > worthSaying { notifyFinished(session) }
        flushOutbox(session.id)
        noticed(session.id)
        guard claude, preferences.notifyWaiting, let status = session.programStatus, status.state == "blocked",
              !isFrontmost(session.id) else { return }
        let what: String
        switch status.kind {
        case "permission": what = "needs your permission"
        case "question": what = "has a question"
        case "auth": what = "needs you to sign in"
        default: what = "is waiting for you"
        }
        notify(session, body: "\(title(of: session.id)) \(what)." + (waitingFor(session.id).map { "\n" + $0 } ?? ""))
    }

    /// Reads the names Claude Code saved for Lanes' conversations (its `/resume` list shows the
    /// same ones), in the background and only what was added since the last read.
    func refreshTitles(all: Bool = true) {
        guard !readingTitles else { return }
        let new = records.filter { orderDates[$0.id] == nil }
        if !new.isEmpty { orderDates.merge(new.map { ($0.id, lastActive($0)) }) { $1 } }
        let jobs: [(UUID, String, URL, String, TranscriptTitles, URL?)] = records.compactMap { record in
            guard record.hasConversation, all || terminals[record.id] != nil || selectedSessions.contains(record.id) || transcriptTitles[record.conversationId] == nil, let account = account(record.accountId) else { return nil }
            return (record.id, record.conversationId, account.folder.url(home: paths.home), record.name,
                    transcriptTitles[record.conversationId] ?? TranscriptTitles(), transcriptPaths[record.conversationId])
        }
        guard !jobs.isEmpty else { return }
        readingTitles = true
        Task.detached(priority: .utility) { [weak self] in
            var results: [(UUID, String, URL, TranscriptTitles, String, Date?)] = []
            var missing: Set<UUID> = []
            for (id, conversation, config, defaultName, previous, knownPath) in jobs {
                guard let path = knownPath.flatMap({ FileManager.default.fileExists(atPath: $0.path) ? $0 : nil })
                        ?? ClaudeSessionFiles.transcript(configFolder: config, conversationId: conversation)
                else { missing.insert(id); continue }
                let saved = (try? path.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                results.append((id, conversation, path, previous.updated(from: path), defaultName, saved))
            }
            await self?.applyTitles(results, missing: missing, asked: Set(jobs.map(\.0)))
        }
    }

    /// Looks for the Claude extension in the Mac's Chrome-family browsers, in the background.
    private func refreshExtensionInstalls() {
        guard !readingExtensions else { return }
        readingExtensions = true
        let home = paths.home
        Task.detached(priority: .utility) { [weak self] in
            let found = ClaudeExtension.installs(home: home)
            await self?.applyExtensionInstalls(found)
        }
    }

    private func applyExtensionInstalls(_ found: [ClaudeExtension.Install]) {
        readingExtensions = false
        if claudeExtensionInstalls != found { claudeExtensionInstalls = found }
    }

    // MARK: Connected browsers

    /// Asks Claude Code which Chrome browsers are connected to the account: Claude in Chrome
    /// keeps that list with the account, so only Claude Code knows it. Lanes asks Claude in
    /// Chrome's tool server for it, which makes no model request: it takes a second or two, costs
    /// nothing, and works when the account is out of usage.
    func checkBrowsers(_ id: UUID) async {
        guard let account = account(id), let claude = claudePath, status(id).auth?.loggedIn == true,
              !status(id).checkingBrowsers else { return }
        statuses[id, default: AccountStatus()].checkingBrowsers = true
        // An empty folder of Lanes' own, so no project's settings, CLAUDE.md or hooks load.
        let folder = paths.appSupport.appendingPathComponent("browser-check", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let result = await ProcessRunner.run(claude, ClaudeCommands.chromeToolServer,
                                             environment: launchEnvironment(for: account).variables,
                                             currentDirectory: folder, timeout: 20,
                                             input: ConnectedBrowsers.requests,
                                             doneWhen: ConnectedBrowsers.answered)
        guard self.account(id) != nil else { return }
        var status = statuses[id] ?? AccountStatus()
        status.checkingBrowsers = false
        switch result {
        case .success(let output):
            switch ConnectedBrowsers.parse(output.stdout) {
            case .browsers(let list)?:
                status.browsers = list
                status.browsersError = nil
                status.browsersCheckedAt = Date()
            case .noList?:
                // Claude in Chrome answered without a list: no browser is connected.
                status.browsers = []
                status.browsersError = nil
                status.browsersCheckedAt = Date()
            case .failed(let message)?:
                status.browsersError = "Claude in Chrome said: " + String(TextSafety.clean(message).prefix(200))
            case nil:
                status.browsersError = output.timedOut ? "Claude Code didn't answer in time."
                    : "Claude Code didn't list the browsers. This version may have changed how; try Refresh."
            }
        case .failure(let error):
            status.browsersError = error.localizedDescription
        }
        statuses[id] = status
        log.info("Checked an account's connected browsers")
    }

    /// A conversation of the account shows its browsers: check once since Lanes opened.
    func browsersShown(_ id: UUID) {
        guard status(id).auth?.loggedIn == true, claudePath != nil, browsersCheckedOnce.insert(id).inserted else { return }
        Task { await checkBrowsers(id) }
    }

    /// The list was opened: check again unless the last check was moments ago.
    func browsersOpened(_ id: UUID) {
        if let checked = status(id).browsersCheckedAt, abs(Date().timeIntervalSince(checked)) < 15 { return }
        Task { await checkBrowsers(id) }
    }

    /// The Chrome profiles with the Claude extension, this account's first (the one Lanes opens
    /// its pages in, and any signed in to Chrome with its email), then everyone else's.
    func extensionProfiles(for accountId: UUID) -> (mine: [ClaudeExtension.Install], others: [ClaudeExtension.Install]) {
        guard let account = account(accountId) else { return ([], claudeExtensionInstalls) }
        return ClaudeExtension.split(claudeExtensionInstalls, browser: account.browser,
                                     email: status(accountId).auth?.email ?? account.email)
    }

    /// What the person told Lanes about one of the account's browsers.
    func browserLabel(_ deviceId: String, of accountId: UUID) -> BrowserLabel? {
        account(accountId)?.browserLabels[deviceId]
    }

    /// A browser's name: the person's, else the extension's.
    func browserName(_ browser: ConnectedBrowser, of accountId: UUID) -> String {
        browserLabel(browser.deviceId, of: accountId)?.name ?? browser.name
    }

    /// Names a connected browser in Lanes; an empty name goes back to the extension's.
    func renameBrowser(_ deviceId: String, of accountId: UUID, to name: String) {
        let clean = TextSafety.clean(name).trimmingCharacters(in: .whitespacesAndNewlines)
        changeBrowserLabel(deviceId, of: accountId) { $0.name = clean.isEmpty ? nil : String(clean.prefix(60)) }
    }

    /// Says which profile on this Mac a connected browser is (nil: none), and so that it's here.
    func setBrowserProfile(_ deviceId: String, of accountId: UUID, to profile: BrowserChoice?) {
        changeBrowserLabel(deviceId, of: accountId) {
            $0.profile = profile
            if profile != nil { $0.elsewhere = nil }
        }
    }

    /// Says a connected browser is on another computer (true), on this one (false), or goes
    /// back to what Claude Code says (nil).
    func setBrowserElsewhere(_ deviceId: String, of accountId: UUID, to elsewhere: Bool?) {
        changeBrowserLabel(deviceId, of: accountId) {
            $0.elsewhere = elsewhere
            if elsewhere == true { $0.profile = nil }
        }
    }

    private func changeBrowserLabel(_ deviceId: String, of accountId: UUID, _ change: (inout BrowserLabel) -> Void) {
        guard var account = account(accountId) else { return }
        var label = account.browserLabels[deviceId] ?? BrowserLabel()
        change(&label)
        account.browserLabels[deviceId] = label.isEmpty ? nil : label
        updateAccount(account)
    }

    /// Opens the profile on this Mac that a connected browser is.
    func showBrowser(_ deviceId: String, of accountId: UUID) {
        guard let profile = browserLabel(deviceId, of: accountId)?.profile else { return }
        Browsers.showProfile(profile)
    }

    private func applyTitles(_ results: [(UUID, String, URL, TranscriptTitles, String, Date?)], missing: Set<UUID>, asked: Set<UUID>) {
        readingTitles = false
        let gone = unsaved.subtracting(asked).union(missing.filter { terminals[$0]?.isRunning != true })
        if unsaved != gone { unsaved = gone }
        // Saved once: just after an update, a hundred names can be new.
        var renamed = false
        defer {
            if renamed { saveRecords() }
            if !holdOrder {
                let dates = Dictionary(records.map { ($0.id, lastActive($0)) }) { first, _ in first }
                if dates != orderDates { orderDates = dates }
            }
        }
        for (id, conversation, path, titles, defaultName, saved) in results {
            transcriptTitles[conversation] = titles
            transcriptPaths[conversation] = path
            // Set only when it moved, so the lists don't redraw every few seconds for nothing.
            if let saved, transcriptSaved[conversation] != saved { transcriptSaved[conversation] = saved }
            // Read before the record moved on to another conversation: not its name any more.
            guard let record = records.first(where: { $0.id == id }), record.conversationId == conversation else { continue }
            // The folder name an earlier Lanes passed as --name isn't Claude's name for it.
            // Until it has one, the first thing said is its name, also after Lanes was closed.
            let best = titles.best(ignoring: defaultName) ?? record.autoTitle ?? firstWords[id]
            // A chat that changed hands keeps the name it had.
            if record.isShared, record.autoTitle != nil { continue }
            if record.autoTitle != best { updateRecord(id, saves: false) { $0.autoTitle = best }; renamed = true }
        }
    }

    // MARK: Conversations

    /// A conversation's or terminal's name in the sidebar: the person's, else Claude Code's
    /// (live from its terminal title, or saved), else its folder's.
    func title(of id: UUID) -> String {
        let record = records.first { $0.id == id }
        // The conversation where the person talks to a project goes by the project's name.
        if let project = projectLed(by: id) { return project.name }
        // An agent can name a conversation after anything it read.
        if let custom = record?.customTitle, !custom.isEmpty { return Redaction.text(custom) }
        if let saved = record?.autoTitle, !saved.isEmpty { return Redaction.text(saved) }
        if let session = terminals[id] {
            if session.kind != .claude && record?.kind != .claude { return session.name }
            if let live = SessionTitle.fromTerminalTitle(session.title), live != record?.name { return live }
        }
        if let first = firstWords[id] { return first }
        // In a project the folder says nothing: every chat has the same one.
        if record?.kind == .claude, project(record?.project) != nil { return "New chat" }
        return record?.name ?? terminals[id]?.name ?? "Session"
    }

    /// The first thing said in a conversation is its name until its agent has a better one.
    func remember(_ message: String, asFirstOf id: UUID) {
        guard firstWords[id] == nil, let record = record(id), record.kind == .claude, record.customTitle == nil, record.autoTitle == nil, !Self.isCommand(message),
              ProjectReport.read(message) == nil, let title = MakerTitle.from(MessageFiles.split(message).text) else { return }
        firstWords[id] = title
    }

    /// When a conversation or terminal was last active: the later of Claude Code's last save of
    /// the conversation and Lanes' last start of it.
    func lastActive(_ record: SessionRecord) -> Date {
        guard record.maker == .claude, record.hasConversation, let saved = transcriptSaved[record.conversationId] else { return record.lastStartedAt }
        return max(saved, record.lastStartedAt)
    }

    /// The account's conversations and terminals, most recently active first: the one order every list uses.
    func ordered(_ accountId: UUID) -> [SessionRecord] {
        records.filter { $0.accountId == accountId }.sorted {
            (orderDates[$0.id] ?? $0.lastStartedAt, $0.createdAt) > (orderDates[$1.id] ?? $1.lastStartedAt, $1.createdAt)
        }
    }

    /// Nothing was ever said in it, so there's nothing to resume.
    func isEmpty(_ record: SessionRecord) -> Bool {
        record.kind == .claude && !record.isShared && record.hasConversation && record.autoTitle == nil && record.branchOf == nil && unsaved.contains(record.id)
            && terminals[record.id]?.isRunning != true
    }

    /// Claude Code had this conversation and has deleted its file (after 30 days, unless told otherwise).
    func lostFile(_ record: SessionRecord) -> Bool {
        record.kind == .claude && !record.isShared && record.autoTitle != nil && unsaved.contains(record.id) && terminals[record.id] == nil
    }

    /// Takes the account's empty conversations off the list.
    func forgetEmpty(_ accountId: UUID) {
        // One with something written in its box, waiting to be sent, stays.
        for record in records where record.accountId == accountId && isEmpty(record) && !drafts.has(record.id) { forget(record.id) }
    }

    /// Renames a conversation in Lanes; an empty name goes back to Claude Code's.
    func rename(_ id: UUID, to title: String) {
        let clean = TextSafety.clean(title).trimmingCharacters(in: .whitespacesAndNewlines)
        if let project = projectLed(by: id) {
            if !clean.isEmpty { updateProject(project.id) { $0.name = String(clean.prefix(120)) } }
            return
        }
        updateRecord(id) { $0.customTitle = clean.isEmpty ? nil : String(clean.prefix(120)) }
    }

    func activity(of id: UUID) -> ConversationActivity {
        if crew.handing.contains(id) || isMakingCopy(id) { return .working }
        if maker(of: id) != .claude {
            // It's looked for first, or its conversation is read once more: the words are on their way.
            guard let session = crew.sessions[id], session.isOpen else { return crew.opening.contains(id) && chats[id]?.outbox.isEmpty == false ? .working : .stopped }
            if session.needsSignIn { return .needsYou("Needs sign-in") }
            if let asked = session.asked.first { return .needsYou(asked.kind == .choice ? "Has a question" : "Needs permission") }
            if session.state == .working || (session.state == .starting && chats[id]?.outbox.isEmpty == false) { return .working }
            return unseen.contains(id) ? .unseen : .idle
        }
        guard let session = terminals[id], session.isRunning else { return .stopped }
        if session.kind == .claude || claudeInside.contains(id) {
            switch session.programStatus?.state {
            case "working": return .working
            case "blocked":
                switch session.programStatus?.kind {
                case "permission": return .needsYou("Needs permission")
                case "question": return .needsYou("Has a question")
                case "auth": return .needsYou("Needs sign-in")
                default: return .needsYou("Waiting for you")
                }
            default: break
            }
        }
        return unseen.contains(id) ? .unseen : .idle
    }

    /// It finished while nobody was looking.
    func markFinished(_ id: UUID) { unseen.insert(id) }

    /// Since when it waits for the person; nil when it doesn't any more.
    func markWaiting(_ id: UUID, since: Date?) { if since == nil || waitingSince[id] == nil { waitingSince[id] = since } }

    func setOutcome(_ id: UUID, _ words: String?) { outcomes[id] = words }

    /// How long it was at it, once it's done.
    @discardableResult
    func worked(_ id: UUID, _ state: String) -> TimeInterval? {
        if state == "working" { outcomes[id] = nil }
        return workTimes[id, default: WorkTime()].update(state)
    }

    /// Debug pictures only: shows a conversation as finished and not opened yet.
    func debugMarkUnseen(_ id: UUID) { unseen.insert(id) }

    /// The open conversations have been seen (when Lanes is in front), and so has one in
    /// its own window when that's the window in front.
    func markSeen() {
        guard NSApp.isActive else { return }
        if settingsPart == nil { unseen.subtract(selectedSessions + chatsInPanes) }
        unseen.subtract(terminals.values.filter { $0.terminal.window?.isKeyWindow == true }.map(\.id) + poppedOut.filter(isInFront))
    }

    private func notify(_ session: TerminalSession, body: String) {
        let accountName = account(session.accountId).map(displayName) ?? "Claude"
        Notifier.shared.notify(title: accountName, body: body, session: session.id, sound: preferences.notifySound)
    }

    /// Work shorter than this ends without a notification: you've hardly looked away.
    @ObservationIgnored var worthSaying: TimeInterval = 20

    /// Says what Claude finished, unless you're looking at it. A moment later, because it may go
    /// straight on with something else it was sent.
    private func notifyFinished(_ session: TerminalSession) {
        guard preferences.notifyFinished, !endsTogether(session.id) else { return }
        Task { [weak self, weak session] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard let self, let session, session.programStatus?.state == "done", !isFrontmost(session.id) else { return }
            notify(session, body: "\(title(of: session.id)) finished." + (outcome(session.id).map { "\n" + $0 } ?? ""))
        }
    }

    /// A click on a notification: that conversation, in its own window if it has one.
    private func openFromNotification(_ id: UUID) {
        guard terminals[id] != nil || records.contains(where: { $0.id == id }) else { return }
        if poppedOut.contains(id), let window = terminals[id]?.terminal.window ?? chats[id]?.window {
            window.makeKeyAndOrderFront(nil)
        } else {
            openMainWindow?()
            // All at one task are done: their results, rather than one of them.
            if let run = together.run(of: id), run.seats.count > 1, isSettled(run) { compare(run.id) } else { show(id) }
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Brings the main window up, even when it's closed (SwiftUI's `openWindow`, set by the menu bar item).
    @ObservationIgnored var openMainWindow: (() -> Void)?
    /// Opens a conversation's own window, the same way.
    @ObservationIgnored var openSessionWindow: ((UUID) -> Void)?

    /// Open in the main window, or in its own window while that's the window in front.
    func isFrontmost(_ id: UUID) -> Bool {
        guard NSApp.isActive else { return false }
        // Settings covers the main window.
        if settingsPart != nil, !poppedOut.contains(id) { return false }
        return selectedSessions.contains(id) || chatsInPanes.contains(id) || isInFront(id)
    }

    /// Starts a fresh conversation for a saved session (when resuming isn't possible).
    func startFresh(_ id: UUID) {
        guard let record = records.first(where: { $0.id == id }), record.kind == .claude, !record.isShared,
              terminals[id]?.isRunning != true else { return }
        // It couldn't begin anywhere, and would lose the conversation it has.
        if let gone = copyGone(id) { banner = gone; return }
        let conversation = UUID()
        updateRecord(id) {
            $0.conversationId = conversation.uuidString.lowercased()
            $0.remoteSessionId = nil
            $0.autoTitle = nil
            $0.branchOf = nil
        }
        terminals[id] = nil
        // A fresh conversation, not the old one in Claude Code's background service.
        movedToBackground[id] = nil
        if let updated = records.first(where: { $0.id == record.id }) {
            _ = launch(updated, start: .new(conversationId: conversation))
        }
    }

    // MARK: Sign-in and account shells

    @discardableResult
    func signIn(_ accountId: UUID) -> TerminalSession? {
        guard let account = account(accountId), let claude = claudePath else { return nil }
        if let existing = terminals.values.first(where: { $0.kind == .signIn && $0.accountId == accountId && $0.isRunning }) {
            return existing
        }
        let session = TerminalSession(kind: .signIn, accountId: accountId, name: "Sign in", folder: paths.home,
                                      preferences: preferences)
        wire(session)
        terminals[session.id] = session
        session.start(executable: claude, arguments: ClaudeCommands.login(email: account.email),
                      environment: launchEnvironment(for: account).envp)
        return session
    }

    /// Signs the account out, unless a session Lanes didn't start is running in it (that
    /// session would be signed out too).
    func signOut(_ accountId: UUID) async {
        guard !paths.isPreview else { banner = Self.previewLeavesAlone; return }
        guard let account = account(accountId), let claude = claudePath else { return }
        await refreshSessions(accountId)
        if let blocker = outsideSessionBlocker(accountId) {
            banner = blocker
            return
        }
        // Lanes' own sessions end first, so none is left running signed out.
        await stopAndWait(terminals.values.filter { $0.accountId == accountId && $0.kind == .claude })
        await refreshSessions(accountId)
        if let blocker = outsideSessionBlocker(accountId) {
            banner = blocker
            return
        }
        let result = await ProcessRunner.run(claude, ClaudeCommands.logout,
                                             environment: launchEnvironment(for: account).variables, timeout: 30)
        if case .success(let output) = result, output.exitCode == 0 {} else {
            banner = "Claude Code couldn't sign \(displayName(account)) out. Try again, or run `claude auth logout` in the account's terminal."
        }
        await refreshAuth(accountId)
    }

    func dismissSignIn(_ id: UUID) {
        if let session = terminals[id], session.kind == .signIn {
            session.stop()
            terminals[id] = nil
        }
    }

    /// The person's login shell, as Terminal starts it.
    private var loginShell: String {
        ProcessInfo.processInfo.environment["SHELL"].flatMap { $0.isEmpty ? nil : $0 } ?? "/bin/zsh"
    }

    /// The warning a shell for the account shows when the person's start-up files bring back a
    /// sign-in variable that Lanes left out.
    private func shellNotices(for account: Account) -> [String] {
        let returning = shellSignInVariables().filter { !account.allowedVariables.contains($0) }
        guard !returning.isEmpty else { return [] }
        return ["Your shell's start-up files set \(returning.joined(separator: ", ")), so it's back in this terminal, and Claude Code here may use it."]
    }

    /// Opens one of Lanes' own shells for the account, in the home folder (not saved). With
    /// `command`, the shell runs it first, then stays open.
    @discardableResult
    func openShell(_ accountId: UUID, command: String? = nil, title: String? = nil) -> TerminalSession? {
        guard let account = account(accountId) else { return nil }
        let shell = loginShell
        let count = terminals.values.filter { $0.kind == .shell && $0.accountId == accountId }.count
        let session = TerminalSession(kind: .shell, accountId: accountId,
                                      name: title ?? (count == 0 ? "Terminal" : "Terminal \(count + 1)"),
                                      folder: paths.home, preferences: preferences)
        session.notices = shellNotices(for: account)
        wire(session)
        terminals[session.id] = session
        var arguments = ["-l"]
        if let command {
            // Run the command, then hand over to an ordinary shell in the same terminal.
            arguments = ["-l", "-c", command + "; exec " + Helpers.shellQuote(shell) + " -l"]
        }
        session.start(executable: shell, arguments: arguments, environment: launchEnvironment(for: account).envp)
        show(session.id)
        return session
    }

    /// Runs `claude doctor` for the account in its own terminal: Claude Code's own checkup,
    /// including whether Remote Control can work for this account.
    func runCheckup(_ accountId: UUID) {
        guard let claude = claudePath else { return }
        openShell(accountId, command: Helpers.shellQuote(claude) + " doctor", title: "Checkup")
    }

    /// Not an account: used for the Claude Code installer's terminal.
    static let noAccount = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!

    /// Runs Anthropic's installer (or `claude update`) in a visible Lanes terminal,
    /// then looks for Claude Code again.
    func runInstaller(update: Bool) {
        let probe = Account(id: Self.noAccount, name: "Installer", color: .graphite, folder: .standard)
        let command: String
        switch claude {
        case .found(let install) where update, .tooOld(let install) where update:
            command = Helpers.shellQuote(install.path) + " update"
        default:
            command = ClaudeLocator.installCommand
        }
        let session = TerminalSession(kind: .shell, accountId: Self.noAccount,
                                      name: update ? "Update Claude Code" : "Install Claude Code",
                                      folder: paths.home, preferences: preferences)
        session.onExit = { [weak self] _, _ in
            Task { await self?.locateClaude() }
        }
        terminals[session.id] = session
        let script = command + "; echo; echo 'Finished. Lanes is looking for Claude Code again; you can close this tab.'"
        session.start(executable: "/bin/zsh", arguments: ["-l", "-c", script],
                      environment: launchEnvironment(for: probe).envp)
        show(session.id)
    }

    enum MakerTask { case install, signIn, signOut, update }

    /// Runs a maker's own command where the person can see it: its installer, its sign-in (finished in their
    /// browser) or its update. Lanes looks again once it's done, and goes back to where the person was.
    func runMaker(_ maker: Maker, _ task: MakerTask) {
        guard let lane = maker.lane else { return }
        let program = crew.status(maker).program.map { Helpers.shellQuote($0.path) } ?? maker.command
        let (name, command) = switch task {
        case .install: ("Install \(maker.program)", maker.installCommand)
        case .signIn: ("Sign in to \(maker.program)", program + " login")
        case .signOut: ("Sign out of \(maker.program)", program + " logout")
        case .update: ("Update \(maker.program)", program + " update")
        }
        let session = TerminalSession(kind: .shell, accountId: lane, name: name, folder: paths.home, preferences: preferences, signsIn: task == .signIn)
        let (open, page, settings) = (selectedSessions, page, settingsPart)
        session.onExit = { [weak self] session, _ in
            Task {
                guard let self else { return }
                await self.makerChanged(maker)
                // It did what it was for, and nobody has gone anywhere else since. Otherwise what it said stays there to read.
                guard self.didWork(task, maker), self.selectedSessions == [session.id], self.settingsPart == nil else { return }
                self.closeTab(session.id)
                (self.selectedSessions, self.page) = (open.filter { self.record($0) != nil || self.terminals[$0] != nil }, page)
                if settings != nil || task == .install { self.openSettings(maker: maker) }
            }
        }
        // The page to sign in on, when it didn't open by itself.
        session.onOpenLink = { _, link in Browsers.openClickedLink(link, with: .systemDefault) }
        terminals[session.id] = session
        session.start(executable: "/bin/zsh", arguments: ["-l", "-c", command + "; echo; echo 'Finished. You can close this tab.'"], environment: makerEnvironment.map { "\($0.key)=\($0.value)" }.sorted())
        show(session.id)
    }

    // MARK: What the window shows

    /// Opens one conversation or terminal, filling the window.
    func show(_ id: UUID) {
        selectedSessions = [id]
        settingsPart = nil
        markSeen()
        // Asleep: the chat shows it all and wakes it when you write; a terminal has to be running.
        if let record = records.first(where: { $0.id == id }), record.asleep, !showsChat(id), !openElsewhere(record) { resume(record) }
    }

    /// One that just started. Already on screen, beside others or in a window of its own, it stays
    /// where it is: writing to one of several must not close the others.
    func showStarted(_ id: UUID) {
        if leadDesk.startedQuietly(id) { return }
        if selectedSessions.contains(id) || chatsInPanes.contains(id) || poppedOut.contains(id) { markSeen() } else { show(id) }
    }

    /// Adds a conversation beside the open ones (up to eight).
    func showBeside(_ id: UUID) {
        settingsPart = nil
        guard !selectedSessions.contains(id) else { return }
        selectedSessions.append(id)
        if selectedSessions.count > Self.maxPanes { selectedSessions.removeFirst(selectedSessions.count - Self.maxPanes) }
        markSeen()
    }

    /// The sidebar's selection: keeps the open ones in place and adds new ones after them.
    func selectSessions(_ ids: Set<UUID>, sidebarOrder: [UUID]) {
        var kept = selectedSessions.filter { ids.contains($0) }
        kept += sidebarOrder.filter { ids.contains($0) && !kept.contains($0) }
        if kept.count > Self.maxPanes { kept = Array(kept.suffix(Self.maxPanes)) }
        selectedSessions = kept
        markSeen()
    }

    /// Opens up to eight running conversations side by side.
    func showRunningSideBySide() {
        let running = records.filter { isRunning($0.id) }
            .sorted { $0.lastStartedAt > $1.lastStartedAt }.map(\.id)
        selectedSessions = Array(running.prefix(Self.maxPanes))
        markSeen()
    }

    func openSettings(_ part: SettingsPart? = nil) {
        openMainWindow?()
        if part != nil { settingsAccount = nil }
        settingsPart = part ?? settingsPart ?? .general
    }

    /// The other makers' agents.
    func openSettings(maker: Maker) {
        openSettings(.agents)
        settingsGoTo = .use(maker)
    }

    /// One account's own settings.
    func openSettings(account id: UUID) {
        openMainWindow?()
        settingsAccount = id
        settingsPart = .accounts
    }

    func openPage(_ page: Page) {
        self.page = page
        selectedSessions = []
        settingsPart = nil
    }

    /// The folder the account's most recent conversation used (terminals aside: this is where
    /// the sidebar's + starts Claude).
    func lastFolder(of accountId: UUID) -> URL? {
        records.filter { $0.accountId == accountId && $0.kind == .claude && !isProjectsOwn($0.folder) }.max { $0.lastStartedAt < $1.lastStartedAt }
            // One that worked in its own copy: the next begins in the project, not in there.
            .map { URL(fileURLWithPath: projectFolder($0.folder), isDirectory: true) }
    }

    /// The account last used in a folder (by a conversation or a terminal), so a folder opens
    /// with its usual account.
    func lastAccount(for folder: URL) -> UUID? {
        let path = EntryLinker.canonicalPath(folder)
        return records.filter { EntryLinker.canonicalPath(URL(fileURLWithPath: projectFolder($0.folder))) == path && account($0.accountId) != nil }
            .max { $0.lastStartedAt < $1.lastStartedAt }?.accountId
    }

    /// One click from the sidebar: a new session for the account in its last folder (that
    /// folder must still exist), else the New Session page for it; signed out: its page.
    func quickStart(accountId: UUID) {
        guard status(accountId).auth?.loggedIn == true else { openPage(.account(accountId)); return }
        var isDir: ObjCBool = false
        if let folder = lastFolder(of: accountId),
           FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDir), isDir.boolValue {
            startSession(accountId: accountId, folder: folder)
        } else {
            openNewSession(accountId: accountId)
        }
    }

    /// How many live conversations already work in a folder, whoever's: they can overwrite each other's work.
    func liveConversations(in folder: URL) -> Int {
        let path = EntryLinker.canonicalPath(folder)
        return terminals.values.filter { $0.kind == .claude && $0.isRunning && reports[$0.id]?.worktree == nil && ownCopy(of: $0.id) == nil
            && EntryLinker.canonicalPath($0.folder) == path }.count + crew.open.filter { EntryLinker.canonicalPath($0.folder) == path }.count
    }

    /// Recent folders that still exist, newest first, each with the account last used there.
    func recentFolders(for kind: SessionRecord.Kind, limit: Int) -> [(folder: URL, account: Account)] {
        var seen = Set<String>()
        var found: [(URL, Account)] = []
        // A folder Lanes keeps for a project isn't one to start anything else in.
        for record in records.sorted(by: { lastActive($0) > lastActive($1) }) where found.count < limit && !isProjectsOwn(record.folder) {
            // Where another maker's agent worked, with the account a folder's own conversations use, or the first there is.
            let used = account(record.accountId) ?? (record.hasClaude ? nil : lastAccount(for: URL(fileURLWithPath: record.folder)).flatMap(account) ?? signedInAccounts.first ?? accounts.first)
            // An agent's own copy counts as its project.
            let folder = projectFolder(record.folder)
            guard let account = used, kind == .terminal || status(account.id).auth?.loggedIn == true,
                  !seen.contains(folder), FileManager.default.fileExists(atPath: folder) else { continue }
            seen.insert(folder)
            found.append((URL(fileURLWithPath: folder, isDirectory: true), account))
        }
        return found
    }

    /// Opens the New Session page, starting with this account (and kind of start), set to start
    /// Claude or a terminal.
    func openNewSession(accountId: UUID? = nil, earlier: Bool = false, kind: SessionRecord.Kind = .claude) {
        newSessionPreset = (accountId, earlier && kind == .claude, kind)
        newSessionRequest += 1
        openPage(.newSession)
    }

    /// Closes a pane. A Claude session or a terminal keeps running; one of Lanes' own shells is ended.
    func closeTab(_ id: UUID) {
        if let session = terminals[id], session.kind == .shell {
            if session.isRunning { session.stop() }
            terminals[id] = nil
        }
        selectedSessions.removeAll { $0 == id }
    }

    /// The pane ⌘W means: the one in use, when several share the main window.
    func paneToClose(in window: NSWindow?) -> UUID? {
        guard selectedSessions.count > 1, window?.identifier?.rawValue.hasPrefix("main") == true, window?.attachedSheet == nil else { return nil }
        return focusedSession.flatMap { selectedSessions.contains($0) ? $0 : nil }
    }

    func openRemote(_ id: UUID) {
        guard let accountId = terminals[id]?.accountId ?? records.first(where: { $0.id == id })?.accountId,
              let account = account(accountId) else { return }
        let remote = terminals[id]?.remoteSessionId ?? records.first(where: { $0.id == id })?.remoteSessionId
        openOnClaude(ClaudeSessionFiles.remoteURL(sessionId: remote), accountId: account.id)
    }

    /// The first claude.ai link for an account without its own Chrome profile asks whether to give
    /// it one (so each account has its own Chrome window and sign-in); otherwise it just opens.
    struct ProfilePrompt: Identifiable {
        let id = UUID()
        let accountId: UUID
        let url: URL
    }
    var profilePrompt: ProfilePrompt?

    func openOnClaude(_ url: URL, accountId: UUID) {
        guard let account = account(accountId) else { return }
        let hasOwnProfile = account.browser.bundleIdentifier == Self.chromeBundleId
            && account.browser.profileDirectory?.hasPrefix("Lanes ") == true
        if chromeInstalled, !hasOwnProfile, !UserDefaults.standard.bool(forKey: Self.keepBrowserKey(accountId)) {
            profilePrompt = ProfilePrompt(accountId: accountId, url: url)
        } else {
            Browsers.open(url, with: account.browser)
        }
    }

    /// "Keep using this browser": don't ask again for this account.
    func keepBrowser(_ accountId: UUID, opening url: URL) {
        UserDefaults.standard.set(true, forKey: Self.keepBrowserKey(accountId))
        if let account = account(accountId) { Browsers.open(url, with: account.browser) }
    }

    private static func keepBrowserKey(_ id: UUID) -> String { "keepBrowser.\(id.uuidString)" }

    static let chromeBundleId = "com.google.Chrome"

    var chromeInstalled: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.chromeBundleId) != nil
    }

    /// Gives the account its own Chrome profile: separate cookies, its own window, and
    /// (with the Claude extension signed in there) its own Claude in Chrome. Chrome creates the
    /// profile the first time it's opened, here on claude.ai so the person can sign in.
    func createChromeProfile(_ accountId: UUID, opening url: URL = URL(string: "https://claude.ai/login")!) {
        guard var account = account(accountId) else { return }
        let name = account.displayName(signedInEmail: statuses[account.id]?.auth?.email)
        guard let choice = newChromeProfile(named: name.components(separatedBy: "@").first ?? account.name) else { return }
        account.browser = choice
        updateAccount(account)
        Browsers.open(url, with: account.browser)
    }

    /// A Chrome profile folder no profile and no account uses yet ("Lanes <name>"). Chrome
    /// creates the profile the first time Lanes opens a link in it.
    func newChromeProfile(named name: String) -> BrowserChoice? {
        guard chromeInstalled else { return nil }
        let base = "Lanes " + Account.folderSlug(for: name)
        let taken = Set(ChromiumProfiles.profiles(bundleIdentifier: Self.chromeBundleId, home: paths.home).map(\.directory))
            .union(state.accounts.compactMap(\.browser.profileDirectory))
        var directory = base
        var n = 2
        while taken.contains(directory) { directory = "\(base) \(n)"; n += 1 }
        return BrowserChoice(bundleIdentifier: Self.chromeBundleId, profileDirectory: directory,
                             displayName: "Chrome (\(directory))")
    }

    /// The other accounts whose links open in the same browser (and profile). There they share
    /// one claude.ai sign-in, so a sign-in can authorize the wrong account.
    func accountsSharingBrowser(_ choice: BrowserChoice, except accountId: UUID?) -> [Account] {
        state.accounts.filter { other in
            other.id != accountId && other.browser.bundleIdentifier == choice.bundleIdentifier
                && other.browser.profileDirectory == choice.profileDirectory
        }
    }

    func openClaudeCode(_ accountId: UUID) {
        openOnClaude(URL(string: "https://claude.ai/code")!, accountId: accountId)
    }

    func openUsageSettings(_ accountId: UUID) {
        openOnClaude(URL(string: "https://claude.ai/settings/usage")!, accountId: accountId)
    }

    // MARK: Quitting

    var runningClaudeSessions: [TerminalSession] {
        terminals.values.filter { $0.kind == .claude && $0.isRunning }
    }

    /// The person's terminals that are running (Lanes' own shells aside).
    var runningTerminals: [TerminalSession] {
        terminals.values.filter { $0.kind == .terminal && $0.isRunning }
    }

    /// Hangs up every session; Claude Code saves each conversation. The records stay
    /// marked running, so Lanes offers to resume them (and open the terminals again) next time.
    func prepareToQuit(stopKept: Bool = false) {
        // Asked again while the sessions are ending: those that have ended by now stay marked running.
        guard !isQuitting else { return }
        isQuitting = true
        leadDesk.close()
        loopTask?.cancel()
        foregroundTask?.cancel()
        // A list of earlier conversations still open, with nothing picked: nothing to resume next time.
        for record in records where nothingPicked(record) { removeSessionFiles(record.id) }
        records.removeAll { nothingPicked($0) }
        // Offered for resuming next time: what's running right now, and what was still being offered.
        let offered = Set(resumable.map(\.id))
        for index in records.indices {
            records[index].running = isRunning(records[index].id) || offered.contains(records[index].id)
            // Finished, and not looked at yet: it still says so next time.
            if unseen.contains(records[index].id) { records[index].unread = true }
        }
        for session in terminals.values where session.isRunning { session.hangUp(evenKept: stopKept) }
        for session in crew.open { Task { await session.close() } }
        // What a chat was to begin with, while its copy was still being made.
        for id in together.making { chats[id]?.takeBackAll() }
        saveRecords()
        drafts.save()
    }

    /// Words that Claude Code had when it ended, on their way back to the box.
    @ObservationIgnored var takingBack: [UUID: Task<Void, Never>] = [:]

    /// Waits until every program has really ended (Claude Code saves as it goes), up to `limit` seconds,
    /// then removes the sessions' MCP files.
    func finishQuitting(limit: TimeInterval) async {
        let end = Date().addingTimeInterval(limit)
        while terminals.values.contains(where: \.isRunning) || !crew.open.isEmpty, Date() < end {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        for one in takingBack.values { await one.value }
        for chat in crew.chats.values { chat.save() }
        for id in chats.keys where terminals[id].map({ !$0.isRunning && !$0.isKept }) ?? true { await takeBackUnheard(id) }
        // A message that was on its way has gone or come back by now.
        drafts.save()
        for session in terminals.values where !session.isRunning && !session.isKept && movedToBackground[session.id] == nil {
            try? FileManager.default.removeItem(at: SharingCoordinator.mcpFile(paths: paths, sessionKey: session.id.uuidString))
        }
    }

    // MARK: Every conversation

    /// Reads what Claude Code has saved for each account, in the background.
    func readHistory() {
        guard !readingHistory else { return }
        readingHistory = true
        historyCheckedAt = Date()
        let jobs = accounts.map { ($0.id, $0.folder.url(home: paths.home), history[$0.id] ?? ConversationHistory()) }
        Task.detached(priority: .utility) { [weak self] in
            let results = jobs.map { ($0.0, $0.2.updated(configFolder: $0.1)) }
            await self?.apply(history: results)
        }
    }

    private func apply(history results: [(UUID, ConversationHistory)]) {
        readingHistory = false
        for (id, found) in results where account(id) != nil && history[id] != found { history[id] = found }
        updateSearch()
    }

    /// The account's saved conversations that aren't in Lanes' own list yet, newest first.
    func earlier(_ accountId: UUID) -> [ConversationHistory.Entry] {
        let known = Set(records.lazy.filter { $0.accountId == accountId }.map(\.conversationId))
        return (history[accountId]?.newestFirst ?? []).filter { !known.contains($0.id) }
    }

    func earlierCount(_ accountId: UUID) -> Int {
        if let maker = Maker(lane: accountId) { return earlier(of: maker).count }
        guard let saved = history[accountId]?.entries else { return 0 }
        return saved.count - records.lazy.filter { $0.accountId == accountId && saved[$0.conversationId] != nil }.count
    }

    /// Puts a saved conversation in Lanes' list and shows it. Nothing starts until you write to it
    /// (or open its terminal).
    func openEarlier(_ entry: ConversationHistory.Entry, accountId: UUID) {
        if let known = records.first(where: { $0.accountId == accountId && $0.conversationId == entry.id }) { show(known.id); return }
        var record = SessionRecord(accountId: accountId, name: ClaudeCommands.cleanSessionName(URL(fileURLWithPath: entry.folder).folderName),
                                   folder: entry.folder, conversationId: entry.id, remoteControl: startsRemote(accountId),
                                   browserControl: account(accountId)?.browserControl ?? false, createdAt: entry.lastUsed, lastStartedAt: entry.lastUsed, running: false)
        record.autoTitle = entry.title
        records.append(record)
        saveRecords()
        show(record.id)
    }

    /// Days until Claude Code deletes a stopped conversation, when that's soon.
    func daysLeft(_ record: SessionRecord) -> Int? {
        guard record.kind == .claude, !record.isShared, terminals[record.id]?.isRunning != true, let saved = transcriptSaved[record.conversationId],
              let account = account(record.accountId) else { return nil }
        let days = Retention.daysLeft(lastUsed: saved, keepDays: keepDays(account))
        return days <= 7 ? days : nil
    }

    /// Read from the account's settings file at most once a minute: every row of the sidebar asks.
    private func keepDays(_ account: Account) -> Int {
        if let known = ownKeepDays[account.id], Date().timeIntervalSince(known.at) < 60 { return known.days ?? preferences.keepDays }
        let days = Retention.ownSetting(accountFolder: account.folder.url(home: paths.home))
        ownKeepDays[account.id] = (Date(), days)
        return days ?? preferences.keepDays
    }
    @ObservationIgnored private var ownKeepDays: [UUID: (at: Date, days: Int?)] = [:]

    // MARK: Sleep

    /// Ends the programs of conversations that have been quiet for long enough. Each keeps its place;
    /// writing to it, or opening its terminal, continues it.
    private func sleepQuietConversations() {
        let candidates = records.compactMap { record -> Sleep.Candidate? in
            guard record.kind == .claude, let session = terminals[record.id], session.kind == .claude, session.runState == .running else { return nil }
            let onScreen = selectedSessions.contains(record.id) || poppedOut.contains(record.id) || chatsInPanes.contains(record.id)
            return Sleep.Candidate(id: record.id, quiet: isQuiet(record.id) && session.wasReady && chats[record.id]?.hasWaiting != true,
                                   held: record.keepAwake || onScreen || leadsWork(record), saved: transcriptSaved[record.conversationId] != nil,
                                   hasBackgroundWork: session.pid.map(ForegroundProgram.hasShellChild) ?? true, lastActive: lastActive(record))
        }
        for id in Sleep.due(candidates, afterHours: preferences.sleepAfterHours) { sleep(id) }
    }

    func sleep(_ id: UUID) {
        guard let session = terminals[id], session.kind == .claude, session.isRunning else { return }
        updateRecord(id) { $0.asleep = true }
        session.stop()
        log.info("Put a quiet conversation to sleep")
    }

    /// "Keep Running": this one never goes to sleep by itself.
    func setKeepAwake(_ id: UUID, _ value: Bool) { updateRecord(id) { $0.keepAwake = value } }

    /// Kept at the top of the sidebar, whichever account it's in.
    func setPinned(_ id: UUID, _ value: Bool) { updateRecord(id) { $0.pinned = value } }

    /// Marked to come back to, until it's opened again.
    func setUnread(_ id: UUID, _ value: Bool) {
        if !value { unseen.remove(id) }
        if records.contains(where: { $0.id == id && $0.unread != value }) { updateRecord(id) { $0.unread = value } }
    }

    /// Whether claude.ai and the Claude app can use the conversation, from its next start.
    func setRemoteControl(_ id: UUID, _ value: Bool) { updateRecord(id) { $0.remoteControl = value } }

    // MARK: What needs you

    /// Every conversation waiting for the person, across accounts, the longest wait first.
    var waiting: [SessionRecord] {
        records.filter { activity(of: $0.id).needsYou }.sorted { (waitingSince[$0.id] ?? .now) < (waitingSince[$1.id] ?? .now) }
    }

    /// What Claude Code says it's waiting for, when it says.
    func waitingFor(_ id: UUID) -> String? {
        // A command says it all; the figures a tool would get say nothing without its name.
        if let asked = crew.sessions[id]?.asked.first { return Redaction.text(String(((asked.kind == .access ? nil : asked.detail) ?? asked.parts.first?.text ?? asked.title).prefix(200))) }
        guard let message = terminals[id]?.programStatus?.message, !message.isEmpty else { return nil }
        return Redaction.text(String(StatusWords.asks(message).prefix(200)))
    }

    /// What Claude last said it did there, in a line.
    func outcome(_ id: UUID) -> String? { outcomes[id].map { Redaction.text(String(StatusWords.sentence($0).prefix(200))) } }

    /// The next conversation that's waiting, after the one open now; else the next one that finished unseen.
    func openNextWaiting() {
        let list = waiting.map(\.id) + records.filter { unseen.contains($0.id) }.map(\.id)
        guard !list.isEmpty else { return }
        let next = (chatsInPanes.first ?? selectedSessions.first).flatMap { list.firstIndex(of: $0) }.map { list[($0 + 1) % list.count] } ?? list[0]
        openMainWindow?()
        openInPlace(next)
    }

    // MARK: Find and text size

    /// The conversation the menus act on: the one with the cursor, else the first one open.
    var focusedSession: UUID? {
        if let terminal = focusedTerminal, let id = terminals.values.first(where: { $0.terminal === terminal })?.id { return id }
        if let window = NSApp.keyWindow, let id = poppedOut.first(where: { chats[$0]?.window === window }) { return id }
        return (selectedSessions + chatsInPanes).first { chats[$0]?.hasCursor == true } ?? selectedSessions.first { $0 == focusedPane } ?? selectedSessions.first
    }

    /// The terminal the menus act on: the one being typed in, else the only one open.
    var focusedTerminal: LanesTerminalView? {
        if let view = NSApp.keyWindow?.firstResponder as? NSView {
            var next: NSView? = view
            while let current = next {
                if let terminal = current as? LanesTerminalView { return terminal }
                next = current.superview
            }
        }
        return selectedSessions.count == 1 ? selectedSessions.first.flatMap { terminals[$0]?.terminal } : nil
    }

    /// Puts the cursor in one of the open panes. With one pane, the numbers go through the running
    /// conversations instead, in the sidebar's order.
    func focusPane(_ index: Int) {
        if selectedSessions.count > 1 {
            guard selectedSessions.indices.contains(index) else { return }
            settingsPart = nil
            let id = selectedSessions[index]
            if showsChat(id) { chat(id).focusRequests += 1 } else if let terminal = terminals[id]?.terminal { terminal.window?.makeFirstResponder(terminal) }
        } else {
            let running = sidebarOrder.filter { isRunning($0) && terminals[$0]?.kind != .shell }
            if running.indices.contains(index) { show(running[index]) }
        }
    }

    /// Bigger or smaller text where the person is: in the chats, or in the terminals. nil: the usual size.
    func zoom(by step: Double?) {
        let usual = Preferences()
        let inChat = focusedSession.map { showsChat($0) && chats[$0]?.terminalShown != true } ?? preferences.openAsChat
        updatePreferences {
            if inChat {
                let sizes = Preferences.chatFontSizes
                $0.chatFontSize = step.map { [now = $0.chatFontSize] step in min(sizes.upperBound, max(sizes.lowerBound, now + step)) } ?? usual.chatFontSize
            } else {
                $0.terminalFontSize = step.map { [now = $0.terminalFontSize] step in min(24, max(9, now + step)) } ?? usual.terminalFontSize
            }
        }
    }
}
