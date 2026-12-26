import SwiftUI
import AppKit
import LanesCore

/// What can be done with a conversation or a terminal: the same menu in the sidebar, on a pane's
/// title and behind its More button.
struct SessionMenu: View {
    enum Place { case sidebar, pane, window }

    @Environment(AppModel.self) private var model
    let sessionId: UUID
    let place: Place
    /// Changes the name where it stands; without it, the window asks for the new one.
    var onRename: (() -> Void)?
    /// Shows the account's connected browsers (they need somewhere to hang from).
    var onBrowsers: (() -> Void)?

    var body: some View {
        let session = model.terminals[sessionId]
        let record = model.records.first { $0.id == sessionId }
        let accountId = session?.accountId ?? record?.accountId
        let isClaude = model.showsClaude(sessionId), isTerminal = model.isTerminal(sessionId)

        if place == .sidebar {
            Button("Open") { model.show(sessionId) }
            Button("Open Beside") { model.showBeside(sessionId) }
                .disabled(model.selectedSessions.contains(sessionId) || model.selectedSessions.isEmpty)
            if session?.kind != .shell { Button("Open in Its Own Window") { model.openInOwnWindow(sessionId) } }
            Divider()
        } else {
            // Whose it is and where it works, which the bar has no room to spell out.
            Section(Redaction.text("\(model.name(model.whose(record, shell: session)))  ·  \(model.paths.displayPath(session?.folder.path ?? record?.folder ?? ""))")) {
                if let copy = model.reports[sessionId]?.worktree { Text("In its own copy of the project: \(copy)") }
            }
        }
        if session?.kind == .shell {
            Button("Close Terminal") { model.closeTab(sessionId) }
        } else {
            if let record { Button(record.pinned ? "Unpin" : "Pin") { withAnimation(.easeOut(duration: 0.15)) { model.setPinned(sessionId, !record.pinned) } } }
            Button("Rename…") { if let onRename { onRename() } else { model.renaming = sessionId } }
            if record != nil {
                if model.isUnread(sessionId) { Button("Mark as Read") { model.setUnread(sessionId, false) } } else { Button("Mark as Unread") { model.markUnread(sessionId) } }
            }
            Divider()
            if isClaude, record?.remoteControl == true { Button("Open on claude.ai") { model.openRemote(sessionId) } }
            if isClaude, record?.kind == .claude, let record, record.hasConversation, !model.isEmpty(record) {
                // A copy to try something else in; this one stays as it is.
                Button("Branch Off") { model.branchOff(sessionId) }
            }
            OpenFolderMenu(sessionId: sessionId)
            if let record { ConversationProjectMenu(record: record); ChatWorkMenu(record: record) }
            if let record, model.canSave(record) { Button("Save as Markdown…") { model.saveAsMarkdown(sessionId) } }
            if place != .sidebar, model.showsChat(sessionId), !model.makersShown.isEmpty { Button("Choose the Agent and Model…") { model.chooseAgent(sessionId) } }
            if place != .sidebar, model.showsChat(sessionId) { ChatDetailMenu() }
            Divider()
            if let record, record.maker != .claude { agent(record) } else { running(session, record, isTerminal: isTerminal, isClaude: isClaude) }
            if place != .sidebar, isClaude, let accountId {
                Divider()
                if let onBrowsers, model.hasBrowsers(accountId) { Button("Connected Browsers…", action: onBrowsers) }
                Button("Usage and Billing on claude.ai") { model.openUsageSettings(accountId) }
            }
            if place == .pane, !model.poppedOut.contains(sessionId) {
                Divider()
                Button("Open in Its Own Window") { model.openInOwnWindow(sessionId) }
            }
        }
        if place == .pane {
            Divider()
            if model.selectedSessions.count > 1 {
                Button(model.filledPane == sessionId ? "Show All Panes" : "Fill the Window") {
                    model.filledPane = model.filledPane == sessionId ? nil : sessionId
                }
            }
            if session?.kind != .shell { Button("Close Pane") { model.closeTab(sessionId) } }
        }
    }

    /// Another maker's program comes and goes by itself, so there's only work to stop.
    @ViewBuilder private func agent(_ record: SessionRecord) -> some View {
        let working = model.activity(of: sessionId) == .working || model.activity(of: sessionId).needsYou
        if model.isRunning(sessionId) { Button("Restart \(record.maker.program)") { model.restart(sessionId) } }
        if working { Button("Stop") { model.stop(sessionId) } }
        Button(model.keepsCopy(sessionId) ? "Remove from Lanes…" : "Remove from Lanes") { model.askToRemove(sessionId) }.disabled(working)
    }

    /// Starting, stopping, and taking it off the list.
    @ViewBuilder private func running(_ session: TerminalSession?, _ record: SessionRecord?, isTerminal: Bool, isClaude: Bool) -> some View {
        if model.isShellAfterClaude(sessionId), let record {
            // Claude Code quit and a shell took over: continue the conversation in its place.
            Button("Resume Conversation") { model.requestResume(record) }
            Button("Stop") { model.stop(sessionId) }
        } else if session?.isRunning == true {
            Button(model.isOutdated(sessionId) ? "Restart to Update" : "Restart") { model.restart(sessionId) }
            if let record, isClaude {
                Button("Put to Sleep") { model.sleep(sessionId) }.disabled(!model.isQuiet(sessionId))
                Toggle("Never Let It Sleep", isOn: Binding(get: { record.keepAwake }, set: { model.setKeepAwake(sessionId, $0) }))
            }
            Button("Stop") { model.stop(sessionId) }
        } else if let record {
            if isTerminal {
                // Opens a new shell in the terminal's folder.
                Button("Restart") { model.restart(sessionId) }
            } else {
                Button("Resume") { model.requestResume(record) }.disabled(model.openElsewhere(record))
                if place != .sidebar { Button("Start Fresh") { model.startFresh(sessionId) } }
            }
            // Lanes forgets it; Claude Code keeps the conversation (Resume… can pick it again).
            Button(model.keepsCopy(sessionId) ? "Remove from Lanes…" : "Remove from Lanes") { model.askToRemove(sessionId) }.disabled(model.isMakingCopy(sessionId))
        }
    }
}

extension AppModel {
    /// The account can have browsers connected (Claude in Chrome), so their list is worth offering.
    func hasBrowsers(_ accountId: UUID) -> Bool {
        guard let account = account(accountId), status(accountId).auth?.loggedIn == true else { return false }
        return account.browserControl || !claudeExtensionInstalls.isEmpty || status(accountId).browsers?.isEmpty == false
    }

    /// One of the account's browsers is on another computer: Claude may be working there.
    func browserElsewhere(_ accountId: UUID) -> Bool {
        status(accountId).browsers?.contains { $0.elsewhere(browserLabel($0.deviceId, of: accountId)) } ?? false
    }
}
