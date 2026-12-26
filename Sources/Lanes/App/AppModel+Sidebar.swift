import AppKit
import UniformTypeIdentifiers
import LanesCore

/// How a conversation shows in a list, at a glance. Each has a mark of its own shape.
enum ConversationMark: Equatable {
    case working
    case needsYou(String)
    /// Claude finished while the person looked elsewhere.
    case finished
    /// The person marked it to come back to.
    case unread
    /// Claude Code couldn't start or stopped on an error.
    case failed
    case asleep
    /// Ready, or not running: nothing to say.
    case none

    /// Its name stands out in the list.
    var isLoud: Bool { switch self { case .needsYou, .finished, .unread, .failed: true; default: false } }
}

/// What a new session starts with when nothing else is chosen, as far as Lanes knows.
struct UsualChoices {
    var model: String?
    var effort: StartChoices.Effort?
    var mode: PermissionMode?
}

/// The sidebar's groups and order, and what can be done with a conversation from anywhere.
extension AppModel {
    func record(_ id: UUID) -> SessionRecord? { records.first { $0.id == id } }

    /// Conversations, terminals and Lanes' own open shells, grouped and ordered as the person chose.
    var sidebarGroups: [ConversationGroup] {
        let how = preferences.sidebar
        // Several that began at once keep the order they were chosen in: saved dates have no parts of a second.
        let seats = Dictionary(together.runs.flatMap { run in run.seats.enumerated().map { ($1.id, run.made.addingTimeInterval(Double($0) / 1000)) } }) { first, _ in first }
        var all = records.filter { (account($0.accountId) != nil || Maker(lane: $0.accountId) != nil) && !showsUnderProject($0) }.map { record in
            ListedConversation(id: record.id, accountId: record.accountId, folder: record.folder, title: how.sorting == .name ? title(of: record.id) : "",
                               lastActive: orderDates[record.id] ?? record.lastStartedAt, created: seats[record.id] ?? record.createdAt, pinned: record.pinned,
                               running: isRunning(record.id), beside: record.beside, together: record.together)
        }
        all += terminals.values.filter { $0.kind == .shell && (account($0.accountId) != nil || Maker(lane: $0.accountId) != nil) }.map { shell in
            ListedConversation(id: shell.id, accountId: shell.accountId, folder: shell.folder.path, title: shell.name, lastActive: .distantPast, created: .distantPast,
                               running: shell.isRunning, isShell: true)
        }
        // An agent has a lane once it has something of its own there; until then it's in the model menu and on the start page.
        let lanes = makersShown.compactMap(\.lane).filter { lane in all.contains { $0.accountId == lane && !$0.pinned } }
        // What's beside another agent's conversation stands there, and a lane with nothing else in it isn't one.
        return how.groups(all, accounts: accounts.map(\.id) + lanes).filter { group in
            if case .account(let id) = group.kind, lanes.contains(id) { !group.ids.isEmpty } else { true }
        }
    }

    /// Every conversation in the sidebar's order, folded ones too.
    var sidebarOrder: [UUID] { projectsInSidebar.flatMap { [row(of: $0)] + listedChats(in: $0).map(\.id) } + sidebarGroups.flatMap(\.ids) }

    /// The conversation above or below the open one (⌥⌘↑ and ⌥⌘↓).
    func openNeighbour(_ step: Int) {
        let rows = sidebarOrder
        guard !rows.isEmpty else { return }
        let next = ((focusedSession ?? shownProject?.id).flatMap(rows.firstIndex)).map { $0 + step } ?? (step > 0 ? 0 : rows.count - 1)
        if rows.indices.contains(next) { openRow(rows[next]) }
    }

    func mark(_ id: UUID) -> ConversationMark { mark(id, record: record(id)) }

    func mark(_ id: UUID, record: SessionRecord?) -> ConversationMark {
        let activity = activity(of: id), session = terminals[id]
        switch activity {
        case .working: return .working
        case .needsYou(let what): return .needsYou(what)
        case .unseen, .idle, .stopped: break
        }
        if session?.startFailure != nil || session?.programStatus?.state == "error" || endedOnError(session) { return .failed }
        if record?.maker != .claude, let made = crew.sessions[id], made.failed || !made.isOpen && made.problem != nil { return .failed }
        // Finished unseen, and stopped or asleep since: still not looked at.
        if unseen.contains(id) { return .finished }
        if record?.unread == true { return .unread }
        return activity == .stopped && record?.asleep == true ? .asleep : .none
    }

