import SwiftUI
import AppKit
import LanesCore

/// About a conversation, on a small card under its title: whose it is, where it works and on which
/// branch, its model and mode, how full it is, what it changed and what still runs. With another
/// maker's agent, also how to go on with it outside Lanes. All of it is known already; only the
/// branch is read as the card opens.
struct SessionDetails: View {
    @Environment(AppModel.self) private var model
    let sessionId: UUID
    let onClose: () -> Void
    @State private var branch: String?

    var body: some View {
        let session = model.terminals[sessionId], record = model.record(sessionId), report = model.reports[sessionId]
        let maker = record?.maker ?? .claude, isClaude = record?.kind == .claude && maker == .claude
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 9) {
                if maker != .claude { agent(maker) }
                if let account = (session?.accountId ?? record?.accountId).flatMap(model.account) { whose(account, with: maker) }
                if let folder = model.folder(of: sessionId) { place(folder, report) }
                if let branch = (isClaude ? report?.worktreeBranch : nil) ?? branch {
                    line("Branch") {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(branch).truncationMode(.middle).textSelection(.enabled)
                            if report?.worktree != nil { Text("In its own copy of the project").font(.system(size: 12)).foregroundStyle(Theme.inkSecondary) }
                        }
                    }
                }
                if isClaude { how(report) } else if let record, maker != .claude { how(record) }
                if let record { line("Started") { Text(Self.when(record.createdAt)).help(ConversationDate.full(for: record.createdAt)) } }
                if let record, model.lastActive(record).timeIntervalSince(record.createdAt) > 60 {
                    line("Last active") { Text(Self.when(model.lastActive(record))).help(ConversationDate.full(for: model.lastActive(record))) }
                }
            }
            if isClaude {
                let running = running
                if !running.isEmpty { rule; tasks(running) }
                if let pull = report?.pullRequest { rule; pullRequest(pull) }
                if let record { rule; remote(record) }
            } else if let record, maker != .claude, let own = model.ownId(record) {
                rule
                outside(maker, own)
            }
        }
        .cardInPopover(width: 330)
        .task(id: sessionId) {
            model.readMode(sessionId)
            guard let folder = model.reports[sessionId]?.worktreePath.map({ URL(fileURLWithPath: $0, isDirectory: true) }) ?? model.folder(of: sessionId) else { return }
            branch = await Task.detached { Worktree.branch(in: folder) }.value
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Details")
    }

    private var rule: some View { Rectangle().fill(Theme.line).frame(height: 1) }

    private func line<Value: View>(_ name: String, @ViewBuilder value: () -> Value) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(name).font(.system(size: 12)).foregroundStyle(Theme.inkTertiary).frame(width: 78, alignment: .leading)
            value().font(.system(size: 13)).foregroundStyle(Theme.ink).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Another maker's agent

    private func agent(_ maker: Maker) -> some View {
        line("Agent") {
            WordButton(help: "\(maker.name)'s settings") { onClose(); model.openSettings(maker: maker) } label: {
                HStack(spacing: 7) {
                    MakerMark(maker: maker, size: 12)
                    Text(maker.name)
                    Text(maker.company).foregroundStyle(Theme.inkTertiary)
                }
            }
        }
    }

    /// Its model, how hard it thinks and how freely it acts, in the program's own words.
    @ViewBuilder private func how(_ record: SessionRecord) -> some View {
        let session = model.crew.sessions[sessionId], check = model.crew.status(record.maker).check
        let models = session?.models.isEmpty == false ? session!.models : check.models, chosen = session?.model ?? record.model
        if let one = chosen == nil ? models.first(where: \.isDefault) : models.first(where: { $0.id == chosen }) {
            let level = session?.effort ?? record.effort ?? one.usualEffort, effort = one.efforts.first { $0.id == level }
            line("Model") { Text([one.name, effort.map { "\($0.name.lowercased()) effort" }].compactMap { $0 }.joined(separator: ", ")) }
        } else if let chosen { line("Model") { Text(chosen) } }
        let modes = session?.modes.isEmpty == false ? session!.modes : check.modes
        if let mode = modes.first(where: { $0.id == session?.mode ?? record.mode }) { line("Mode") { Text(mode.name).help(mode.what) } }
        if let session, let used = session.used, let room = session.room, room > 0 { roomUsed(min(100, Double(used) / Double(room) * 100), record.maker) }
        changed(nil)
    }

    /// The conversation is the program's own too: its other apps and a terminal can go on with it.
    private func outside(_ maker: Maker, _ own: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Go on with it outside Lanes").font(.system(size: 12)).foregroundStyle(Theme.inkTertiary)
            CommandBox(command: maker.resumeCommand(own))
            HStack(spacing: 6) {
                Text("In a terminal, in its folder. Lanes won't show what's said there.").font(.system(size: 12)).foregroundStyle(Theme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                CopyButton(text: own, label: "Copy its id").buttonStyle(SmallWordStyle()).fixedSize()
            }
        }
    }

    // MARK: Whose and where

    private func whose(_ account: Account, with maker: Maker) -> some View {
        line(maker == .claude ? "Account" : "Belongs to") {
            WordButton(help: "The account's page") { onClose(); model.openPage(.account(account.id)) } label: {
                HStack(spacing: 7) {
                    AccountDot(color: account.color, size: 7)
                    Text(model.displayName(account)).truncationMode(.middle)
                }
            }
        }
    }

    private func place(_ folder: URL, _ report: SessionReport?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            line("Folder") { Text(model.paths.displayPath(folder)).truncationMode(.middle).textSelection(.enabled).help(folder.path) }
            Menu { OpenFolderMenu(sessionId: sessionId, flat: true) } label: {
                HStack(spacing: 4) { Text("Open in"); Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold)) }
            }
                .menuStyle(.button).buttonStyle(SmallWordStyle()).menuIndicator(.hidden).fixedSize()
        }
    }

    // MARK: How it's going

    @ViewBuilder private func how(_ report: SessionReport?) -> some View {
        if let name = report?.model {
            line("Model") { Text([name, report?.effort.map { "\((StartChoices.Effort(rawValue: $0)?.title ?? $0).lowercased()) effort" }].compactMap { $0 }.joined(separator: ", ")) }
        }
        if let mode = model.chats[sessionId]?.mode, model.terminals[sessionId]?.isRunning == true { line("Mode") { Text(mode.title).help(mode.what) } }
        if let used = report?.contextUsed { roomUsed(used, .claude) }
        changed(report)
    }

    private func roomUsed(_ used: Double, _ maker: Maker) -> some View {
        line("Room used") {
            HStack(spacing: 9) {
                Text("\(Int(used.rounded()))%").monospacedDigit()
                Capsule().fill(Theme.selected).frame(width: 84, height: 4)
                    .overlay(alignment: .leading) { Capsule().fill(UseBar.colour(used)).frame(width: max(used > 0 ? 4 : 0, 84 * used / 100)) }
            }
        }
        .help("How much of what \(maker.name) can keep in mind this conversation takes. When it's full, \(maker.name) sums up the earlier part and carries on.")
    }

    @ViewBuilder private func changed(_ report: SessionReport?) -> some View {
        let changes = model.chats[sessionId]?.changes ?? []
        if !changes.isEmpty {
            line("Changes") {
                WordButton(help: "See what changed, line by line") { onClose(); model.showChanges(sessionId) } label: {
                    HStack(spacing: 6) {
                        counts(changes.reduce(0) { $0 + $1.added }, changes.reduce(0) { $0 + $1.removed })
                        Text(changes.count == 1 ? "in 1 file" : "in \(changes.count) files")
                    }
                }
            }
        } else if let report, report.linesAdded + report.linesRemoved > 0 {
            line("Changes") { counts(report.linesAdded, report.linesRemoved) }
        }
    }

    private func counts(_ added: Int, _ removed: Int) -> some View {
        HStack(spacing: 6) {
            Text("+\(added)").foregroundStyle(Theme.good)
            Text("−\(removed)").foregroundStyle(Theme.danger)
        }
        .monospacedDigit()
        .accessibilityElement(children: .ignore).accessibilityLabel("\(added) lines added, \(removed) removed")
    }

    // MARK: What still runs

    private var running: [SideTask] {
        guard model.terminals[sessionId]?.isRunning == true, let chat = model.chats[sessionId] else { return [] }
        return chat.tasks.filter { $0.isRunning(since: model.startedAt(sessionId)) }
    }

    private func tasks(_ running: [SideTask]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("In the background").font(.system(size: 12)).foregroundStyle(Theme.inkTertiary)
            ForEach(running.prefix(5)) { task in
                WordButton(help: "See how it's going") {
                    onClose()
                    if !model.showsChat(sessionId) { model.toggleChat(sessionId) }
                    model.chat(sessionId).panel = .task(id: task.id, title: task.title)
                } label: {
                    HStack(spacing: 8) { Spinner(size: 9, quiet: true); Text(task.title).font(.system(size: 13)).lineLimit(1) }
                }
            }
            if running.count > 5 { Text("and \(running.count - 5) more").font(.system(size: 12)).foregroundStyle(Theme.inkTertiary) }
        }
    }

    private func pullRequest(_ pull: SessionReport.PullRequest) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                WordButton(help: "Open its page") { if let url = pull.url { model.openChatLink(url, from: sessionId) } } label: {
                    Text("\(pull.noun) \(pull.label)").font(.system(size: 13)).foregroundStyle(Theme.ink)
                }
                .disabled(pull.url == nil)
                if let review = pull.reviewLabel { Text(review).font(.system(size: 12)).foregroundStyle(pull.review == "changes_requested" ? AnyShapeStyle(Theme.caution) : AnyShapeStyle(Theme.inkSecondary)) }
                Spacer(minLength: 0)
                if let url = pull.url { CopyButton(text: url.absoluteString, label: "Copy link").buttonStyle(SmallWordStyle()) }
            }
            PullRequestChecksList(pull: pull, sessionId: sessionId, all: false, onAsked: onClose)
        }
    }

    // MARK: Remote Control

    /// Claude Code connects as it starts, so changing it starts a running session again. The conversation carries on.
    private func remote(_ record: SessionRecord) -> some View {
        let running = model.terminals[sessionId]?.isRunning == true && !model.isShellAfterClaude(sessionId)
        let busy = running && (!model.isQuiet(sessionId) || !self.running.isEmpty)
        return VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: Binding(get: { record.remoteControl }, set: { on in
                model.setRemoteControl(sessionId, on)
                if running { model.restart(sessionId) }
            })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Remote Control").font(.system(size: 13)).foregroundStyle(Theme.ink)
                    Text(busy ? "Can change once Claude is done." : running ? "Changing it starts the session again. The conversation carries on." : record.remoteControl ? "On once it runs again." : "Off")
                        .font(.system(size: 12)).foregroundStyle(Theme.inkSecondary)
                        // On a card of its own size, not in the window.
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(QuietToggleStyle()).disabled(busy)
            if record.remoteControl { WordButton(help: "The same conversation on claude.ai, in the account's browser") { onClose(); model.openRemote(sessionId) } label: { Text("Open on claude.ai").font(.system(size: 12)).underline() } }
        }
    }

    /// "Today at 14:05", "12 Nov at 09:30".
    private static func when(_ date: Date) -> String {
        let label = ConversationDate.label(for: date)
        return Calendar.current.isDateInToday(date) ? "Today \(label)" : label
    }
}

