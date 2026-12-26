import AppKit
import LanesCore

/// One task that several agents have: how each is doing, what came of it, and the result the person keeps.
extension AppModel {
    // MARK: What shows

    /// The task whose conversations are open now, and nothing else (but someone asked beside one of them).
    var togetherShown: TogetherRun? {
        guard let first = selectedSessions.first, let run = together.run(of: first) ?? record(first)?.beside.flatMap(together.run(of:)),
              selectedSessions.allSatisfy({ run[seat: $0] != nil || record($0)?.beside.map { run[seat: $0] != nil } == true }) else { return nil }
        return run
    }

    /// The task the bar over the conversations is about. A project's chat has its own bar, until its result is looked at.
    var togetherOnBar: TogetherRun? {
        togetherShown.flatMap { run in run.seats.count > 1 || together.comparing == run.id || record(run.seats[0].id)?.project == nil ? run : nil }
    }

    /// Its conversations that are still in the list.
    func open(seats run: TogetherRun) -> [TogetherRun.Seat] { run.seats.filter { record($0.id) != nil } }

    /// Those, and the ones that couldn't start: the person hears about them too.
    func shown(seats run: TogetherRun) -> [TogetherRun.Seat] { run.seats.filter { record($0.id) != nil || $0.problem != nil } }

    /// All of a task's conversations, side by side.
    func showTogether(_ id: UUID) {
        guard let run = together.run(id) else { return }
        together.comparing = nil
        selectedSessions = open(seats: run).map(\.id)
        (filledPane, settingsPart) = (nil, nil)
        focusedPane = selectedSessions.first
        markSeen()
    }

    /// One of them, in the whole window, with its box ready to write in.
    func showSeat(_ id: UUID) {
        guard let run = together.run(of: id) else { return }
        // A project's chat, beside its conversation: that's where its box is.
        if !selectedSessions.contains(id), let project = project(record(id)?.project), project.conversation != id {
            ProjectDesk.shared.results.remove(id)
            openChat(id, in: project)
            chat(id).focusRequests += 1
            return
        }
        showTogether(run.id)
        if selectedSessions.count > 1 { filledPane = id; focusedPane = id }
        chat(id).focusRequests += 1
    }

    /// What came of it, one beside the other.
    func compare(_ id: UUID) {
        guard let run = together.run(id) else { return }
        if togetherShown?.id != id { showTogether(id) }
        if let chosen = together.chosen[id], run[seat: chosen] != nil {} else { together.chosen[id] = run.kept?.seat ?? open(seats: run).first { state($0) == .done }?.id ?? open(seats: run).first?.id }
        together.comparing = id
        together.said[id] = nil
        markSeen()
        for seat in open(seats: run) { Task { await readSeat(seat.id) } }
    }

    /// One that has it alone can have changed hands since.
    func name(of seat: TogetherRun.Seat, in run: TogetherRun) -> String { run.seats.count == 1 && record(seat.id) != nil ? maker(of: seat.id).name : name(of: seat.pick, among: run.seats.map(\.pick)) }

    // MARK: How each is doing

    func state(_ seat: TogetherRun.Seat) -> SeatState {
        if let problem = seat.problem { return .failed(problem) }
        switch activity(of: seat.id) {
        case .working: return isMakingCopy(seat.id) || crew.sessions[seat.id]?.state == .starting && maker(of: seat.id) != .claude ? .starting : .working
        case .needsYou("Needs sign-in"): return .signedOut
        case .needsYou(let what): return .asks(what)
        case .unseen, .idle, .stopped: break
        }
        if chats[seat.id]?.hasWaiting == true, isRunning(seat.id) { return .starting }
        switch seat.end {
        case .answered?: return .done
        case .interrupted?: return .stopped
        case .failed(let words)?: return .failed(words)
        case nil: break
        }
        if let session = terminals[seat.id], maker(of: seat.id) == .claude, !session.stoppedByLanes, case .exited(let code) = session.runState, code != 0 { return .failed("Claude Code quit. Its terminal (⌥⌘T) shows why.") }
        if seat.hasBegun { return crew.sessions[seat.id]?.problem.map(SeatState.failed) ?? .cut }
        return isRunning(seat.id) && !drafts.has(seat.id) ? .starting : .unsent
    }

    /// How long it has been at it, now.
    func took(_ seat: TogetherRun.Seat, at now: Date = Date()) -> Int { Int(seat.took + (seat.since.map { max(0, now.timeIntervalSince($0)) } ?? 0)) }

