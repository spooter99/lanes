import AppKit
import LanesCore

/// A project's chats in copies of their own. Each is a task with one agent (`Together`), so its result is looked
/// at, brought in, taken out again and cleaned up in the same way as those of several.
extension AppModel {
    /// How a chat begins once its copy is settled.
    struct CopyWay {
        /// The name of the copy Claude Code makes by itself.
        var claudes: String?
        var base: Worktree.Base?
        var mode: String?
    }

    // MARK: Getting one

    /// The task for a chat about to be started, or why it works in the folder itself.
    func copying(_ id: UUID, for task: String, in folder: URL, agent: LanesProject.Agent, from origin: UUID?) -> (run: TogetherRun?, why: ProjectCopy.WhyNot?) {
        guard Worktree.isPossible(in: folder) else { return (nil, .notGit) }
        let from = origin.map { TogetherRun.Seat.Origin(chat: $0, title: title(of: $0), account: claudeBehind($0)) }
        let seat = TogetherRun.Seat(id: id, pick: AgentPick(maker: agent.maker, account: agent.account, model: agent.model, effort: agent.effort), from: from)
        return (TogetherRun(task: LeadWords.words(in: task), folder: folder.path, place: .copies, seats: [seat]), nil)
    }

    func isMakingCopy(_ id: UUID) -> Bool { together.making.contains(id) }

    /// A message with the project's files in it as the chat's own copy has them, so that nobody works on the originals.
    func fromItsCopy(_ text: String, _ id: UUID) -> String {
        guard let copy = together.run(of: id)?[seat: id]?.copy, case let parts = MessageFiles.split(text), !parts.files.isEmpty else { return text }
        return MessageFiles.join(parts.text, files: parts.files.map(copy.own))
    }

    /// Its copy was taken away, so it can only be read: it never goes on in the project itself instead.
    func copyGone(_ id: UUID) -> String? {
        guard let seat = together.run(of: id)?[seat: id] else { return nil }
        if seat.isRemoved { return "The copy “\(title(of: id))” worked in was removed, so it can only be read now." }
        guard seat.hasBegun, let root = seat.copy?.root ?? seat.root, !FileManager.default.fileExists(atPath: root) else { return nil }
        return "The copy “\(title(of: id))” worked in isn't there any more, so it can only be read now."
    }

    /// For a chat that still has to get its copy: that's made first, then `start` begins it there. False when it can begin at once.
    func startsWithCopy(_ id: UUID, _ start: @escaping (CopyWay) -> Bool) -> Bool {
        // Claude Code was to make it, and never got to that.
        if let run = together.run(of: id), let seat = run[seat: id], seat.copy == nil, !seat.hasBegun, let root = seat.root, !FileManager.default.fileExists(atPath: root) { together.change(run.id) { $0[seat: id]?.root = nil } }
        guard together.run(of: id)?.needsCopy(id) == true else { return false }
        together.begins[id] = start
        guard together.making.insert(id).inserted else { return true }
        showStarted(id)
        Task { await makeCopy(id) }
        return true
    }

    /// The person stopped it while its copy was still being made: what it was told goes back in the box, and it begins there with the next message.
    func dontBegin(_ id: UUID) {
        together.begins[id] = nil
        chats[id]?.takeBackAll()
    }

