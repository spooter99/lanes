import AppKit
import LanesCore

/// How an account's connections are doing.
struct ConnectionCheck: Equatable {
    var running = false
    /// What Claude Code said, by the folder it was asked in and the connection's name.
    var states: [String: [String: ClaudeConnection.State]] = [:]
    /// The folder that says how the account's own are doing.
    var main = ""
    var at: Date?
    var problem: String?

    func state(of connection: ClaudeConnection) -> ClaudeConnection.State? {
        switch connection.origin {
        case .mainFolder: nil
        case .folder(let path), .project(let path): states[path]?[connection.fullName]
        default: states[main]?[connection.fullName]
        }
    }

    /// Those on claude.ai, which only this list knows.
    var onClaudeAi: [ClaudeConnection] { (states[main] ?? [:]).keys.sorted().compactMap(ClaudeConnection.onClaudeAi) }
}

/// Claude Code's own configuration: the person's choices, kept by Lanes and given to its sessions;
/// what the account's files say, only read; and connections, changed by Claude Code's own commands.
extension AppModel {
    /// The account Settings is about, or nil for every account.
    var claudeAccount: Account? { claudeScope.flatMap(account) }

    /// What's chosen in Lanes for an account, or for every one (nil).
    func claudeChoices(for id: UUID?) -> ClaudeChoices { id.map { account($0)?.claude ?? ClaudeChoices() } ?? preferences.claude }

    func changeClaude(for id: UUID?, _ change: (inout ClaudeChoices) -> Void) {
        guard let id else { updatePreferences { change(&$0.claude) }; return }
        guard var account = account(id) else { return }
        change(&account.claude)
        updateAccount(account)
    }

    /// Whether new conversations connect to claude.ai, when the person didn't say for this one.
    func startsRemote(_ accountId: UUID) -> Bool { preferences.claude.with(claudeChoices(for: accountId)).remoteControl ?? true }

    // MARK: Reading

    func claudeFolder(_ account: Account) -> URL { account.folder.url(home: paths.home) }

    /// The main folder, when the account takes something from it and isn't it.
    func mainFolder(sharing key: KeyPath<SharingChoices, Bool>, with account: Account) -> URL? {
        let source = preferences.shareSource(home: paths.home)
        guard account.sharing[keyPath: key], !SharingCoordinator.isSource(account, source: source, home: paths.home) else { return nil }
        return source.url(home: paths.home)
    }

    func readClaudeSetup(_ account: Account) async -> ClaudeSetup {
        let folder = claudeFolder(account), main = preferences.settingsSharingVerified ? mainFolder(sharing: \.settings, with: account) : nil
        let passed = Set(launchEnvironment(for: account).variables.keys)
        return await Task.detached { ClaudeSetup.read(accountFolder: folder, mainFolder: main, passed: passed) }.value
    }

    /// The folders an account has worked in and that still exist, the latest first.
    func claudeProjects(_ id: UUID, most: Int = 12) async -> [URL] {
        let mine = records.filter { $0.accountId == id }.map { ($0.folder, lastActive($0)) } + (history[id]?.newestFirst ?? []).prefix(400).map { ($0.folder, $0.lastUsed) }
        let ordered = mine.sorted { $0.1 > $1.1 }.map(\.0)
        return await Task.detached {
            var seen = Set<String>(), out: [URL] = []
            for path in ordered where out.count < most && seen.insert(path).inserted {
                let real = ProjectKey.realPath(URL(fileURLWithPath: path, isDirectory: true))
                if real.path == path || seen.insert(real.path).inserted, FileManager.default.fileExists(atPath: real.path) { out.append(real) }
            }
            return out
        }.value
    }

    // MARK: Sessions that started before a choice

    /// Running conversations that don't have the latest choices yet, and could: their model and mode
    /// stay as they are when they're picked up again, so those alone don't count.
    func behindOnChoices(_ id: UUID?) -> [UUID] {
        terminals.values.filter { session in
            guard session.kind == .claude, session.isRunning, id == nil || session.accountId == id, let account = account(session.accountId),
                  let started = startedChoices[session.id] else { return false }
            return started.whenResumed != preferences.claude.with(account.claude).whenResumed
        }.map(\.id)
    }

