import SwiftUI
import AppKit
import LanesCore

/// What there is to say about a chat's work now, and what can be done about it: the same in the project's list,
/// on the chat's card in the conversation, and over its writing box.
struct WorkNotice: Equatable {
    enum Kind { case quiet, busy, waiting, good, caution }
    enum Action: Hashable { case bringIn(more: Bool), see, undo, sortOut, tryAgain, removeCopy, removeNow, keepCopy, close, open(UUID) }
    var kind = Kind.quiet
    var words: String
    var detail: String?
    /// Counted beside the words.
    var sum: TogetherRun.Seat.Sum?
    var actions: [Action] = []
}

extension AppModel {
    func keepsCopy(_ id: UUID) -> Bool { together.run(of: id)?[seat: id]?.hasCopy == true }

    /// nil when there's nothing worth a line: it's at work, or has changed nothing yet.
    func workNotice(_ id: UUID) -> WorkNotice? {
        guard let record = record(id), record.project != nil, let work = work(of: id) else { return nil }
        let run = together.run(of: id), folder = run.map { ($0.folder as NSString).lastPathComponent } ?? URL(fileURLWithPath: record.folder).folderName
        // Lanes' own folder for a project that has none of the person's.
        let project = isProjectsOwn(run?.folder ?? record.folder) ? "the project" : folder
        if isMakingCopy(id) { return .init(kind: .busy, words: "Making its own copy of \(project)…") }
        if let run {
            if let trouble = together.trouble[run.id], trouble.seat == id { return notice(trouble, project) }
            if let leaving = together.leaving[run.id] {
                let losses = leaving.copies.flatMap(\.losses)
                if losses.isEmpty, case .waits(let copy, let sum, _) = work {
                    return .init(kind: .caution, words: "Its work isn't in \(project) yet: \(sum.words).", detail: "It's committed, so it stays on the branch \(copy.branch) without the copy. This chat can only be read then.", actions: [.removeNow, .keepCopy])
                }
                return .init(kind: .caution, words: "This isn't in \(project), and goes with the copy:", detail: losses.map(\.words).joined(separator: "; ").capitalizedFirst + ". " + ProjectCopy.after(losses), actions: [.removeNow, .keepCopy])
            }
            if together.busy == id { return .init(kind: .busy, words: run.kept == nil ? "Bringing it in…" : "One moment…") }
        }
        guard !isBusy(id), run?[seat: id].map({ state($0).isUnderWay }) != true else { return nil }
        let said = run.flatMap { together.said[$0.id] }
        switch work {
        case .folder(let why):
            // In a project without a folder of the person's, that's only worth saying before the chat begins.
            if project == "the project", chats[id]?.isEmpty == false { return nil }
            return .init(words: "Works in \(project == "the project" ? "the project's own folder" : "\(project) itself"), not in a copy: \(why.words).")
        case .toCopy:
            let from = run?[seat: id]?.from
            return .init(words: from.map { "Begins with everything “\($0.title)” has done, in a copy of its own." } ?? "Gets its own copy of \(project) with your first message.")
        case .copy:
            if let said { return .init(words: said) }
            if let made = run?[seat: id]?.sum?.made { return .init(words: "\(CopyWords.list(made)) \(made.count == 1 ? "is" : "are") only in its copy: git ignores \(made.count == 1 ? "it" : "them").") }
            // What it doesn't have of the project, while it has done nothing yet.
            let notes = run?[seat: id]?.copy?.notes.map(\.words) ?? []
            return notes.isEmpty ? nil : .init(words: notes.joined(separator: " "))
        case .waits(_, let sum, let isMore):
            let from = run?[seat: id]?.from.flatMap { $0.isIn ? nil : $0.title }
            if isMore, sum.files == 0 { return .init(kind: .waiting, words: "It has taken back what was brought in.", detail: said, actions: [.bringIn(more: true)]) }
            return .init(kind: .waiting, words: isMore ? "It went on after its work was brought in." : "Not in \(project) yet", detail: from.map { "It began from “\($0)”, which goes in with it." } ?? said, sum: sum, actions: [.bringIn(more: isMore), .see])
        case .isIn(let copy):
            guard copy != nil else { return .init(kind: .good, words: "In \(project). Its copy was removed, so this chat can only be read now.", detail: said, actions: [.undo]) }
            guard let kept = run?.kept?.what else { return .init(kind: .good, words: "\(project == "the project" ? "The project" : project) has all of it, as it is in the copy.", detail: said, actions: [.removeCopy, .see]) }
            let notes = [run?[seat: id]?.from.flatMap { together.run(of: $0.chat)?.isIn($0.chat) == true ? "“\($0.title)”, which it began from, is in too." : nil }, !kept.joined.isEmpty ? "You had changed \(kept.joined.prefix(2).joined(separator: ", ")) too: both are in." : nil, !kept.leftOut.isEmpty ? "Not brought along: \(kept.leftOut.prefix(2).joined(separator: ", "))." : nil,
                         (run?[seat: id]?.sum?.made).map { "\(CopyWords.list($0)) stayed in its copy: git ignores \($0.count == 1 ? "it" : "them")." }].compactMap { $0 }
            return .init(kind: .good, words: "In \(project) now. Nothing is committed.", detail: notes.isEmpty ? said : notes.joined(separator: " "), actions: [.undo, .removeCopy, .see])
        case .removed: return .init(words: "Its copy was removed, so this chat can only be read now.", detail: said)
        }
    }

    private func notice(_ trouble: Together.Trouble, _ project: String) -> WorkNotice {
        guard case .inTheWay(let files) = trouble.problem else { return .init(kind: .caution, words: trouble.problem.localizedDescription, actions: (trouble.first.map { [.open($0)] } ?? []) + [.close]) }
        let detail = files.prefix(2).map(\.words).joined(separator: " ") + (files.count > 2 ? " And \(files.count - 2) more." : "")
        return trouble.undoing ? .init(kind: .caution, words: "This can't be taken out any more, so nothing was changed.", detail: detail, actions: [.close])
            : .init(kind: .caution, words: "This doesn't fit into \(project) as it is now, so nothing was changed.", detail: detail, actions: [.sortOut, .tryAgain, .close])
    }

    func act(_ action: WorkNotice.Action, on id: UUID) async {
        guard let run = together.run(of: id), let seat = run[seat: id] else { return }
        switch action {
        case .bringIn, .tryAgain: await keep(id)
        case .see: seeResult(id)
        case .undo: await undoKept(run)
        case .sortOut: if case .inTheWay(let files)? = together.trouble[run.id]?.problem { await sortOut(files, run, id) }
        case .removeCopy:
            await leave([seat], of: run)
            // What it says is said where the chat shows.
            if together.leaving[run.id] != nil, !selectedSessions.contains(id), let project = project(record(id)?.project), shownProject?.id != project.id { openChat(id, in: project) }
        case .removeNow: if let leaving = together.leaving[run.id] { await remove(leaving, of: run) }
        case .keepCopy: together.leaving[run.id] = nil
        case .close: together.trouble[run.id] = nil
        case .open(let chat): if let project = project(record(chat)?.project), project.conversation != chat { openChat(chat, in: project) } else { show(chat) }
        }
    }
}

/// That notice, in one of the places a chat shows in.
struct ChatWorkNote: View {
    enum Place { case list, card, chat }
    @Environment(AppModel.self) private var model
    let id: UUID
    let place: Place