    /// None of them is at it any more.
    func isSettled(_ run: TogetherRun) -> Bool { !(together.run(run.id) ?? run).seats.contains { state($0).isUnderWay } }

    /// Something changed in a conversation: if it's one of a task's, its time and its end are kept here.
    func togetherNews(_ id: UUID) {
        guard !isQuitting, !isMakingCopy(id), let run = together.run(of: id), let before = run[seat: id], before.problem == nil else { return }
        var seat = before, isOver = false
        // Claude Code says itself where it put its copy.
        if seat.copy == nil, let path = reports[id]?.worktreePath { seat.root = path }
        switch activity(of: id) {
        case .working:
            // Its program is only starting: it may still turn out to be signed out.
            guard maker(of: id) == .claude || crew.sessions[id]?.state != .starting else { return }
            seat.begin()
            if run.kept?.seat == id { together.change(run.id) { $0.kept?.isBehind = true } }
            together.asking.remove(id)
            together.told.remove(run.id)
        case .needsYou:
            seat.pause()
            if seat.hasBegun { together.asking.insert(id) }
        case .unseen, .idle, .stopped:
            isOver = seat.since != nil || together.asking.remove(id) != nil
            // How it ended is in the conversation; until that's read, this.
            if isOver { seat.finish(.answered) }
        }
        if seat != before { together.change(run.id) { $0[seat: id] = seat } }
        if isOver { Task { await readSeat(id, isOver: true) } } else { sendAfterSignIn(id, seat) }
    }

    /// It was signed out when the task was given, and has signed in since: the task goes now.
    private func sendAfterSignIn(_ id: UUID, _ seat: TogetherRun.Seat) {
        guard !seat.hasBegun, let session = crew.sessions[id], session.state == .ready, !session.needsSignIn, let chat = chats[id], chat.isEmpty, chat.outbox.isEmpty, chat.hasWritten, let run = together.run(of: id),
              chat.draft.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix(run.task) else { return }
        sendWritten(id)
    }

    /// Reads what came of it: its answer from the conversation, its changes from its copy.
    func readSeat(_ id: UUID, isOver: Bool = false) async {
        // What's being read now may have begun before the latest change.
        if let now = together.reading[id] { await now.value }
        let task = Task { await look(at: id, isOver: isOver) }
        together.reading[id] = task
        await task.value
        if together.reading[id] == task { together.reading[id] = nil }
    }

    private func look(at id: UUID, isOver: Bool) async {
        guard let run = together.run(of: id), run[seat: id]?.problem == nil, record(id) != nil else { return }
        var result = SeatResult()
        // Claude Code writes the end of its answer a moment after it says it's done.
        for look in 0..<(isOver ? 6 : 1) {
            if look > 0 { try? await Task.sleep(nanoseconds: 400_000_000) }
            let items = await allItems(id)
            result.answer = await Task.detached { TogetherAnswer.read(items) }.value
            if result.answer.end != nil || maker(of: id) != .claude { break }
        }
        if let seat = together.run(of: id)?[seat: id], seat.hasCopy {
            do {
                let outcome = try await lookAtCopy(of: seat, in: run)
                result.files = outcome.files.map { file in
                    var was: String?
                    if case .renamed(let from) = file.what { was = from }
                    return SeatFile(path: file.path, added: file.added, removed: file.removed, isNew: file.what == .made, isDeleted: file.what == .deleted, isBinary: file.isBinary, was: was, change: file.change)
                }
            } catch { if seat.hasBegun { result.problem = error.localizedDescription } }
        } else {
            // Without a copy to look at (any more), its own steps say what it changed.
            let root = (seat(run, id)?.copy?.folder ?? run.folder) + "/"
            result.files = result.answer.changes.map { SeatFile(path: $0.path.hasPrefix(root) ? String($0.path.dropFirst(root.count)) : $0.path, added: $0.added, removed: $0.removed, isNew: $0.isNew, change: $0) }
        }
        together.set(result, of: id)
        guard isOver, let seat = together.run(of: id)?[seat: id], seat.since == nil, seat.end != nil else { return }
        together.change(run.id) { $0[seat: id]?.end = result.answer.end ?? crew.sessions[id]?.problem.map(TogetherRun.End.failed) ?? .interrupted }
        if let run = together.run(run.id), isSettled(run) { tellSettled(run) }
    }

