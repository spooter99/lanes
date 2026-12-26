import AppKit
import LanesCore

/// Projects as the window shows them, and what the person does with one.
extension AppModel {
    // MARK: Where they are

    /// The project that's talked to in this conversation.
    func projectLed(by id: UUID) -> LanesProject? {
        guard let record = record(id), record.leads, let project = project(record.project), project.conversation == id else { return nil }
        return project
    }

    /// The project the window shows now: its conversation, or its page.
    var shownProject: LanesProject? {
        if selectedSessions.count == 1 { return projectLed(by: selectedSessions[0]) }
        guard selectedSessions.isEmpty, case .project(let id) = page else { return nil }
        return project(id)
    }

    func openProject(_ id: UUID) {
        guard let project = project(id) else { return }
        openPage(.project(id))
        if let conversation = conversation(of: project) { show(conversation) }
    }

    /// Its own conversation, once there is one.
    func conversation(of project: LanesProject) -> UUID? {
        project.coordinates ? project.conversation.flatMap { record($0)?.id } : nil
    }

    /// What holds the project's Overview: its conversation, or before that (and in one without) the project's own page.
    func host(of project: LanesProject) -> ChatStore {
        let chat = chat(conversation(of: project) ?? project.id)
        chat.becomeProjects()
        return chat
    }

    /// The project and its Overview, at one of its parts.
    func openOverview(_ id: UUID, at tab: OverviewTab? = nil) {
        openProject(id)
        guard let project = project(id) else { return }
        if let tab { ProjectDesk.shared.tabs[id] = tab }
        host(of: project).showOverview()
    }

    /// One of its chats, beside the project's conversation.
    func openChat(_ id: UUID, in project: LanesProject) {
        openProject(project.id)
        host(of: project).panel = .chat(id)
        setUnread(id, false)
        markSeen()
    }

    /// One of the chats of the project that's open shows beside its conversation; anything else has the window.
    func openInPlace(_ id: UUID) {
        if let project = shownProject, record(id)?.project == project.id, project.conversation != id { openChat(id, in: project) } else { show(id) }
    }

    /// The chats that show inside a project's pane now: as much in view as if they had the window.
    var chatsInPanes: [UUID] {
        let hosts = selectedSessions.isEmpty ? { if case .project(let id) = page { return [id] } else { return [] } }() : selectedSessions
        return hosts.compactMap { if case .chat(let id)? = chats[$0]?.panel { return id } else { return nil } }
    }

    // MARK: The sidebar

    /// Listed under its project, not under its account.
    func showsUnderProject(_ record: SessionRecord) -> Bool {
        guard let project = project(record.project) else { return false }
        return project.archived || project.conversation == record.id || !record.pinned
    }

    var projectsInSidebar: [LanesProject] {
        let running = preferences.sidebar.runningOnly
        return openProjects.filter { project in !running || records.contains { $0.project == project.id && isRunning($0.id) } }
            .sorted { $0.pinned != $1.pinned ? $0.pinned : (latest($0), $0.createdAt) > (latest($1), $1.createdAt) }
    }

    /// When anything last happened in it. In the sidebar's own dates, which hold still under the pointer.
    private func latest(_ project: LanesProject) -> Date {
        records.lazy.filter { $0.project == project.id }.map { self.orderDates[$0.id] ?? $0.lastStartedAt }.max() ?? project.createdAt
    }

    /// The ones listed under it: not what's done, or pinned at the top already.
    func listedChats(in project: LanesProject) -> [SessionRecord] {
        let running = preferences.sidebar.runningOnly
        return chats(in: project).filter { !$0.pinned && standing($0) != .done && (!running || isRunning($0.id)) }
    }

    /// Its row in the list: its conversation, or the project itself while there's none.
    func row(of project: LanesProject) -> UUID { conversation(of: project) ?? project.id }

    func openRow(_ id: UUID) { if project(id) != nil { openProject(id) } else { show(id) } }

    // MARK: How it's getting on

