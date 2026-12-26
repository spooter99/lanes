import AppKit
import LanesCore

/// Everything the start page says about a new session.
struct StartOrder {
    var folder: URL
    /// One agent, or several at once.
    var picks: [AgentPick]
    var text = ""
    var files: [URL] = []
    /// nil: in the folder itself.
    var copy: Worktree.Base?
    /// Several without a copy: they share the folder, or only answer.
    var onlyAnswers = false
    var name: String?
    var remoteControl: Bool?

    var message: String { MessageFiles.join(text.trimmingCharacters(in: .whitespacesAndNewlines), files: MessageFiles.paths(files)) }
}

/// Who the start page offers, and starting with them.
extension AppModel {
    // MARK: Who

    /// Whether this agent can start now, as far as Lanes knows.
    func canStart(_ pick: AgentPick) -> Bool {
        if pick.maker == .claude { return pick.account.map { status($0).auth?.loggedIn == true } ?? !signedInAccounts.isEmpty }
        return preferences[pick.maker].on && crew.status(pick.maker).isReady
    }

    /// Who starts in a folder when the person hasn't said: whoever did last time, or else Claude.
    func usualPick(in folder: URL?) -> AgentPick {
        let account = folder.flatMap(lastAccount).flatMap { status($0).auth?.loggedIn == true ? $0 : nil } ?? signedInAccounts.first?.id
        if let folder {
            let key = EntryLinker.canonicalPath(folder), remembered = together.book.last[key]
            // A project's chats say who suits its work, not who the person starts with.
            let latest = records.filter { $0.kind == .claude && $0.beside == nil && $0.project == nil && EntryLinker.canonicalPath(URL(fileURLWithPath: projectFolder($0.folder))) == key }.max { $0.createdAt < $1.createdAt }
            if let one = remembered?.one, canStart(one), latest.map({ $0.createdAt < remembered!.at.addingTimeInterval(5) }) ?? true { return one }
            if let latest, latest.maker != .claude, latest.together == nil {
                let pick = AgentPick(maker: latest.maker, model: latest.model, effort: latest.effort)
                if canStart(pick) { return pick }
            }
        }
        if account == nil, let other = Maker.others.first(where: { canStart(AgentPick(maker: $0)) }) { return AgentPick(maker: other) }
        return AgentPick(maker: .claude, account: account)
    }

    /// Who had a task together in this folder last, if they all can again.
    func lastSeveral(in folder: URL?) -> [AgentPick]? {
        guard let several = folder.flatMap({ together.book.last[EntryLinker.canonicalPath($0)] })?.several, several.count > 1, several.allSatisfy(canStart) else { return nil }
        return several
    }

    /// The project an agent's own copy is of; any other folder as it is. A worktree the person works in themselves is a folder like any other.
    func projectFolder(_ folder: String) -> String {
        let project = CopyFolder.project(of: folder)
        return project != folder && together.isCopy(folder) ? project : folder
    }

    /// Folders worked in lately, whoever worked there. An agent's own copy counts as its project.
    func startFolders(limit: Int) -> [URL] {
        var seen = Set<String>(), found: [URL] = []
        // A folder Lanes keeps for a project isn't one to start anything else in.
        for record in records.sorted(by: { lastActive($0) > lastActive($1) }) where found.count < limit && !isProjectsOwn(record.folder) {
            let folder = projectFolder(record.folder)
            guard account(record.accountId) != nil || Maker(lane: record.accountId) != nil, seen.insert(folder).inserted, FileManager.default.fileExists(atPath: folder) else { continue }
            found.append(URL(fileURLWithPath: folder, isDirectory: true))
        }
        return found
    }

    func models(of maker: Maker) -> [MakerModel] { maker == .claude ? Self.claudeModels : crew.status(maker).check.models }