    /// What's in its copy now, against what's in the project.
    @discardableResult
    func lookAtCopy(of seat: TogetherRun.Seat, in run: TogetherRun) async throws -> ProjectCopy.Outcome {
        let id = seat.id, copy = try await copy(of: seat, in: run), before = together.run(run.id)?.kept?.what.id
        var outcome = try await ProjectCopy.result(of: copy, environment: makerEnvironment)
        // Brought in or taken out in the meantime: what was seen can be from before that.
        if together.busy == id || together.run(run.id)?.kept?.what.id != before {
            while together.busy == id { try? await Task.sleep(nanoseconds: 100_000_000) }
            outcome = try await ProjectCopy.result(of: copy, environment: makerEnvironment)
        }
        together.change(run.id) {
            $0[seat: id]?.sum = .init(files: outcome.files.count, added: outcome.added, removed: outcome.removed, made: outcome.made.isEmpty ? nil : Array(outcome.made.prefix(4)), isThere: outcome.isThere ? true : nil)
            // It may have gone on without changing anything more.
            if $0.kept?.seat == id { $0.kept?.isBehind = !outcome.isKept && !outcome.isThere }
        }
        return outcome
    }

    private func seat(_ run: TogetherRun, _ id: UUID) -> TogetherRun.Seat? { (together.run(run.id) ?? run)[seat: id] }

    /// Its copy, looked after by Lanes from here on when Claude Code made it.
    func copy(of seat: TogetherRun.Seat, in run: TogetherRun) async throws -> ProjectCopy {
        if let copy = seat.copy { return copy }
        guard let root = seat.root else { throw ProjectCopy.Problem.cannot("It has no copy of its own.") }
        let copy = try await ProjectCopy.claim(at: URL(fileURLWithPath: root, isDirectory: true), project: URL(fileURLWithPath: run.folder, isDirectory: true), environment: makerEnvironment)
        together.change(run.id) { $0[seat: seat.id]?.copy = copy }
        return copy
    }

    /// Where a conversation really works: Claude Code goes into the copy it makes by itself.
    func ownCopy(of id: UUID) -> URL? {
        guard let run = together.run(of: id), let seat = run[seat: id], !seat.isRemoved, let root = seat.copy?.folder ?? seat.root, FileManager.default.fileExists(atPath: root) else { return nil }
        return URL(fileURLWithPath: root, isDirectory: true)
    }

    // MARK: Telling the person

    /// Each of several at one task isn't worth a notification of its own: there's one when they're all done.
    func endsTogether(_ id: UUID) -> Bool { together.run(of: id).map { $0.seats.count > 1 } ?? false }

    private func tellSettled(_ run: TogetherRun) {
        guard run.seats.count > 1, together.told.insert(run.id).inserted else { return }
        let seats = open(seats: run)
        guard preferences.notifyFinished, let last = seats.last, seats.map(\.took).max() ?? 0 > worthSaying, !seats.contains(where: { isFrontmost($0.id) }) else { return }
        let done = seats.filter { state($0) == .done }.count
        let words = done == seats.count ? (done == 2 ? "Both are done." : "All \(done) are done.") : "\(done) of \(seats.count) are done."
        Notifier.shared.notify(title: words, body: Redaction.text(String(run.task.prefix(160))), session: last.id, sound: preferences.notifySound)
    }

    // MARK: Going on

    func stopAll(_ run: TogetherRun) { for seat in run.seats where state(seat).isUnderWay { interrupt(seat.id) } }

    /// One that was cut off, stopped or failed carries on from where it was; one that never got the task gets it now.
    func carryOn(_ seat: TogetherRun.Seat) {
        if chat(seat.id).hasWritten, !seat.hasBegun { sendWritten(seat.id); return }
        sendMessage((state(seat) == .cut ? "Lanes was closed while you were working. " : "") + "Carry on from where you were.", to: seat.id)
    }