    private func makeCopy(_ id: UUID) async {
        var way = CopyWay(), made: ProjectCopy?
        do {
            guard let run = together.run(of: id), let seat = run[seat: id], let record = record(id) else { together.isMade(id); return }
            let folder = URL(fileURLWithPath: run.folder, isDirectory: true), environment = makerEnvironment, words = chats[id]?.outbox.first.map { MessageFiles.split(ChatStore.own($0)).text } ?? ""
            if run.task.isEmpty { together.change(run.id) { $0.task = words } }
            let purpose = [record.customTitle ?? "", run.task, words].first { !$0.isEmpty } ?? folder.folderName
            let isClaude = record.maker == .claude, name = Self.copyName(record.maker, purpose)
            if seat.from == nil, let why = await ProjectCopy.whyNot(folder, environment: environment) {
                // In the folder itself it doesn't change files without asking just because nobody said how it acts.
                let onlyInCopy = !isClaude && preferences[record.maker].mode == nil && record.mode == modeInCopy(for: AgentPick(maker: record.maker))
                updateRecord(id) { ($0.together, $0.noCopy) = (nil, why); if onlyInCopy { $0.mode = nil } }
                together.drop(run.id)
            } else {
                let choice = isClaude ? account(record.accountId).flatMap { preferences.claude.with($0.claude).copyFrom } : nil
                // Claude Code makes its own copy, from a commit. With changes in the project that aren't in one, like
                // another chat's work just brought in, or in a folder it wasn't told to trust, it gets one from Lanes.
                var makesOwn = isClaude && seat.from == nil
                if makesOwn { makesOwn = await trusts(folder, record.accountId) }
                if makesOwn, choice != .fresh { makesOwn = !(await ProjectCopy.hasChanges(folder, environment: environment)) }
                if makesOwn {
                    (way.claudes, way.base) = (name, choice == .fresh ? .fresh : .head)
                    together.change(run.id) { $0[seat: id]?.root = ProjectKey.memoryRoot(for: folder).path + "/.claude/worktrees/" + name }
                } else {
                    let other = try await copyToBegin(from: seat)
                    let copy = try await ProjectCopy.make(of: folder, name: name, asItIs: true, from: other, environment: environment)
                    made = copy
                    let isIn = seat.from.flatMap { together.run(of: $0.chat)?.isIn($0.chat) } == true
                    together.change(run.id) {
                        $0[seat: id]?.copy = copy
                        $0[seat: id]?.from?.start = other?.start
                        $0[seat: id]?.from?.isIn = isIn
                    }
                    updateRecord(id) { $0.folder = copy.folder }
                }
                // Another one can have it by now.
                if let now = self.record(id), now.maker == .claude, !(await settingsSayMode(now.accountId, folder)) { way.mode = modeInCopy(for: AgentPick(maker: .claude, account: now.accountId)) }
            }
        } catch {
            guard together.isMade(id) != nil, !isQuitting else { return }
            banner = "“\(title(of: id))” didn't start. \(error.localizedDescription)"
            chats[id]?.takeBackAll()
            noticed(id, .failed(error.localizedDescription))
            return
        }
        let start = together.isMade(id)
        guard !isQuitting else { return }
        // Its account went meanwhile. Nobody has worked in it.
        guard record(id) != nil else { if let made { _ = try? await ProjectCopy.remove(made, environment: makerEnvironment) }; return }
        // Changing hands: whoever gets it is started there. And one the person stopped begins with the next message.
        guard !crew.handing.contains(id), let start else { noticed(id); return }
        // It's in its place on the screen since it was asked for.
        leadDesk.startsQuietly(id)
        guard !start(way) else { return }
        chats[id]?.takeBackAll()
        noticed(id, .failed(banner ?? "It couldn't start."))
    }

    private func copyToBegin(from seat: TogetherRun.Seat) async throws -> ProjectCopy? {
        guard let from = seat.from else { return nil }
        guard let run = together.run(of: from.chat), let there = run[seat: from.chat], there.hasCopy else { throw ProjectCopy.Problem.cannot("The copy of “\(from.title)” isn't there any more, so nothing can begin from it.") }
        guard !isBusy(from.chat) else { throw ProjectCopy.Problem.cannot("It begins from “\(from.title)”, which is at work again. Send this once more when that's done.") }
        return try await copy(of: there, in: run)
    }

    // MARK: Beginning from another chat's work

    /// The Claude account whose work is in a chat, or in the chat it began from.
    func claudeBehind(_ id: UUID) -> UUID? {
        guard let record = record(id) else { return nil }
        return record.hasClaude ? record.accountId : together.run(of: id)?[seat: id]?.from?.account
    }

    /// Why no chat can begin from this one's work now; nil when one can.
    func whyNotFrom(_ id: UUID, for agent: LanesProject.Agent, in project: LanesProject) -> String? {
        let name = title(of: id)
        guard !isBusy(id), !activity(of: id).needsYou else { return "“\(name)” isn't done yet. Another chat can begin from its work once it is." }
        guard let seat = together.run(of: id)?[seat: id], seat.hasCopy, seat.sum?.files ?? 0 > 0 else { return "“\(name)” has no work in a copy of its own to begin from." }
        if agent.maker == .claude, let theirs = claudeBehind(id), account(for: agent, in: project) != theirs { return "“\(name)” has another Claude account's work in it, and that stays with that account." }
        return nil
    }

    /// Claude Code went into a copy without Lanes having a part in it: `claude --worktree` before the chat was in the project, or it chose to itself.
    func adoptCopy(_ id: UUID) {
        guard together.run(of: id) == nil, let record = record(id), record.maker == .claude, record.project != nil, !record.leads, let root = reports[id]?.worktreePath, FileManager.default.fileExists(atPath: root) else { return }
        var seat = TogetherRun.Seat(id: id, pick: AgentPick(maker: .claude, account: record.accountId), root: root)
        if activity(of: id) != .working { seat.end = .answered }
        let run = TogetherRun(task: title(of: id), folder: CopyFolder.project(of: record.folder), place: .copies, seats: [seat])
        together.add(run)
        updateRecord(id) { ($0.together, $0.noCopy) = (run.id, nil) }
        if seat.end != nil { Task { await readSeat(id) } }
    }