    /// The model this agent starts with, as far as Lanes knows.
    func model(for pick: AgentPick) -> MakerModel? {
        let list = models(of: pick.maker)
        if pick.maker == .claude {
            let usual = pick.account.flatMap(account).flatMap { usualChoices(for: $0).model }
            return (pick.model ?? usual).flatMap { id in list.first { $0.id == id } }
        }
        return (pick.model ?? preferences[pick.maker].model).map { id in list.first { $0.id == id } ?? MakerModel(id: id, name: id) } ?? list.first(where: \.isDefault) ?? list.first
    }

    /// How hard it thinks when nothing was chosen.
    func usualEffort(for pick: AgentPick) -> String? {
        if pick.maker == .claude { return pick.account.flatMap(account).flatMap { usualChoices(for: $0).effort?.rawValue } }
        return (pick.model == nil ? preferences[pick.maker].effort : nil) ?? model(for: pick)?.usualEffort
    }

    /// Its modes, by the program's own names; Claude Code's are Lanes' usual four.
    func modes(of maker: Maker) -> [MakerMode] {
        guard maker == .claude else { return crew.status(maker).check.modes }
        let kinds: [(PermissionMode, MakerMode.Kind)] = [(.manual, .ask), (.acceptEdits, .edits), (.plan, .plan), (.auto, .auto)]
        return kinds.map { MakerMode(id: $0.flag, name: $0.title, what: $0.what, kind: $1) }
    }

    func usualMode(for pick: AgentPick) -> String? {
        pick.maker == .claude ? pick.account.flatMap(account).flatMap { usualChoices(for: $0).mode?.flag } : preferences[pick.maker].mode
    }

    /// How it acts in a copy of its own when neither the person nor their settings say: it changes files there
    /// without asking, when its program has a mode for just that. Nothing of the project is touched, and three
    /// agents that ask about every edit are no help. Commands are still asked about.
    func modeInCopy(for pick: AgentPick) -> String? {
        pick.mode ?? usualMode(for: pick) ?? modes(of: pick.maker).first { $0.kind == .edits }?.id
    }

    /// Whether Claude Code's own settings say how it acts there: the account's, or the project's.
    func settingsSayMode(_ account: UUID, _ folder: URL) async -> Bool {
        guard let own = self.account(account)?.folder.url(home: paths.home) else { return false }
        let files = [own.appendingPathComponent("settings.json")] + ["settings.json", "settings.local.json"].map { folder.appendingPathComponent(".claude/" + $0) }
        return await Task.detached {
            files.contains { file in
                guard let data = try? Data(contentsOf: file), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
                return (object["permissions"] as? [String: Any])?["defaultMode"] != nil
            }
        }.value
    }

    /// "Codex", or "Claude Opus" when Claude is there twice.
    func name(of pick: AgentPick, among all: [AgentPick]) -> String {
        guard all.filter({ $0.maker == pick.maker }).count > 1, let model = model(for: pick)?.name else { return pick.maker.name }
        return model.localizedCaseInsensitiveContains(pick.maker.name) ? model : "\(pick.maker.name) \(model)"
    }

    /// What "/" offers before there's a conversation: the program's own commands. Several have none in common.
    func startCommands(_ picks: [AgentPick]) -> [CommandHint] {
        guard picks.count == 1, let maker = picks.first?.maker else { return [] }
        return maker == .claude ? CommandHint.starters : (together.book.commands[maker.rawValue] ?? []).map { CommandHint(name: "/" + $0.name, what: $0.what, needsWords: $0.hint?.hasPrefix("<") == true) }
    }

    // MARK: Starting

    /// Starts what the start page says. `done` hears whether it did: at once, or when the copies are made.
    func start(_ order: StartOrder, done: @escaping (Bool) -> Void) {
        guard order.picks.count > 1 || order.copy != nil else {
            let went = startOne(order)
            done(went)
            return
        }
        Task { done(await startTogether(order)) }
    }

    private func startOne(_ order: StartOrder) -> Bool {
        guard let pick = order.picks.first else { return false }
        let message = order.message
        if pick.maker == .claude {
            guard let account = pick.account ?? signedInAccounts.first?.id,
                  startSession(accountId: account, folder: order.folder, name: order.name, remoteControl: order.remoteControl, message: message, choices: pick.claude) != nil else { return false }
        } else {
            guard startMaker(pick.maker, folder: order.folder, name: order.name, message: message, model: pick.model, effort: pick.effort, mode: pick.mode) != nil else { return false }
        }
        together.remember([pick], in: EntryLinker.canonicalPath(order.folder))
        return true
    }