    func standing(_ record: SessionRecord) -> ChatStanding {
        let mark = mark(record.id, record: record)
        let run = record.kind == .claude ? together.run(of: record.id) : nil
        var signs = ChatStanding.Signs(resolved: record.resolved, hasWork: run?.hasWork(record.id) == true, isIn: run?.isIn(record.id) == true, lastActive: lastActive(record))
        switch mark {
        case _ where leadDesk.isInLine(record.id): signs.working = true
        case .needsYou, .failed: signs.needsYou = true
        case .working: signs.working = true
        case .finished, .unread: signs.isNew = true
        case .asleep, .none: signs.isNew = ["pending", "changes_requested"].contains(reports[record.id]?.pullRequest?.review)
        }
        return ChatStanding.of(signs)
    }

    func standings(in project: LanesProject) -> [ChatStanding: Int] {
        Dictionary(grouping: chats(in: project), by: stands).mapValues(\.count)
    }

    func lastActive(in project: LanesProject) -> Date { records.filter { $0.project == project.id }.map(lastActive).max() ?? project.createdAt }

    /// Done, or back again. Writing to it brings it back too.
    func setResolved(_ id: UUID, _ value: Bool) {
        updateRecord(id) { $0.resolved = value }
        if value { setUnread(id, false) }
    }

    // MARK: Starting

    /// The first message to a project: its conversation begins.
    @discardableResult
    func beginProject(_ id: UUID, saying message: String) -> UUID? {
        guard let project = project(id) else { return nil }
        let page = chat(id), panel = page.panel
        guard let made = startChat(in: project, message: message, lead: true) else { return nil }
        (page.draft, page.files) = ("", [])
        let conversation = chat(made)
        conversation.becomeProjects()
        if let panel { conversation.panel = panel }
        return made
    }

    /// A chat the person starts, with its usual agent or another. `beside`: it opens beside the project's
    /// conversation; otherwise it has the window. `origin`: a chat whose work it begins with.
    @discardableResult
    func newChat(in id: UUID, agent: LanesProject.Agent? = nil, message: String? = nil, from origin: UUID? = nil, beside: Bool = true) -> UUID? {
        guard let project = project(id) else { return nil }
        if let origin, let why = whyNotFrom(origin, for: agent ?? project.worker, in: project) { banner = why; return nil }
        guard beside else { return startChat(in: project, message: message, agent: agent, ownCopy: project.ownCopies, from: origin) }
        guard let made = keepingTheScreen({ startChat(in: project, message: message, agent: agent, ownCopy: project.ownCopies, from: origin) }) else { return nil }
        openChat(made, in: project)
        chat(made).focusRequests += 1
        return made
    }

    /// The person's answer to "who does it?", ready: an agent whose program is here, and for Claude an account.
    func isReady(_ agent: LanesProject.Agent, in project: LanesProject) -> Bool {
        agent.maker == .claude ? account(for: agent, in: project).map { status($0).auth?.loggedIn == true } ?? false : preferences[agent.maker].on && crew.status(agent.maker).isReady
    }

    /// The project's conversation becomes one of its chats, and the next message begins another.
    func startOver(_ id: UUID) {
        guard let project = project(id), let old = project.conversation else { return }
        updateRecord(old) { $0.leads = false }
        updateProject(id) { $0.conversation = nil }
        openProject(id)
    }

    // MARK: Moving a conversation

    func canMove(_ record: SessionRecord) -> Bool { record.kind == .claude && projectLed(by: record.id) == nil }

    /// Puts a conversation in a project, or takes it out. One whose agent runs is asked about first:
    /// the agent only hears about the project when it starts again.
    func askToMove(_ id: UUID, to project: UUID) {
        guard let record = record(id), canMove(record), self.project(project) != nil, record.project != project else { return }
        if isRunning(id) { ProjectDesk.shared.moving = .init(chat: id, project: project) } else { move(id, to: project) }
    }

    func move(_ id: UUID, to project: UUID?, restarting: Bool = false) {
        guard let record = record(id), canMove(record), record.project != project else { return }
        updateRecord(id) { ($0.project, $0.resolved) = (project, false) }
        adoptCopy(id)
        if restarting { restart(id) }
        guard let project = self.project(project) else { return }
        banner = "“\(title(of: id))” is in “\(project.name)” now. " + (restarting ? "\(record.maker.name) starts again with the project's instructions, files and memory." : whenItHears(record))
    }