    var body: some View {
        if let notice = notice, shows(notice) {
            let buttons = HStack(spacing: place == .chat ? 8 : 6) { ForEach(notice.actions, id: \.self) { button($0, notice) } }.fixedSize()
            Group {
                if place == .chat, notice.kind == .quiet || notice.kind == .busy { words(notice).padding(.horizontal, 4) } else if place == .chat {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) { words(notice, wide: true); Spacer(minLength: 8); buttons }
                        VStack(alignment: .leading, spacing: 8) { words(notice); buttons }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 8)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        if notice.kind != .waiting || notice.detail != nil { words(notice) }
                        buttons
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .disabled(model.together.busy != nil)
            .accessibilityElement(children: .contain).accessibilityLabel("Its work")
        }
    }

    private var notice: WorkNotice? {
        var notice = model.workNotice(id)
        // In the chat, what its steps changed is counted right above, with the way to every line.
        if place == .chat, !model.chat(id).changes.isEmpty { notice?.sum = nil; notice?.actions.removeAll { $0 == .see } }
        return notice
    }

    private func shows(_ notice: WorkNotice) -> Bool {
        switch place {
        case .chat: true
        case .card: notice.kind != .quiet
        // There the ones that are in are under Done.
        case .list: ![.quiet, .good].contains(notice.kind)
        }
    }