    /// Claude Code quit by itself, saying that something went wrong. (How a terminal's shell ends says nothing.)
    private func endedOnError(_ session: TerminalSession?) -> Bool {
        guard let session, session.kind == .claude, !session.stoppedByLanes, case .exited(let code?) = session.runState else { return false }
        return code != 0
    }

    /// Opened, one way or another: nothing's unread there any more.
    func opened(_ ids: [UUID]) {
        for id in ids where record(id)?.unread == true { setUnread(id, false) }
    }

    func markUnread(_ id: UUID) { setUnread(id, true) }

    func isUnread(_ id: UUID) -> Bool { unseen.contains(id) || record(id)?.unread == true }

    /// In a window of its own, which comes forward when it's open already.
    func openInOwnWindow(_ id: UUID) {
        poppedOut.insert(id)
        openSessionWindow?(id)
    }

    /// Goes to a conversation wherever it's open: its own window, a pane beside others, or else the main window.
    func goTo(_ id: UUID) {
        if poppedOut.contains(id) { openInOwnWindow(id); return }
        guard selectedSessions.count > 1, selectedSessions.contains(id) else { show(id); return }
        if filledPane != nil { filledPane = id }
        focus(id)
    }

    /// A folder from Finder as the lists already have it: its path can be written in more ways than one.
    func asListed(_ folder: URL) -> URL {
        let path = EntryLinker.canonicalPath(folder)
        return Set(records.map(\.folder)).map { URL(fileURLWithPath: $0, isDirectory: true) }.first { EntryLinker.canonicalPath($0) == path } ?? folder
    }

    /// The documented settings a new session of the account starts with, as far as Lanes' own
    /// Settings say. (The account's own settings file has the rest.)
    func usualChoices(for account: Account) -> UsualChoices {
        let settings = preferences.claude.with(account.claude).settings
        return UsualChoices(model: settings["model"] as? String, effort: (settings["effortLevel"] as? String).flatMap(StartChoices.Effort.init),
                            mode: ((settings["permissions"] as? [String: Any])?["defaultMode"] as? String).flatMap(PermissionMode.from(flag:)))
    }

    // MARK: Saving a conversation

    /// Asks where, then writes the conversation there as Markdown, from Claude Code's own file of it.
    func saveAsMarkdown(_ id: UUID) {
        guard let record = record(id) else { return }
        saveAsMarkdown(title: title(of: id), folder: record.folder) { [weak self] in await self?.allItems(id) ?? [] }
    }

    func saveAsMarkdown(_ entry: ConversationHistory.Entry, accountId: UUID) {
        guard let account = account(accountId) else { return }
        let folder = account.folder.url(home: paths.home)
        saveAsMarkdown(title: entry.title, folder: entry.folder) {
            await Task.detached { ClaudeSessionFiles.transcript(configFolder: folder, conversationId: entry.id).map { ChatTranscript().updated(from: $0).items } ?? [] }.value
        }
    }

    private func saveAsMarkdown(title: String, folder: String, items: @escaping @MainActor () async -> [ChatItem]) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = ConversationExport.fileName(for: title)
        if let type = UTType(filenameExtension: "md") { panel.allowedContentTypes = [type] }
        panel.message = "What was said and done, as a Markdown document"
        guard panel.runModal() == .OK, let place = panel.url else { return }
        Task { await writeMarkdown(title: title, folder: folder, to: place, items: items) }
    }

    /// The writing itself, away from the main thread: a long conversation takes a moment to read.
    func writeMarkdown(title: String, folder: String, to place: URL, items: @MainActor () async -> [ChatItem]) async {
        let items = await items()
        guard !items.isEmpty else {
            banner = "“\(title)” has nothing saved to put in a document."
            return
        }
        let shown = paths.displayPath(folder)
        let problem = await Task.detached { () -> String? in
            do { try Data(ConversationExport.markdown(items, title: title, folder: folder, place: shown).utf8).write(to: place, options: .atomic) } catch { return error.localizedDescription }
            return nil
        }.value
        if let problem { banner = "Lanes couldn't save “\(title)”: \(problem)" }
    }
}