    /// Nothing under way, nothing waiting to be sent, nothing left running in the background, and saved: it can stop and go on.
    private func canRestart(_ id: UUID) -> Bool {
        guard isQuiet(id), let session = terminals[id], session.wasReady, let record = session.record, transcriptSaved[record.conversationId] != nil,
              chats[id].map({ $0.outbox.isEmpty && $0.inPrompt == nil && $0.draft.isEmpty }) != false else { return false }
        return session.pid.map(ForegroundProgram.hasShellChild) == false
    }

    /// Restarts the quiet ones among those; the others get the choices when they next start.
    func restartBehind(_ id: UUID?) -> (restarted: Int, left: Int) {
        let behind = behindOnChoices(id), quiet = behind.filter(canRestart)
        quiet.forEach(restart)
        return (quiet.count, behind.count - quiet.count)
    }

    // MARK: Connections

    /// Everything set up on this Mac for the account, without a key among it.
    func readConnections(_ account: Account) async -> [ClaudeConnection] {
        let own = account.folder.globalConfigFile(home: paths.home), folder = claudeFolder(account)
        let shared = mainFolder(sharing: \.mcpServers, with: account) == nil ? nil : preferences.shareSource(home: paths.home).globalConfigFile(home: paths.home)
        let projects = await claudeProjects(account.id).map(\.path), chosen = preferences.claude.with(account.claude).plugins
        return await Task.detached {
            let mine = ClaudeConnection.own(globalConfig: own, folders: projects)
            let settings = ClaudeSetup.read(accountFolder: folder).says
            let given = shared.map(ClaudeConnection.shared) ?? []
            let plugins = ClaudePlugin.list(accountFolder: folder, settings: settings).filter { chosen[$0.id] ?? settings.plugins[$0.id] == true }
            return mine + given + projects.flatMap(ClaudeConnection.project) + plugins.flatMap(\.connections)
        }.value
    }

    /// Asks Claude Code how the account's connections are doing (`claude mcp list`). It tries each
    /// one, so only when the person asks. In folders the account trusts: elsewhere it doesn't try.
    func checkConnections(_ id: UUID, _ connections: [ClaudeConnection]) async {
        guard let account = account(id), let claude = claudePath, connectionChecks[id]?.running != true else { return }
        connectionChecks[id, default: ConnectionCheck()].running = true
        let own = account.folder.globalConfigFile(home: paths.home)
        let trusted = await Task.detached { ClaudeConnection.trustedFolders(globalConfig: own) }.value
        let projects = await claudeProjects(id, most: 40).map(\.path)
        let main = projects.first(where: trusted.contains) ?? paths.home.path
        var folders = [main]
        for connection in connections {
            guard case .folder(let path) = connection.origin, !folders.contains(path), folders.count < 5, FileManager.default.fileExists(atPath: path) else { continue }
            folders.append(path)
        }
        var check = ConnectionCheck(main: main, at: Date())
        let environment = launchEnvironment(for: account).variables
        for folder in folders {
            let result = await ProcessRunner.run(claude, ClaudeConnection.listArguments, environment: environment, currentDirectory: URL(fileURLWithPath: folder), timeout: 90)
            switch result {
            case .success(let output):
                check.states[folder] = Dictionary(ClaudeConnection.states(from: output.stdoutText).map { ($0.name, $0.state) }) { first, _ in first }
                if output.timedOut { check.problem = "Claude Code took too long to answer. Some of these weren't checked." }
            case .failure(let error): check.problem = error.localizedDescription
            }
        }
        connectionChecks[id] = check
    }

    /// Adds a connection with `claude mcp add-json`, which saves it in the account's own Claude Code
    /// configuration. The server, keys included, goes to its input. Returns what went wrong, or nil.
    func addConnection(_ new: ClaudeConnection.New, to id: UUID) async -> String? {
        guard !paths.isPreview else { return Self.previewLeavesAlone }
        guard let account = account(id), let claude = claudePath else { return "Claude Code isn't installed yet." }
        guard let version = installedVersion, version >= ClaudeConnection.addsFromInput else {
            return "This needs Claude Code \(ClaudeConnection.addsFromInput.description) or later. Update it in Settings > General."
        }
        return await changeConnections(account, claude, ClaudeConnection.addArguments(new), in: new.folder, input: new.json, secrets: new.secrets.map(\.value)) { after in
            after.contains { one in
                guard one.name == new.name else { return false }
                // Kept under the repository's folder when it's inside one.
                if case .folder(let path) = one.origin { return new.folder.map { $0 == path || $0.hasPrefix(path + "/") } == true }
                return new.folder == nil && one.origin == .account
            }
        }
    }

