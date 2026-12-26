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
        let chats = records.filter(\.isShared).map { (entry: entry($0), file: sharedChat($0.id).log.file) }
        guard !jobs.isEmpty || !chats.isEmpty else { return }
        indexing = true
        Task.detached(priority: .background) { [weak self] in
            // What was said with the other agents, from Lanes' own copy of it.
            index.update(chats.compactMap { entry, file in
                guard let info = try? file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]), let date = info.contentModificationDate else { return nil }
                var entry = entry
                (entry.lastUsed, entry.size) = (date, info.fileSize ?? 0)
                return (entry: entry, file: file)
            }) { ChatLog(file: $0).load() }
            let files = jobs.compactMap { entry, folder in ClaudeSessionFiles.transcript(configFolder: folder, conversationId: entry.id).map { (entry: entry, file: $0) } }
            index.update(files)
            await self?.finishedIndexing()
        }
    }

    /// A conversation in Lanes' own list, as the lists of saved ones have them. Its id is Lanes' own.
    func entry(_ record: SessionRecord) -> ConversationHistory.Entry {
        .init(id: record.id.uuidString, title: title(of: record.id), folder: record.folder, lastUsed: lastActive(record), size: 0)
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
        let entry: ConversationHistory.Entry
        let whose: Whose
        /// Whose folder Claude Code keeps it in, when it's one of Claude's.
        var account: UUID?
        /// The one in Lanes' own list, when another agent has or had a part in it.
        var record: UUID?
        let excerpt: String
        var id: String { record?.uuidString ?? entry.id }
    }

    /// Conversations where the words were said, with whichever agent, in accounts Lanes still has.
    func search(_ text: String) async -> [FoundConversation] {
        guard preferences.searchInside, let index = searchIndex else { return [] }
        let hits = await Task.detached(priority: .userInitiated) { index.search(text) }.value
        var seen = Set<String>()
        return hits.compactMap { hit -> FoundConversation? in
            if let record = records.first(where: { $0.isShared && ($0.id.uuidString == hit.conversation || $0.conversationId == hit.conversation) }) {
                return whose(record).map { FoundConversation(entry: entry(record), whose: $0, record: record.id, excerpt: hit.excerpt) }
            }
            for account in accounts {
                if let entry = history[account.id]?.entries[hit.conversation] { return FoundConversation(entry: entry, whose: .account(account), account: account.id, excerpt: hit.excerpt) }
            }
            return nil
        }
        // Claude's part and the others' are kept apart, and are one conversation.
        .filter { seen.insert($0.id).inserted }
    }

    func open(_ found: FoundConversation) {
        if let record = found.record { show(record) } else if let account = found.account { openEarlier(found.entry, accountId: account) }
    }

    // MARK: Schedules

    func loadSchedules() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        schedules = complete((try? Data(contentsOf: paths.schedulesFile)).flatMap { try? decoder.decode([Schedule].self, from: $0) } ?? [])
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
        keep { $0.keep(schedules) }
        do { try PrivateFile.write(encoder.encode(schedules), to: paths.schedulesFile) } catch { banner = "Lanes couldn't save the schedule: \(error.localizedDescription)" }
    }

    /// Starts what's due. The session opens like any other, and what's on screen stays there.
    func runSchedules() {
        // Not before its program has said whether it's signed in: until then it stays due.
        for schedule in schedules where schedule.isDue() && (schedule.project.map(knowsAgent) ?? knowsWho(schedule)) {
            var ran = schedule
            ran.lastRun = Date()
            setSchedule(ran)
            runSchedule(schedule)
        }
    }

    private func knowsWho(_ schedule: Schedule) -> Bool {
        schedule.maker == .claude ? status(schedule.accountId).auth != nil : !preferences[schedule.maker].on || crew.status(schedule.maker).looked && !crew.status(schedule.maker).checking
    }

    func runSchedule(_ schedule: Schedule) {
        if let project = schedule.project { runSchedule(schedule, in: project); return }
        let maker = schedule.maker, folder = URL(fileURLWithPath: schedule.folder, isDirectory: true)
        guard maker == .claude ? account(schedule.accountId) != nil && status(schedule.accountId).auth?.loggedIn == true : preferences[maker].on && crew.status(maker).isReady else {
            banner = maker == .claude ? "A scheduled session didn't start: its account isn't signed in." : "A scheduled session didn't start: \(maker.name) isn't signed in, or isn't on this Mac."
            return
        }
        let started = keepingTheScreen {
            maker == .claude ? startSession(accountId: schedule.accountId, folder: folder, name: nil, message: schedule.message, ownCopy: schedule.ownCopy)?.id
                : startMaker(maker, folder: folder, message: schedule.message)?.id
        }
        if let started { Notifier.shared.notify(title: "Scheduled session started", body: String(schedule.message.prefix(120)), session: started, sound: preferences.notifySound) }
    }

    // MARK: Problems

    /// The report as the person sees it, before anything leaves the Mac.
    func problemReport() async -> String {
        let facts: [(String, String)] = [
            ("Accounts", "\(accounts.count), signed in \(accounts.filter { status($0.id).auth?.loggedIn == true }.count)"),
            ("Other agents", Maker.others.compactMap { maker in crew.status(maker).program.map { "\(maker.program) \($0.version ?? "?")" } }.joined(separator: ", ")),
            ("Conversations", "\(records.count), with other agents \(records.filter(\.isShared).count), running \(runningClaudeSessions.count), terminals \(runningTerminals.count)"),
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