    /// When an agent already at it learns what the project shares.
    func whenItHears(_ record: SessionRecord) -> String {
        isRunning(record.id) ? "\(record.maker.name) goes on as it is. It reads the project's instructions, files and memory the next time it starts."
            : "\(record.maker.name) reads the project's instructions, files and memory when you next write to it."
    }

    /// New project, with this folder in it already.
    func makeProject(from folder: URL? = nil, chat: UUID? = nil) {
        openMainWindow?()
        settingsPart = nil
        var draft = ProjectDraft(folder: folder, chat: chat, color: AccountColor.firstUnused(among: openProjects.map(\.color)))
        (draft.lead, draft.worker) = (usualAgent, usualAgent)
        ProjectDesk.shared.making = draft
    }

    /// Who a new project goes to until the person says: Claude, or an agent that's ready where no Claude account can.
    var usualAgent: LanesProject.Agent {
        guard !accounts.contains(where: { status($0.id).auth?.loggedIn != false }), let maker = Maker.others.first(where: { preferences[$0].on && crew.status($0).isReady }) else { return .init() }
        return .init(maker: maker)
    }

    /// Claude Code's own command. It says what goes along, and asks, on its own screen.
    func sendToClaudeProject(_ id: UUID) {
        show(id)
        sendCommand("/send-to-project", to: id, about: "This is about Claude's own projects, in Anthropic's cloud, not the ones in Lanes. Claude Code asks before anything is sent.")
    }

    // MARK: Pausing, putting away

    func setPaused(_ id: UUID, _ value: Bool) {
        updateProject(id) { $0.paused = value }
        // What was in line meanwhile, and what its agent hasn't heard.
        if !value { startNext(in: id); tellSoon(id) }
    }

    func setArchived(_ id: UUID, _ value: Bool) {
        let shown = shownProject?.id == id || selectedSessions.contains { record($0)?.project == id }
        updateProject(id) { $0.archived = value }
        if value, shown { openPage(.projects) }
    }

    /// Folders of the person's own stay whatever happens to a project; this one is Lanes'.
    func isProjectsOwn(_ folder: String) -> Bool {
        guard folder.contains("/\(paths.projectsDirectory.lastPathComponent)/") else { return false }
        return folder.hasPrefix(paths.projectsDirectory.path + "/") || folder.hasPrefix(ProjectKey.realPath(paths.projectsDirectory).path + "/")
    }

    /// A folder as lists name it. One that Lanes keeps for a project goes by the project's name.
    func placeName(_ folder: String) -> String {
        guard isProjectsOwn(folder) else { return URL(fileURLWithPath: folder).folderName }
        return projects?.first { folder.contains("/\($0.id.uuidString)/") }?.name ?? URL(fileURLWithPath: folder).folderName
    }

    /// Why a project can't be deleted now.
    func deleteBlocker(_ project: LanesProject) -> String? {
        let busy = records.filter { $0.project == project.id && isRunning($0.id) && isProjectsOwn($0.folder) }
        guard !busy.isEmpty else {
            // In the project's own folder, so they'd go to the Trash with it.
            let waiting = chats(in: project).filter { chat in isProjectsOwn(folder(of: chat.id)?.path ?? "") && together.run(of: chat.id)?.hasWork(chat.id) == true }
            guard let first = waiting.first else { return nil }
            return waiting.count == 1 ? "“\(title(of: first.id))” has work in a copy of its own that isn't in the project yet, and it would go too. Bring it in, or remove that copy first."
                : "\(waiting.count) of its chats have work in copies of their own that isn't in the project yet, and it would go too. Bring it in, or remove those copies first."
        }
        return busy.count == 1 ? "“\(title(of: busy[0].id))” is open in the project's own folder. Stop it first." : "\(busy.count) of its conversations are open in the project's own folder. Stop them first."
    }