    // MARK: What became of its work

    func work(of id: UUID) -> ChatWork? {
        if let why = record(id)?.noCopy { return .folder(why) }
        guard let run = together.run(of: id), run.place == .copies, let seat = run[seat: id], seat.problem == nil else { return nil }
        if run.needsCopy(id) { return .toCopy }
        if seat.isRemoved { return run.kept?.seat == id ? .isIn(nil) : .removed(hadWork: seat.sum?.files ?? 0 > 0) }
        let root = seat.copy?.root ?? seat.root ?? "", copy = ChatWork.Copy(root: root, branch: seat.copy?.branch ?? "worktree-" + (root as NSString).lastPathComponent)
        if run.hasWork(id), let sum = seat.sum { return .waits(copy, sum, isMore: run.kept?.seat == id) }
        return run.isIn(id) ? .isIn(copy) : .copy(copy)
    }

    /// Those that were at it when Lanes closed, and those whose work waits, which can have got into the project another way
    /// since (a pull request, say): what's in their copies is looked at, so the lists say what's true.
    func lookAtCopies(in project: UUID? = nil) async {
        if let project {
            guard Date().timeIntervalSince(together.looked[project] ?? .distantPast) > 10 else { return }
            together.looked[project] = Date()
        }
        for run in together.runs where run.place == .copies && together.busy == nil {
            for seat in run.seats where seat.hasCopy && seat.hasBegun && (seat.sum == nil || run.hasWork(seat.id)) && !isBusy(seat.id) {
                guard let its = record(seat.id)?.project, project == nil || its == project, together.reading[seat.id] == nil else { continue }
                _ = try? await lookAtCopy(of: seat, in: run)
            }
        }
    }

    /// Its copy as it is now, when its chat comes up: the person may have changed something there themselves.
    func lookAgain(_ id: UUID) async {
        guard record(id)?.project != nil, let seat = together.run(of: id)?[seat: id], seat.hasCopy, seat.hasBegun, !isBusy(id), together.reading[id] == nil else { return }
        await readSeat(id)
    }

    /// A chat's work went into the project: that one is done, and the list of chats says so for as long as it's of use.
    func broughtIn(_ id: UUID) {
        guard let project = record(id)?.project else { return }
        setUnread(id, false)
        ProjectDesk.shared.brought[project] = id
    }

    /// What a chat changed, where the chat is now: in the window, or beside its project's conversation.
    func seeResult(_ id: UUID) {
        guard let run = together.run(of: id) else { return }
        guard !selectedSessions.contains(id), let project = project(record(id)?.project), project.conversation != id else { compare(run.id); return }
        ProjectDesk.shared.results.insert(id)
        openChat(id, in: project)
        Task { await readSeat(id) }
    }

    // MARK: Taking a conversation off the list

    /// What the person is asked before a conversation goes whose copy is still there.
    struct Leaving: Identifiable, Equatable {
        let id: UUID
        let title: String
        let answer: CopyWords.Answer
        /// What was found then. nil: Lanes couldn't look.
        let losses: [ProjectCopy.Loss]?
    }

    /// Takes a conversation off the list. One with a copy of its own is asked about first: what's in that, and whether it goes too.
    func askToRemove(_ id: UUID) {
        guard let run = together.run(of: id), let seat = run[seat: id], seat.hasCopy, let root = seat.copy?.root ?? seat.root, FileManager.default.fileExists(atPath: root) else { removeFromList(id); return }
        Task {
            await readSeat(id)
            let environment = makerEnvironment, project = (run.folder as NSString).lastPathComponent, now = together.run(of: id)
            var losses: [ProjectCopy.Loss]?, branch = ""
            if let copy = try? await copy(of: seat, in: run) { (losses, branch) = (try? await ProjectCopy.losses(of: copy, environment: environment), copy.branch) }
            let answer = CopyWords.removing(from: project, place: paths.displayPath(root), branch: branch, work: now?.hasWork(id) == true ? now?[seat: id]?.sum?.files ?? 0 : 0, losses: losses)
            guard record(id) != nil else { return }
            ProjectDesk.shared.leaving = Leaving(id: id, title: title(of: id), answer: answer, losses: losses)
        }
    }