    /// "Here is how the others did it": in one agent's box, with their answers and changes as files. It goes when the person sends it.
    func mix(_ run: TogetherRun, into id: UUID) async {
        guard let seat = run[seat: id], record(id) != nil else { return }
        let folder = paths.togetherDirectory.appendingPathComponent(run.id.uuidString, isDirectory: true)
        var others: [TogetherWords.Other] = [], files: [URL] = []
        for other in open(seats: run) where other.id != id {
            await readSeat(other.id)
            guard let result = together.results[other.id], !result.answer.words.isEmpty || !result.files.isEmpty else { continue }
            others.append(.init(name: name(of: other, in: run), answer: result.answer, changes: result.files.map { ($0.path, $0.added, $0.removed, $0.change) }))
        }
        guard !others.isEmpty else { passingNote("The others have nothing to show yet."); return }
        do {
            try AppPaths.ensurePrivateDirectory(folder)
            for other in others {
                let file = folder.appendingPathComponent(other.name.replacingOccurrences(of: "/", with: "-") + ".md")
                try PrivateFile.write(Data(TogetherWords.report(other, task: run.task).utf8), to: file)
                files.append(file)
            }
        } catch { banner = "Lanes couldn't write down how the others did it: \(error.localizedDescription)"; return }
        write(TogetherWords.mix(others, changesFiles: run.place != .answers), files: files, to: seat.id)
    }

    /// Its result doesn't fit into the project: it gets the project's files to put the two together. In its box, to be sent.
    func sortOut(_ blocked: [ProjectCopy.Blocked], _ run: TogetherRun, _ id: UUID) async {
        guard let seat = run[seat: id], let copy = try? await copy(of: seat, in: run) else { return }
        let seen = ProjectCopy.Seen(blocked.map(\.path), in: copy.project, copy: copy.root)
        // As they are now, in a place of their own: the project's can change before it reads them, and nobody but the person writes in those.
        let folder = paths.togetherDirectory.appendingPathComponent("\(run.id.uuidString)/project", isDirectory: true)
        var files: [URL] = []
        do {
            for one in blocked where one.why != .missing && one.why != .place {
                let file = folder.appendingPathComponent(one.path)
                guard let theirs = ProjectCopy.version(of: one.path, in: copy.project) else { continue }
                try AppPaths.ensurePrivateDirectory(file.deletingLastPathComponent())
                try PrivateFile.write(theirs, to: file)
                files.append(file)
            }
        } catch { banner = "Lanes couldn't take your version of the files along: \(error.localizedDescription)"; return }
        together.change(run.id) { $0.shown[id.uuidString] = seen }
        together.trouble[run.id] = nil
        write(TogetherWords.sortOut(blocked), files: files, to: id)
    }

    private func write(_ words: String, files: [URL], to id: UUID) {
        let chat = chat(id)
        chat.draft = chat.draft.isEmpty ? words : chat.draft + "\n\n" + words
        chat.files += files.filter { !chat.files.contains($0) }
        showSeat(id)
    }

    // MARK: Keeping one

    /// Lanes, or the Mac, stopped while a result was being brought in: what's half done is put right as Lanes opens.
    func mendProjects() {
        let folders = Set(together.runs.filter { $0.place == .copies }.map(\.folder)), environment = makerEnvironment
        guard !folders.isEmpty else { return }
        Task.detached(priority: .utility) { [weak self] in
            for folder in folders where FileManager.default.fileExists(atPath: folder) {
                let project = URL(fileURLWithPath: folder, isDirectory: true)
                try? await ProjectCopy.mend(project, environment: environment)
                await ProjectCopy.clearUnfinished(in: project, environment: environment)
                if let found = try? await ProjectCopy.brought(into: project, environment: environment) { await self?.know(found) }
            }
            await self?.lookAtCopies()
        }
    }

    /// One was brought in, and Lanes ended before it was written down here that it was.
    private func know(_ found: [ProjectCopy.Kept]) {
        for run in together.runs where together.busy == nil {
            let known = run.kept?.all ?? []
            guard let new = found.last(where: { kept in !kept.files.isEmpty && !known.contains { $0.id == kept.id } && run.seats.contains { $0.copy?.id == kept.copy.id } }),
                  let seat = run.seats.first(where: { $0.copy?.id == new.copy.id }), run.kept.map({ $0.seat == seat.id }) ?? true else { continue }
            together.change(run.id) { $0.kept = .init(seat: seat.id, all: known + [new]) }
            together.mark(seat.id, isIn: true)
        }
    }

