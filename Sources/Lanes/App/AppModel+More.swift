import AppKit
import OSLog
import LanesCore

/// Searching what was said, scheduled sessions, and reporting a problem.
extension AppModel {
    // MARK: Search

    /// Makes or refreshes the index, when search is on. Quietly, one conversation at a time.
    func updateSearch() {
        guard preferences.searchInside, !indexing else { return }
        if searchIndex == nil { searchIndex = ConversationSearch(file: paths.searchFile) }
        guard let index = searchIndex else { return }
        let home = paths.home
        let jobs = accounts.flatMap { account in
            (history[account.id]?.newestFirst ?? []).map { ($0, account.folder.url(home: home)) }
        }
        guard !jobs.isEmpty else { return }
        indexing = true
        Task.detached(priority: .background) { [weak self] in
            let files = jobs.compactMap { entry, folder in ClaudeSessionFiles.transcript(configFolder: folder, conversationId: entry.id).map { (entry: entry, file: $0) } }
            index.update(files)
            await self?.finishedIndexing()
        }
    }

    private func finishedIndexing() { indexing = false }

    func setSearchInside(_ on: Bool) {
        updatePreferences { $0.searchInside = on }
        if on { updateSearch() } else {
            searchIndex = nil
            ConversationSearch.remove(paths.searchFile)
        }
    }

    struct FoundConversation: Identifiable {
        let id: String
        let accountId: UUID
        let entry: ConversationHistory.Entry
        let excerpt: String
        let byPerson: Bool
    }

    /// Conversations where the words were said, in accounts Lanes still has.
    func search(_ text: String) async -> [FoundConversation] {
        guard preferences.searchInside, let index = searchIndex else { return [] }
        let hits = await Task.detached(priority: .userInitiated) { index.search(text) }.value
        return hits.compactMap { hit in
            for account in accounts {
                if let entry = history[account.id]?.entries[hit.conversation] {
                    return FoundConversation(id: hit.conversation, accountId: account.id, entry: entry, excerpt: hit.excerpt, byPerson: hit.byPerson)
                }
            }
            return nil
        }
    }

    // MARK: Schedules

    func loadSchedules() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        schedules = (try? Data(contentsOf: paths.schedulesFile)).flatMap { try? decoder.decode([Schedule].self, from: $0) } ?? []
    }

    func setSchedule(_ schedule: Schedule) {
        if let index = schedules.firstIndex(where: { $0.id == schedule.id }) { schedules[index] = schedule } else { schedules.append(schedule) }
        saveSchedules()
    }

    func removeSchedule(_ id: UUID) {
        schedules.removeAll { $0.id == id }
        saveSchedules()
    }

    private func saveSchedules() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do { try PrivateFile.write(encoder.encode(schedules), to: paths.schedulesFile) } catch { banner = "Lanes couldn't save the schedule: \(error.localizedDescription)" }
    }

    /// Starts what's due. The session opens like any other, and what's on screen stays there.
    func runSchedules() {
        // Not before Claude Code has said whether its account is signed in: until then it stays due.
        for schedule in schedules where schedule.isDue() && status(schedule.accountId).auth != nil {
            var ran = schedule
            ran.lastRun = Date()
            setSchedule(ran)
            runSchedule(schedule)
        }
    }

    func runSchedule(_ schedule: Schedule) {
        guard account(schedule.accountId) != nil, status(schedule.accountId).auth?.loggedIn == true else {
            banner = "A scheduled session didn't start: its account isn't signed in."
            return
        }
        let session = keepingTheScreen {
            startSession(accountId: schedule.accountId, folder: URL(fileURLWithPath: schedule.folder, isDirectory: true), name: nil,
                         message: schedule.message, ownCopy: schedule.ownCopy)
        }
        if let session { Notifier.shared.notify(title: "Scheduled session started", body: String(schedule.message.prefix(120)), session: session.id, sound: preferences.notifySound) }
    }

    // MARK: Problems

    /// The report as the person sees it, before anything leaves the Mac.
    func problemReport() async -> String {
        let facts: [(String, String)] = [
            ("Accounts", "\(accounts.count), signed in \(accounts.filter { status($0.id).auth?.loggedIn == true }.count)"),
            ("Conversations", "\(records.count), running \(runningClaudeSessions.count), terminals \(runningTerminals.count)"),
            ("Look", "\(preferences.appearance.rawValue), \(preferences.palette.rawValue), chat \(preferences.openAsChat)"),
            ("Shell settings read", shellReadFailed ? "no" : "yes"),
            ("Sharing waits", "\(sharingWaiting.count)"),
            ("Message shown", banner ?? "none"),
            ("Trouble opening files", loadError ?? "none"),
        ]
        let info = ProcessInfo.processInfo
        let version = "\(info.operatingSystemVersion.majorVersion).\(info.operatingSystemVersion.minorVersion).\(info.operatingSystemVersion.patchVersion)"
        #if arch(arm64)
        let chip = "Apple silicon"
        #else
        let chip = "Intel"
        #endif
        let home = paths.home, lanes = appVersion, claude = installedVersion?.description ?? "not found"
        return await Task.detached {
            let store = try? OSLogStore(scope: .currentProcessIdentifier)
            let since = store?.position(date: Date().addingTimeInterval(-3600))
            let entries = (try? store?.getEntries(at: since, matching: NSPredicate(format: "subsystem == %@", "com.jtttsolutions.lanes"))) ?? AnySequence([])
            let lines = entries.compactMap { $0 as? OSLogEntryLog }.map { "\($0.date.formatted(date: .omitted, time: .standard)) \($0.composedMessage)" }
            return ProblemReport.text(lanes: lanes, claude: claude, macOS: version, chip: chip, facts: facts, log: Array(lines), home: home)
        }.value
    }

    /// Where Lanes' code and issues live.
    static let repository = "spooter99/lanes"
}