    /// Both go: the conversation from the list, and its copy from the disk. When there's more in that by now than was said, it's asked again.
    func removeWithCopy(_ leaving: Leaving) async {
        let id = leaving.id
        guard let run = together.run(of: id), let seat = run[seat: id], let copy = try? await copy(of: seat, in: run), let losses = try? await ProjectCopy.losses(of: copy, environment: makerEnvironment) else {
            banner = "Lanes couldn't look into the copy of “\(title(of: id))”, so it's all still there."
            return
        }
        guard losses == leaving.losses || leaving.losses == nil else { askToRemove(id); return }
        await remove(.init(copies: [.init(id: id, losses: losses)]), of: run)
        guard together.run(run.id)?[seat: id]?.isRemoved == true else {
            banner = "The copy of “\(title(of: id))” is still there. " + (together.trouble[run.id]?.problem.localizedDescription ?? "Something changed in it just now.")
            (together.trouble[run.id], together.leaving[run.id]) = (nil, nil)
            return
        }
        banner = together.said[run.id]
        removeFromList(id)
    }

    // MARK: Every copy there is

    /// A copy of one of the person's projects, as Settings lists it.
    struct FoundCopy: Identifiable, Equatable {
        let copy: ProjectCopy
        /// Its conversation, while that's in the list.
        var chat: UUID?
        /// What that was called, and who had it, when that's still known.
        var title: String?
        var maker: Maker?
        var size: Int64?
        /// What removing it would lose. nil until that's been looked at, or when it can't be.
        var losses: [ProjectCopy.Loss]?
        /// How many files were changed there that the project doesn't have.
        var work: Int?
        var looked = false
        var id: UUID { copy.id }
    }

    /// Every copy Lanes looks after, in the projects it knows of: those nothing in the window shows any more first.
    func findCopies() async -> [FoundCopy] {
        var known: [String: (UUID?, String?, Maker?)] = [:]
        for left in together.left { if let root = left.copy?.root ?? left.root { known[root] = (nil, left.title, left.maker) } }
        for run in together.runs { for seat in run.seats { if let root = seat.copy?.root ?? seat.root { known[root] = record(seat.id) == nil ? (nil, run.task, seat.pick.maker) : (seat.id, title(of: seat.id), maker(of: seat.id)) } } }
        let folders = Set(together.left.map(\.folder) + together.runs.map(\.folder) + records.map { CopyFolder.project(of: $0.folder) } + (projects ?? []).flatMap(\.folders)), environment = makerEnvironment
        let copies = await Task.detached(priority: .userInitiated) {
            var found: [ProjectCopy] = [], roots = Set<String>()
            for folder in folders.sorted() where Worktree.isPossible(in: URL(fileURLWithPath: folder)) {
                for copy in (try? await ProjectCopy.all(of: URL(fileURLWithPath: folder, isDirectory: true), environment: environment)) ?? [] where FileManager.default.fileExists(atPath: copy.root) && roots.insert(copy.root).inserted { found.append(copy) }
            }
            return found
        }.value
        together.keepLeft(copies.map(\.root))
        return copies.map { copy in
            let (chat, title, maker) = known[copy.root] ?? (nil, nil, nil)
            return FoundCopy(copy: copy, chat: chat, title: title, maker: maker)
        }.sorted { ($0.chat == nil ? 0 : 1, $1.copy.made) < ($1.chat == nil ? 0 : 1, $0.copy.made) }
    }

    /// Its size, and what's in it that nothing else has.
    func looked(at found: FoundCopy) async -> FoundCopy {
        var found = found
        found.losses = try? await ProjectCopy.losses(of: found.copy, environment: makerEnvironment)
        found.work = (try? await ProjectCopy.result(of: found.copy, environment: makerEnvironment)).map { $0.isKept || $0.isThere ? 0 : $0.files.count }
        found.size = await ProjectCopy.size(at: found.copy.root)
        found.looked = true
        return found
    }

    /// Removes a copy from the list in Settings, once the person has seen what goes with it. Says what became of it.
    func remove(_ found: FoundCopy) async -> String {
        if let chat = found.chat, let run = together.run(of: chat) {
            guard !isBusy(chat) else { return "“\(title(of: chat))” is at work in it now." }
            await remove(.init(copies: [.init(id: chat, losses: found.losses ?? [])]), of: run)
            defer { (together.trouble[run.id], together.leaving[run.id]) = (nil, nil) }
            if together.run(run.id)?[seat: chat]?.isRemoved == true { return together.said[run.id] ?? "Removed 1 copy." }
            return together.trouble[run.id]?.problem.localizedDescription ?? "Something changed in it just now, so it's still there. Look again."
        }
        do {
            let now = try await ProjectCopy.losses(of: found.copy, environment: makerEnvironment)
            guard now == found.losses ?? [] else { return "Something changed in it just now, so it's still there. Look again." }
            let removed = try await ProjectCopy.remove(found.copy, losing: now.isEmpty ? [] : .work, environment: makerEnvironment)
            return "Removed 1 copy." + (removed.saved.map { " Git still has what was in it for about two weeks (\($0.prefix(9)))." } ?? "") + (removed.branchLeft.map { " What was committed is still on \($0)." } ?? "")
        } catch { return error.localizedDescription }
    }
}