    /// Gives one task to several agents at the same moment (or to one, in a copy of its own): first their
    /// copies are made, then they all start.
    func startTogether(_ order: StartOrder) async -> Bool {
        let picks = Array(order.picks.prefix(Self.mostTogether)), words = order.text.trimmingCharacters(in: .whitespacesAndNewlines), run = UUID()
        guard together.preparing == nil, !picks.isEmpty else { return false }
        let looking = (selectedSessions, page)
        let place: TogetherRun.Place = order.copy != nil ? .copies : order.onlyAnswers ? .answers : .folder
        let seats = await seats(for: order, picks, place, run: run)
        // Without anyone at it there's no task. The words stay where they were written, and the window says why.
        guard seats.contains(where: { $0.problem == nil }) else {
            if let why = seats.compactMap(\.problem).first { banner = why }
            return false
        }
        together.add(TogetherRun(id: run, task: words.isEmpty ? order.files.map(\.lastPathComponent).joined(separator: ", ") : words, files: order.files.map(\.path), folder: order.folder.path, place: place, seats: seats))
        together.remember(picks, in: EntryLinker.canonicalPath(order.folder))
        // Those that were quick are at it already.
        for seat in seats { togetherNews(seat.id) }
        // Unless the person went somewhere else meanwhile.
        if selectedSessions == looking.0, page == looking.1 { showTogether(run) }
        return true
    }

    /// One that couldn't start gets another chance at the same task.
    func startAgain(_ seat: TogetherRun.Seat, of run: TogetherRun) async {
        guard seat.problem != nil, together.preparing == nil else { return }
        let order = StartOrder(folder: URL(fileURLWithPath: run.folder, isDirectory: true), picks: [seat.pick], text: run.task, files: run.files.map { URL(fileURLWithPath: $0) }, copy: run.place == .copies ? .head : nil, onlyAnswers: run.place == .answers)
        guard let new = await seats(for: order, order.picks, run.place, run: run.id).first else { return }
        together.change(run.id) { $0[seat: seat.id] = new }
        togetherNews(new.id)
        if new.problem == nil, togetherShown?.id == run.id, together.comparing == nil { showBeside(new.id) }
    }