extension AppModel {
    /// Every file the conversation changed, beside its chat.
    func showChanges(_ id: UUID) {
        if !showsChat(id) { toggleChat(id) }
        chat(id).panel = .changes(nil)
    }
}

/// Words that do something when clicked, and say so under the pointer.
private struct WordButton<Label: View>: View {
    let help: String
    let action: () -> Void
    @ViewBuilder let label: Label
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            label.padding(.horizontal, 5).padding(.vertical, 2)
                .background(hovering ? AnyShapeStyle(Theme.hover) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }.help(help)
        // Its words line up with the others'; the fill reaches past them.
        .padding(.horizontal, -5).padding(.vertical, -2)
    }
}

/// A small word at the end of a line: "Open in", "Copy link".
private struct SmallWordStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Styled(configuration: configuration) }

    private struct Styled: View {
        let configuration: Configuration
        @State private var hovering = false

        var body: some View {
            configuration.label.font(.system(size: 12)).foregroundStyle(hovering ? AnyShapeStyle(Theme.ink) : AnyShapeStyle(Theme.inkSecondary))
                .padding(.horizontal, 6).frame(height: 20)
                .background(hovering ? AnyShapeStyle(Theme.hover) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .contentShape(Rectangle()).onHover { hovering = $0 }.padding(.trailing, -6)
        }
    }
}