    /// Brings one agent's changes into the project, uncommitted; the one that was kept before goes out first.
    /// All of it or nothing, and what's in the way is named.
    func keep(_ id: UUID) async {
        guard let run = together.run(of: id), let seat = run[seat: id], together.busy == nil, !state(seat).isUnderWay else { return }
        // It began from another chat's work: that goes in first, and each can be taken out again by itself.
        if let from = seat.from?.chat, together.run(of: from)?.hasWork(from) == true, record(from) != nil {
            await keep(from)
            guard together.run(of: from)?.isIn(from) == true else {
                together.trouble[run.id] = .init(seat: id, problem: .cannot("It began from the work of “\(title(of: from))”, which has to go in first, and that \(isBusy(from) ? "one is at work now" : "doesn't fit yet")."), first: from)
                return
            }
        }
        together.busy = id
        (together.trouble[run.id], together.said[run.id]) = (nil, nil)
        defer { together.busy = nil }
        let environment = makerEnvironment
        var undoing = false
        do {
            let copy = try await copy(of: seat, in: run)
            // Its agent has put the two together only if it was asked to.
            var seen = run.shown[id.uuidString]
            if let shown = seen, !TogetherWords.isAsked(toSortOut: shown, await allItems(id)) { seen = nil }
            // Another one's result goes out first. This one's own stays, and what's new since then is added to it.
            let others = run.kept.flatMap { $0.seat == id ? nil : $0 }, mine = run.kept?.seat == id ? run.kept?.all ?? [] : []
            undoing = others != nil
            var out: [ProjectCopy.Kept] = []
            if let others { out = try await takeOut(others, of: run.id, environment) }
            undoing = false
            do {
                let kept = try await ProjectCopy.keep(copy, in: URL(fileURLWithPath: copy.project, isDirectory: true),
                                                         // The one it began from can't go in by itself any more: its work comes along.
                                                         since: together.run(of: id)?[seat: id]?.from.flatMap { $0.isIn || together.run(of: $0.chat)?.isIn($0.chat) == true ? nil : $0.start }, knowing: seen, environment: environment)
                together.change(run.id) { $0.kept = .init(seat: id, all: kept.files.isEmpty && !mine.isEmpty ? mine : mine + [kept]) }
                if let others { together.mark(others.seat, isIn: false) }
                together.mark(id, isIn: true)
                broughtIn(id)
            } catch {
                // This one doesn't fit: the one from before goes back in.
                if let others { await putBack(out, others, of: run.id, environment) }
                throw error
            }
            together.chosen[run.id] = id
        } catch { together.trouble[run.id] = .init(seat: undoing ? run.kept?.seat ?? id : id, problem: error as? ProjectCopy.Problem ?? .cannot(error.localizedDescription), undoing: undoing) }
    }

    /// Takes out all of what was brought in, the last first, or nothing. What's still in is written down after each step, in
    /// case Lanes ends in between. Returns what puts it back, in the order that has to go.
    private func takeOut(_ kept: TogetherRun.Kept, of run: UUID, _ environment: [String: String]) async throws -> [ProjectCopy.Kept] {
        var out: [ProjectCopy.Kept] = []
        do {
            for one in kept.all.reversed() {
                out.insert(try await ProjectCopy.undo(one, environment: environment), at: 0)
                together.change(run) { $0.kept = .init(seat: kept.seat, all: kept.all.dropLast(out.count)) }
            }
        } catch {
            if !out.isEmpty { await putBack(out, kept, of: run, environment) }
            throw error
        }
        return out
    }

    private func putBack(_ out: [ProjectCopy.Kept], _ kept: TogetherRun.Kept, of run: UUID, _ environment: [String: String]) async {
        // Those have new names now: what takes them out again is what's remembered.
        var now = kept.all.dropLast(out.count) as [ProjectCopy.Kept]
        for one in out { if let back = try? await ProjectCopy.undo(one, environment: environment) { now.append(back) } }
        together.change(run) {
            $0.kept = .init(seat: kept.seat, all: now)
            $0.kept?.isBehind = kept.isBehind
        }
    }

    /// Takes out what was brought in last, and puts back what was there. What this one's chat brought in before that stays.
    func undoKept(_ run: TogetherRun) async {
        guard let kept = run.kept, together.busy == nil else { return }
        together.busy = kept.seat
        (together.trouble[run.id], together.said[run.id]) = (nil, nil)
        defer { together.busy = nil }
        let whose = run[seat: kept.seat].map { name(of: $0, in: run) + "'s" } ?? "Its"
        do {
            try await ProjectCopy.undo(kept.what, environment: makerEnvironment)
            var before = TogetherRun.Kept(seat: kept.seat, all: kept.earlier ?? [])
            before?.isBehind = true
            together.change(run.id) { $0.kept = before }
            guard before == nil else { together.said[run.id] = "\(whose) latest changes are out again. What was brought in before them is still there."; return }
            together.mark(kept.seat, isIn: false)
            together.said[run.id] = "\(whose) changes are out again. The project is as it was."
        } catch { together.trouble[run.id] = .init(seat: kept.seat, problem: error as? ProjectCopy.Problem ?? .cannot(error.localizedDescription), undoing: true) }
    }

    // MARK: Cleaning up

    /// Looks at what would be lost with these copies. With nothing to lose they go now; otherwise it says what, and waits.
    func leave(_ seats: [TogetherRun.Seat], of run: TogetherRun) async {
        guard together.busy == nil else { return }
        (together.trouble[run.id], together.said[run.id]) = (nil, nil)
        guard let leaving = await looking(at: seats, of: run) else { return }
        // Committed there, it isn't lost with the copy. It still isn't in the project, which is said before and not after.
        if leaving.isEmpty, !seats.contains(where: { together.run(run.id)?.hasWork($0.id) == true }) { await remove(leaving, of: run) } else { together.leaving[run.id] = leaving }
    }

    private func looking(at seats: [TogetherRun.Seat], of run: TogetherRun) async -> Together.Leaving? {
        var copies: [Together.Leaving.Copy] = []
        for seat in seats where seat.hasCopy {
            do { copies.append(.init(id: seat.id, losses: try await ProjectCopy.losses(of: try await copy(of: seat, in: run), environment: makerEnvironment))) } catch {
                // Someone removed its folder already.
                if let root = seat.copy?.root ?? seat.root, !FileManager.default.fileExists(atPath: root) { copies.append(.init(id: seat.id, losses: [])); continue }
                together.trouble[run.id] = .init(seat: seat.id, problem: error as? ProjectCopy.Problem ?? .cannot(error.localizedDescription))
                return nil
            }
        }
        return copies.isEmpty ? nil : .init(copies: copies)
    }

    /// Removes them, once the person has seen what goes with them. Their conversations stay, to read.
    func remove(_ leaving: Together.Leaving, of run: TogetherRun) async {
        guard together.busy == nil, let first = leaving.copies.first else { return }
        together.busy = first.id
        defer { together.busy = nil }
        for copy in leaving.copies {
            guard await close(copy.id) else {
                together.trouble[run.id] = .init(seat: copy.id, problem: .cannot("\(maker(of: copy.id).program) didn't stop in this copy, so it's still there."))
                return
            }
        }
        // They may have gone on after it was said: then what's lost is said again.
        let now = await looking(at: run.seats.filter { seat in leaving.copies.contains { $0.id == seat.id } }, of: run)
        guard let now else { together.leaving[run.id] = nil; return }
        guard now == leaving else { together.leaving[run.id] = now; return }
        together.leaving[run.id] = nil
        var saved: [String] = [], branches: [String] = [], gone = 0
        for copy in leaving.copies {
            guard let seat = together.run(run.id)?[seat: copy.id] else { continue }
            do {
                if let itsCopy = seat.copy {
                    let removed = try await ProjectCopy.remove(itsCopy, losing: copy.losses.isEmpty ? [] : .work, environment: makerEnvironment)
                    if let commit = removed.saved { saved.append(String(commit.prefix(9))) }
                    if let branch = removed.branchLeft { branches.append(branch) }
                }
                gone += 1
                together.change(run.id) { $0[seat: copy.id]?.isRemoved = true }
            } catch { together.trouble[run.id] = .init(seat: copy.id, problem: error as? ProjectCopy.Problem ?? .cannot(error.localizedDescription)); break }
        }
        guard gone > 0 else { return }
        together.said[run.id] = (gone == 1 ? "Removed 1 copy." : "Removed \(gone) copies.") + (saved.isEmpty ? "" : " Git still has what was in \(gone == 1 ? "it" : "them") for about two weeks (\(saved.joined(separator: ", "))).")
            + (branches.isEmpty ? "" : " What was committed is still on \(branches.joined(separator: " and ")).")
    }

    /// Its program ends, so that nothing works in the copy any more.
    private func close(_ id: UUID) async -> Bool {
        if maker(of: id) == .claude { return await closeClaude(id) }
        guard let session = crew.sessions[id], session.isOpen else { return true }
        session.interrupt()
        await session.close()
        return true
    }
}