    private func words(_ notice: WorkNotice, wide: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if notice.kind == .busy { Spinner(size: 10, quiet: true) } else if let (symbol, tint) = sign(notice) { Image(systemName: symbol).font(.system(size: 11.5)).foregroundStyle(tint) }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 7) {
                    Text(Redaction.text(notice.words)).foregroundStyle(notice.kind == .quiet || notice.kind == .busy ? AnyShapeStyle(Theme.inkTertiary) : AnyShapeStyle(Theme.ink)).lineLimit(wide ? 1 : notice.kind == .caution ? 5 : 2)
                    if place == .chat, let sum = notice.sum { count(sum) }
                }
                if let detail = notice.detail { Text(Redaction.text(detail)).foregroundStyle(Theme.inkSecondary).lineLimit(wide ? 2 : 4) }
            }
            .lineSpacing(2)
        }
        .font(.system(size: place == .chat ? 12.5 : 12))
    }

    private func count(_ sum: TogetherRun.Seat.Sum) -> some View {
        HStack(spacing: 5) {
            Text(sum.files == 1 ? "1 file" : "\(sum.files) files").foregroundStyle(Theme.inkTertiary)
            LineCounts(added: sum.added, removed: sum.removed)
        }
        .monospacedDigit().lineLimit(1).fixedSize()
    }

    private func sign(_ notice: WorkNotice) -> (String, Theme.Adaptive)? {
        switch notice.kind {
        case .quiet: place == .chat ? ("folder", Theme.inkTertiary) : nil
        case .waiting: place == .chat ? ("tray.and.arrow.down", Theme.inkSecondary) : nil
        case .good: ("checkmark.circle.fill", Theme.good)
        case .caution: ("exclamationmark.triangle.fill", Theme.caution)
        case .busy: nil
        }
    }

    @ViewBuilder private func button(_ action: WorkNotice.Action, _ notice: WorkNotice) -> some View {
        let agent = model.maker(of: id).name, act: () -> Void = { Task { await model.act(action, on: id) } }
        switch action {
        case .bringIn(let more):
            Button(more ? "Bring in what's new" : "Bring it into the project", action: act)
                .buttonStyle(place == .chat ? AnyButtonStyle(PrimaryButtonStyle()) : AnyButtonStyle(QuietButtonStyle(compact: true)))
                .help(more ? "What it did since then goes into the project's folder too, not committed. What you did there stays." : "Its changes go into the project's folder, not committed. You can take them out again.")
        case .see:
            Button(action: act) {
                if place != .chat, let sum = notice.sum { count(sum) } else { Text("See what changed") }
            }
            .buttonStyle(QuietButtonStyle(compact: true)).help("Every file it changed, line by line").accessibilityLabel("See what changed")
        case .undo: Button("Undo", action: act).buttonStyle(QuietButtonStyle(compact: true)).help("Takes its changes out again, and puts back what was there")
        case .sortOut:
            Button("Have it sorted out", action: act).buttonStyle(QuietButtonStyle(compact: true)).help("\(agent) gets your version of these files, to put both together in its copy. You read the message over before it goes.")
        case .tryAgain: Button("Try again", action: act).buttonStyle(QuietButtonStyle(compact: true))
        case .removeCopy: Button("Remove its copy", action: act).buttonStyle(QuietButtonStyle(compact: true)).help("The chat stays, to read. You're told first if anything would be lost.")
        case .removeNow: Button("Remove it", role: .destructive, action: act).buttonStyle(QuietButtonStyle(compact: true))
        case .keepCopy: Button("Keep it", action: act).buttonStyle(QuietButtonStyle(compact: true))
        case .close: Button("Close", action: act).buttonStyle(QuietButtonStyle(compact: true))
        case .open(let chat): Button("Go to that chat", action: act).buttonStyle(QuietButtonStyle(compact: true)).help(model.title(of: chat))
        }
    }
}

/// Over a project's list of chats: the one whose work was just brought in, which is under Done now.
struct JustBroughtIn: View {
    @Environment(AppModel.self) private var model
    let project: LanesProject

    var body: some View {
        if let id = ProjectDesk.shared.brought[project.id], let notice = model.workNotice(id), model.record(id) != nil, [.good, .busy].contains(notice.kind) || model.together.trouble[model.together.run(of: id)?.id ?? id]?.undoing == true {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(model.title(of: id)).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 4)
                    Button { withAnimation(.easeOut(duration: 0.15)) { ProjectDesk.shared.brought[project.id] = nil } } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)) }
                        .buttonStyle(PaneButtonStyle()).help("Close. The chat is under Done.").accessibilityLabel("Close")
                }
                ChatWorkNote(id: id, place: .card)
            }
            .padding(.leading, 12).padding([.trailing, .top], 6).padding(.bottom, 10)
            .background(Theme.bubble, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            .padding(.horizontal, 8).padding(.top, 12).transition(.opacity)
        }
    }
}

/// A chat's work, in its menu.
struct ChatWorkMenu: View {
    @Environment(AppModel.self) private var model
    let record: SessionRecord

    var body: some View {
        if let project = model.project(record.project), let run = model.together.run(of: record.id), let seat = run[seat: record.id], seat.hasCopy, seat.hasBegun {
            let id = record.id, rests = !model.isBusy(id) && model.together.busy == nil
            Menu("Its Work") {
                Button("See What Changed") { model.seeResult(id) }
                if run.kept == nil || run.hasWork(id) { Button(run.kept == nil ? "Bring It Into the Project" : "Bring In What's New") { act(.bringIn(more: run.kept != nil)) }.disabled(!rests || !run.hasWork(id)) }
                if run.kept?.seat == id { Button("Take It Out of the Project") { act(.undo) }.disabled(!rests) }
                Menu("New Chat From It") { NewChatChoices(project: project, from: id) }.disabled(!rests || project.paused || seat.sum?.files ?? 0 == 0)
                if let copy = model.ownCopy(of: id) { Button("Show Its Copy in Finder") { OpenIn.finder(copy) } }
                Divider()
                Button("Remove Its Copy…") { act(.removeCopy) }.disabled(!rests)
            }
        }
    }

    private func act(_ action: WorkNotice.Action) { Task { await model.act(action, on: record.id) } }
}