    /// Makes the copies, and starts each agent in its own. One that couldn't says why, and the others go on.
    private func seats(for order: StartOrder, _ picks: [AgentPick], _ place: TogetherRun.Place, run: UUID) async -> [TogetherRun.Seat] {
        let folder = order.folder, words = order.text.trimmingCharacters(in: .whitespacesAndNewlines), environment = makerEnvironment
        let purpose = words.isEmpty ? order.name ?? folder.folderName : words
        together.preparing = .init(id: run, folder: folder.path, picks: picks)
        defer { if together.preparing?.id == run { together.preparing = nil } }

        // Claude Code makes its own copy, except in a folder it was never told to trust: there it stops instead
        // of asking. In a copy from Lanes it asks, in its pane.
        var claudes: [Int: String] = [:], modes: [Int: String] = [:], copies: [Int: Result<ProjectCopy, Error>] = [:]
        if place == .copies, let base = order.copy {
            for (n, pick) in picks.enumerated() {
                guard pick.maker == .claude else { modes[n] = modeInCopy(for: pick); continue }
                guard let account = pick.account ?? signedInAccounts.first?.id else { continue }
                if await trusts(folder, account) { claudes[n] = Self.copyName(pick.maker, purpose) }
                if !(await settingsSayMode(account, folder)) { modes[n] = modeInCopy(for: pick) }
            }
            await withTaskGroup(of: (Int, Result<ProjectCopy, Error>).self) { group in
                for (n, pick) in picks.enumerated() where claudes[n] == nil {
                    let name = Self.copyName(pick.maker, purpose)
                    group.addTask {
                        do { return (n, .success(try await ProjectCopy.make(of: folder, name: name, base: base, environment: environment))) } catch { return (n, .failure(error)) }
                    }
                }
                for n in claudes.keys { together.preparing?.ready.insert(n) }
                for await (n, copy) in group {
                    copies[n] = copy
                    if case .success = copy { together.preparing?.ready.insert(n) }
                }
            }
            // When none of them can be made, Claude Code couldn't make its own either (there may be no commit to
            // begin from), and would only quit: made here, it says why like the others.
            if !copies.isEmpty, copies.values.allSatisfy({ if case .failure = $0 { true } else { false } }) {
                for (n, name) in claudes {
                    do { copies[n] = .success(try await ProjectCopy.make(of: folder, name: name, base: base, environment: environment)) } catch { copies[n] = .failure(error) }
                }
                claudes = [:]
            }
        }
        guard !isQuitting else { return [] }

        let main = ProjectKey.memoryRoot(for: folder).path, before = banner
        defer { banner = before }
        return keepingTheScreen {
            picks.enumerated().map { n, pick in
                var seat = TogetherRun.Seat(id: UUID(), pick: pick)
                if case .failure(let error)? = copies[n] { seat.problem = error.localizedDescription; return seat }
                if case .success(let copy)? = copies[n] { seat.copy = copy }
                if let name = claudes[n] { seat.root = main + "/.claude/worktrees/" + name }
                banner = nil
                let there = seat.copy.map { URL(fileURLWithPath: $0.folder, isDirectory: true) } ?? folder, message = Self.message(order, in: seat.copy)
                let started: UUID?
                if pick.maker == .claude {
                    var choices = pick.claude
                    choices.mode = place == .answers ? .manual : modes[n].flatMap(PermissionMode.from(flag:)) ?? choices.mode
                    started = (pick.account ?? signedInAccounts.first?.id).flatMap { account in
                        startSession(accountId: account, folder: there, name: order.name, remoteControl: order.remoteControl, message: message, ownCopy: claudes[n] != nil, copyNamed: claudes[n], copyFrom: order.copy,
                                     choices: choices, together: run, onlyLooks: place == .answers)?.id
                    }
                } else {
                    started = startMaker(pick.maker, folder: there, name: order.name, message: message, model: pick.model, effort: pick.effort, mode: modes[n] ?? pick.mode, together: run, onlyLooks: place == .answers)?.id
                }
                guard let started else {
                    seat.problem = banner ?? "\(pick.maker.program) didn't start."
                    // Nobody has worked in it.
                    if let copy = seat.copy { Task { _ = try? await ProjectCopy.remove(copy, environment: environment) } }
                    seat.copy = nil
                    return seat
                }
                seat.id = started
                return seat
            }
        }
    }

    nonisolated static let mostTogether = 4

    /// "codex-fix-the-cart-total-1a2b": whose copy it is, in the folder's and the branch's name.
    static func copyName(_ maker: Maker, _ purpose: String) -> String { maker.rawValue + "-" + Worktree.name(for: purpose, id: UUID()) }

    /// A file of the project goes along as the copy has it, so that nobody works on the original.
    private static func message(_ order: StartOrder, in copy: ProjectCopy?) -> String {
        guard let copy else { return order.message }
        var order = order
        order.files = order.files.map { URL(fileURLWithPath: copy.own($0.path)) }
        return order.message
    }

    /// Whether the account told Claude Code to trust this folder, or one it's in.
    func trusts(_ folder: URL, _ id: UUID) async -> Bool {
        guard let account = account(id) else { return false }
        let file = account.folder.globalConfigFile(home: paths.home), path = ProjectKey.realPath(folder).path
        return await Task.detached {
            let known = ClaudeConnection.trustedFolders(globalConfig: file)
            var at = path
            while at.count > 1 { if known.contains(at) { return true }; at = (at as NSString).deletingLastPathComponent }
            return false
        }.value
    }
}