    /// Exactly what deleting it takes away, and what stays.
    func whatGoes(_ project: LanesProject) -> String {
        func count(_ n: Int, _ one: String, _ many: String) -> String? { n == 0 ? nil : n == 1 ? "1 \(one)" : "\(n) \(many)" }
        let has = place(of: project.id).contents()
        let going = [has.instructions ? "its instructions" : nil, count(has.notes, "note", "notes"), count(has.files, "file", "files"), count(has.work, "file its chats worked on in its own folder", "files its chats worked on in its own folder")].compactMap { $0 }
        var out = going.isEmpty ? "Its own folder goes to the Trash. There's nothing of yours in it." : "To the Trash: \(ListFormatter.localizedString(byJoining: going))."
        if let scheduled = count(schedules.filter { $0.project == project.id }.count, "scheduled session", "scheduled sessions") { out += " Its \(scheduled) \(schedules.filter { $0.project == project.id }.count == 1 ? "is" : "are") removed." }
        let talks = records.filter { $0.project == project.id }.count
        if talks > 0 { out += talks == 1 ? " Its conversation stays, in the sidebar." : " Its \(talks) conversations stay, in the sidebar." }
        let waiting = chats(in: project).filter { together.run(of: $0.id)?.hasWork($0.id) == true }.map { "“\(title(of: $0.id))”" }
        if !waiting.isEmpty { out += " \(ListFormatter.localizedString(byJoining: waiting)) \(waiting.count == 1 ? "has" : "have") work that isn't in the project yet: \(waiting.count == 1 ? "its copy stays, with its conversation" : "their copies stay, with their conversations")." }
        if !project.folders.isEmpty { out += " \(ListFormatter.localizedString(byJoining: project.folders.map { ($0 as NSString).lastPathComponent })) on this Mac \(project.folders.count == 1 ? "isn't" : "aren't") touched." }
        return out
    }

    func deleteProject(_ id: UUID) {
        guard let project = project(id) else { return }
        if let blocker = deleteBlocker(project) { banner = blocker; return }
        let folder = place(of: id).folder
        if FileManager.default.fileExists(atPath: folder.path) {
            do { try ProjectDesk.shared.trash(folder) } catch {
                banner = "Lanes couldn't move “\(project.name)” to the Trash, so it's still here: \(error.localizedDescription)"
                return
            }
        }
        let shown = shownProject?.id == id
        for record in records where record.project == id { updateRecord(record.id) { ($0.project, $0.leads, $0.resolved) = (nil, false, false) } }
        for schedule in schedules where schedule.project == id { removeSchedule(schedule.id) }
        chat(id).draft = ""
        chats[id] = nil
        projects?.removeAll { $0.id == id }
        saveProjects()
        if shown { openPage(.projects) }
    }

    // MARK: What starts by itself

    func schedules(in project: UUID) -> [Schedule] { schedules.filter { $0.project == project } }

    /// A new one for a project, to be filled in. Its account and folder say whose it is if the project goes.
    func blankSchedule(in project: LanesProject) -> Schedule {
        let account = project.worker.maker.lane ?? account(for: project.worker, in: project) ?? accounts.first?.id ?? UUID()
        return Schedule(accountId: account, folder: folder(of: project).path, message: "", ownCopy: project.ownCopies, project: project.id)
    }

    /// Whether Lanes knows yet if the project's usual agent can start.
    func knowsAgent(of id: UUID) -> Bool {
        guard let project = project(id) else { return true }
        guard project.worker.maker == .claude else { return crew.status(project.worker.maker).looked }
        return account(for: project.worker, in: project).map { status($0).auth != nil } ?? true
    }

    /// Paused or put away, its time passes and nothing starts.
    func runSchedule(_ schedule: Schedule, in id: UUID) {
        guard let project = project(id), !project.paused, !project.archived else { return }
        let started = keepingTheScreen { startChat(in: project, message: schedule.message, ownCopy: schedule.ownCopy) }
        if let started { Notifier.shared.notify(title: project.name, body: "Started: " + String(schedule.message.prefix(120)), session: started, sound: preferences.notifySound) }
    }
}