    /// Removes one of the account's own, with `claude mcp remove`. That also forgets its sign-in, so
    /// not while a session Lanes didn't start could be using it.
    func removeConnection(_ connection: ClaudeConnection, from id: UUID) async -> String? {
        guard !paths.isPreview else { return Self.previewLeavesAlone }
        guard let account = account(id), let claude = claudePath, let arguments = connection.removeArguments else { return "Claude Code isn't installed yet." }
        await refreshSessions(id)
        switch SessionGuard.blocker(checkedAt: status(id).agentsCheckedAt, external: externalSessions(id)) {
        case .notChecked?: return "Lanes couldn't check whether a session it didn't start is running in this account. Try again in a moment."
        case .outsideSession?: return "A session that Lanes didn't start is running in this account, and removing a connection signs it out of it. End that session first."
        case nil: break
        }
        var folder: String?
        if case .folder(let path) = connection.origin { folder = path }
        return await changeConnections(account, claude, arguments, in: folder, input: nil, secrets: []) { after in !after.contains(connection) }
    }

    /// Runs one of those commands, then looks at the account's configuration to see whether it worked.
    private func changeConnections(_ account: Account, _ claude: String, _ arguments: [String], in folder: String?, input: Data?, secrets: [String],
                                   done: @escaping @Sendable ([ClaudeConnection]) -> Bool) async -> String? {
        let place = folder.map { URL(fileURLWithPath: $0) } ?? paths.home, own = account.folder.globalConfigFile(home: paths.home)
        let result = await ProcessRunner.run(claude, arguments, environment: launchEnvironment(for: account).variables, currentDirectory: place, timeout: 60, input: input)
        if await Task.detached(operation: { done(ClaudeConnection.own(globalConfig: own, folders: [])) }).value { return nil }
        switch result {
        case .failure(let error): return error.localizedDescription
        case .success(let output):
            let said = (output.stderrText + "\n" + output.stdoutText).components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? ""
            // Its own words, never with a key in them.
            let clean = secrets.filter { $0.count > 3 }.reduce(said) { $0.replacingOccurrences(of: $1, with: "••••") }
            return "Claude Code didn't do it." + (clean.isEmpty ? "" : " It said: \(clean.prefix(240))")
        }
    }

    /// Signs in to a connection with `claude mcp login`, in a terminal of the account's. The page opens in its browser.
    func signInToConnection(_ connection: ClaudeConnection, of id: UUID) {
        if connection.origin == .claudeAi { openOnClaude(URL(string: "https://claude.ai/customize/connectors")!, accountId: id); return }
        guard !paths.isPreview else { banner = Self.previewLeavesAlone; return }
        var folder: String?
        switch connection.origin {
        case .folder(let path), .project(let path): folder = path
        default: break
        }
        openClaude(ClaudeConnection.signInArguments(connection.fullName), of: id, in: folder, title: "Sign in to \(connection.name)")
    }

    // MARK: Claude Code's own screens

    /// Claude Code's `/plugin` screen, where plugins are found, added and removed.
    func browsePlugins(_ id: UUID) {
        guard !paths.isPreview else { banner = Self.previewLeavesAlone; return }
        Task { openClaude(["/plugin"], of: id, in: await claudeProjects(id, most: 1).first?.path, title: "Plugins") }
    }

    private func openClaude(_ arguments: [String], of id: UUID, in folder: String?, title: String) {
        guard let claude = claudePath else { return }
        let command = ([claude] + arguments).map(Helpers.shellQuote).joined(separator: " ")
        openShell(id, command: (folder.map { "cd \(Helpers.shellQuote($0)) && " } ?? "") + command, title: title)
    }

    /// Opens a file of the person's in the app they edit such files with.
    func openInEditor(_ file: URL) { NSWorkspace.shared.open(file) }
}
