import AppKit
import LanesCore
import LanesTools

/// Projects: one place to talk to a stream of work, and its chats.
extension AppModel {
    func project(_ id: UUID?) -> LanesProject? { id.flatMap { id in projects?.first { $0.id == id } } }

    /// The ones in use, the newest first.
    var openProjects: [LanesProject] { (projects ?? []).filter { !$0.archived }.sorted { $0.createdAt > $1.createdAt } }

    func place(of project: UUID) -> ProjectPlace { projectStore.place(project) }

    @discardableResult
    func addProject(_ project: LanesProject, instructions: String = "") -> Bool {
        guard projects != nil else { return false }
        do {
            let place = place(of: project.id)
            try place.make()
            if !instructions.isEmpty { try PrivateFile.write(Data(instructions.utf8), to: place.instructions) }
        } catch {
            banner = "Lanes couldn't make a place for “\(project.name)”: \(error.localizedDescription)"
            return false
        }
        projects?.append(project)
        saveProjects()
        return true
    }

    func updateProject(_ id: UUID, _ change: (inout LanesProject) -> Void) {
        guard let index = projects?.firstIndex(where: { $0.id == id }), let before = projects?[index] else { return }
        change(&projects![index])
        if projects?[index] != before { saveProjects() }
    }

    func saveProjects() {
        guard let projects else { return }
        do { try projectStore.save(projects) } catch { banner = "Lanes couldn't save your projects: \(error.localizedDescription)" }
    }

    /// Where its conversations work.
    func folder(of project: LanesProject) -> URL { project.folders.first.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? place(of: project.id).work }

    /// Its chats, the latest first. Its own conversation isn't one of them.
    func chats(in project: LanesProject) -> [SessionRecord] {
        records.filter { $0.project == project.id && $0.id != project.conversation }.sorted { lastActive($0) > lastActive($1) }
    }

    /// Whose account Claude uses there: the project's own choice, while it's signed in.
    func account(for agent: LanesProject.Agent, in project: LanesProject) -> UUID? {
        if let chosen = agent.account { return account(chosen) == nil ? nil : chosen }
        return lastAccount(for: folder(of: project)) ?? signedInAccounts.first?.id
    }

    /// Starts a conversation in a project: its own, or a chat for one piece of work.
    /// - Parameter ownCopy: it works in a copy of the project's folder. Where there can't be one it works in the folder itself, and says so.
    /// - Parameter origin: a chat whose work its copy begins with.
    @discardableResult
    func startChat(in project: LanesProject, title: String? = nil, message: String? = nil, agent: LanesProject.Agent? = nil, mode: String? = nil, ownCopy: Bool = false, from origin: UUID? = nil, lead: Bool = false,
                   id new: UUID = UUID(), waits: Bool = false) -> UUID? {
        guard !project.paused else {
            banner = "“\(project.name)” is paused, so nothing starts in it. Resume it first."
            return nil
        }
        let agent = agent ?? (lead ? project.lead : project.worker), folder = folder(of: project)
        if project.folders.isEmpty { try? AppPaths.ensurePrivateDirectory(folder) }
        let copy = !lead && (ownCopy || origin != nil) ? copying(new, for: message ?? title ?? "", in: folder, agent: agent, from: origin) : (run: nil, why: nil)
        if agent.maker == .claude {
            guard let account = account(for: agent, in: project) else {
                banner = "Choose a Claude account for “\(project.name)” in its settings."
                return nil
            }
            startSession(accountId: account, folder: folder, name: title, message: message,
                         choices: StartChoices(model: agent.model.flatMap(StartChoices.Model.init), effort: agent.effort.flatMap(StartChoices.Effort.init), mode: mode.flatMap(PermissionMode.from(flag:))), project: project.id, leads: lead, id: new, copying: copy.run, waits: waits)
        } else {
            startMaker(agent.maker, folder: folder, name: title, message: message, model: agent.model, effort: agent.effort, mode: mode ?? (copy.run == nil ? nil : modeInCopy(for: AgentPick(maker: agent.maker))),
                       project: project.id, leads: lead, id: new, copying: copy.run, waits: waits)
        }
        guard record(new) != nil else { return nil }
        if let why = copy.why { updateRecord(new) { $0.noCopy = why } }
        if lead { updateProject(project.id) { $0.conversation = new } }
        return new
    }

    /// What a project's conversation is started with: its brief, written afresh each time, and the project's folders and tools.
    func projectStart(_ record: SessionRecord) -> (brief: URL, own: [String], folders: [String], tools: [MakerTools])? {
        guard let project = project(record.project) else { return nil }
        let place = place(of: project.id), brief = place.brief(record.id), leads = record.leads && project.coordinates
        do {
            try place.make()
            try AppPaths.ensurePrivateDirectory(brief.deletingLastPathComponent())
            let seat = together.run(of: record.id)?[seat: record.id], root = seat?.copy?.folder ?? seat?.root
            try PrivateFile.write(Data(ProjectBrief.text(project, at: place, role: leads ? .lead : .chat, copy: root.map { .init(root: $0, from: seat?.from?.title, isMade: seat?.copy?.madeOf != nil, notes: seat?.copy?.notes.map(\.words) ?? []) }).utf8), to: brief)
        } catch { return nil }
        return (brief, [place.files.path, place.memory.path], Array(project.folders.dropFirst()), leads ? leadDesk.tools(for: record.id, version: appVersion, allowed: project.startsFreely ? ToolList.names : ToolList.reading) : [])
    }

    /// A project's conversation whose chats are at work: it stays open to hear what comes of them.
    func leadsWork(_ record: SessionRecord) -> Bool {
        guard record.leads, let project = record.project else { return false }
        return leadDesk.books[project]?.atWork.contains { self.record($0)?.project == project } == true || leadDesk.line.contains { $0.project == project }
    }
}
