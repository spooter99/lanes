import SwiftUI
import AppKit
import LanesCore

/// What's open on a conversation's bar, so that the menus and shortcuts can open it too.
@MainActor
@Observable
final class BarState {
    static let shared = BarState()
    /// The conversation whose details show, and the one whose name is being changed there.
    var details: UUID?
    var renaming: UUID?
    /// The one whose name is being changed in the sidebar.
    var renamingRow: UUID?
    /// The one whose pull request's checks show.
    var checks: UUID?
}

/// A pane's bar: whose conversation it is and where, its title (a click opens its details, a double
/// click changes it), then two or three small buttons. Anything else shows here only while it matters: a pull request, an
/// update waiting, something Claude needs. The empty parts move the window.
struct PaneHeader: View {
    @Environment(AppModel.self) private var model
    @Environment(\.barInset) private var inset
    let sessionId: UUID
    /// One of several panes: smaller, with a close button.
    let compact: Bool
    let inOwnWindow: Bool
    @State private var showBrowsers = false
    /// Room for words beside the pull request's number, without cutting the title short.
    @State private var isWide = true

    /// The bar's height in a pane of its own and in one of several.
    static func height(compact: Bool) -> CGFloat { compact ? 28 : Theme.barHeight }

    var body: some View {
        let buttons = BarButtonStyle(size: compact ? CGSize(width: 24, height: 22) : CGSize(width: 28, height: 28))
        HStack(spacing: compact ? 0 : 2) {
            Breadcrumb(sessionId: sessionId, compact: compact, inOwnWindow: inOwnWindow) { showBrowsers = true }
            notes
            Spacer(minLength: 8)
            whenItMatters(buttons)
            actions(buttons)
        }
        .buttonStyle(buttons)
        .padding(.leading, inset > 0 ? inset : compact ? 12 : 16)
        .padding(.trailing, compact ? 5 : 8)
        .frame(height: Self.height(compact: compact))
        .onGeometryChange(for: Bool.self) { $0.size.width > 600 } action: { isWide = $0 }
        .background {
            WindowDragArea(onClick: { if !inOwnWindow { model.focus(sessionId) } },
                           onDoubleClick: !inOwnWindow && model.selectedSessions.count > 1
                               ? { model.filledPane = model.filledPane == sessionId ? nil : sessionId } : nil)
        }
    }

    // MARK: What's going on

    /// Beside the title: working, waiting for you, open twice.
    @ViewBuilder private var notes: some View {
        let activity = model.activity(of: sessionId)
        HStack(spacing: 8) {
            // A chat says so itself: Claude's question is on a card, or work goes on under its last message. For several at one task, the bar over them does.
            let chat = !compact && model.showsChat(sessionId) || model.togetherOnBar?[seat: sessionId] != nil
            if !chat, case .needsYou(let what) = activity {
                HStack(spacing: 5) {
                    ActivityIndicator(activity: activity, size: 11, maker: model.maker(of: sessionId))
                    if !compact { Text(what).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.caution).lineLimit(1) }
                }
            } else if !chat, activity == .working {
                ActivityIndicator(activity: activity, size: 11, maker: model.maker(of: sessionId))
            }
            if model.sharedConversations.contains(sessionId) {
                HStack(spacing: 4) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10.5))
                    if !compact { Text("Also open elsewhere").font(.system(size: 12, weight: .medium)).lineLimit(1) }
                }
                .foregroundStyle(Theme.caution)
                .accessibilityElement(children: .ignore).accessibilityLabel("Also open elsewhere")
                .help("This conversation is open in another pane, Terminal or the Claude app too. Two copies can overwrite each other's work: close one.")
            }
        }
    }

    // MARK: Buttons

    /// The ones that show only when there's a reason to.
    @ViewBuilder private func whenItMatters(_ style: BarButtonStyle) -> some View {
        let session = model.terminals[sessionId]
        let record = model.records.first { $0.id == sessionId }
        let accountId = session?.accountId ?? record?.accountId
        let running = session?.isRunning ?? false
        let isClaude = model.showsClaude(sessionId)

        if isClaude, let pull = model.reports[sessionId]?.pullRequest { PullRequestButton(pull: pull, sessionId: sessionId, compact: compact, words: isWide && !compact) }
        if isClaude, let accountId, model.browserElsewhere(accountId) {
            Button { showBrowsers = true } label: { Image(systemName: "globe").foregroundStyle(Theme.remote) }
                .help("A browser on another computer is connected to this account").accessibilityLabel("Connected browsers")
        }
        if model.isOutdated(sessionId), model.isQuiet(sessionId) {
            Button { model.restart(sessionId) } label: { Image(systemName: "arrow.triangle.2.circlepath") }
                .help("This session runs Claude Code \(model.reports[sessionId]?.version?.description ?? "an older version"), and \(model.installedVersion?.description ?? "a newer one") is installed. Click to restart it with the new one; the conversation carries on.")
                .accessibilityLabel("Restart to update Claude Code")
        }
        // A chat picks a stopped conversation up again when you write; a terminal needs a button.
        if let record {
            if model.isShellAfterClaude(sessionId), !isClaude {
                resume(record).help("Close this terminal and continue the conversation here")
            } else if isClaude, !running, session != nil, !model.showsChat(sessionId), !model.isEmpty(record), !model.lostFile(record) {
                resume(record).disabled(model.openElsewhere(record))
                    .help(model.openElsewhere(record) ? "Open somewhere else now. Close it there to continue it here." : "Continue this conversation")
            } else if model.isTerminal(sessionId), !running, session != nil {
                Button("Restart") { model.restart(sessionId) }.buttonStyle(QuietButtonStyle(compact: true)).padding(.horizontal, 4)
                    .help("Open a new shell in this terminal's folder")
            }
        }
    }

    private func resume(_ record: SessionRecord) -> some View {
        Button("Resume") { model.requestResume(record) }.buttonStyle(QuietButtonStyle(compact: true)).padding(.horizontal, 4)
    }

    /// The ones that are always here.
    @ViewBuilder private func actions(_ style: BarButtonStyle) -> some View {
        let session = model.terminals[sessionId]
        let record = model.records.first { $0.id == sessionId }
        let accountId = session?.accountId ?? record?.accountId
        let isClaude = model.showsClaude(sessionId), chat = model.showsChat(sessionId)

        if chat, !model.chat(sessionId).changes.isEmpty {
            let open = { if case .changes? = model.chat(sessionId).panel { return true } else { return false } }()
            Button { model.chat(sessionId).panel = open ? nil : .changes(nil) } label: { Image(systemName: "plus.forwardslash.minus").font(.system(size: 12)) }
                .buttonStyle(BarButtonStyle(on: open, size: style.size))
                .help(open ? "Hide the changes" : changes).accessibilityLabel("Changes").accessibilityValue(changes)
        }
        if model.canChat(sessionId), session != nil || record?.kind == .claude {
            Button { model.toggleChat(sessionId) } label: { Image(systemName: chat ? "apple.terminal" : "text.bubble") }
                .help(chat ? "Show the terminal: the same session (⌥⌘T)" : "Show the chat: the same session (⌥⌘T)")
                .accessibilityLabel(chat ? "Show the terminal" : "Show the chat")
        }
        if chat, record?.kind == .claude {
            let open = model.chat(sessionId).panel == .inside, remote = model.remotePage(sessionId) != nil
            Button { model.chat(sessionId).toggleInside() } label: {
                Image(systemName: "sidebar.right").overlay(alignment: .topTrailing) {
                    if remote, !open { Circle().fill(Theme.remote).frame(width: 5, height: 5).offset(x: 2, y: -2) }
                }
            }
            .buttonStyle(BarButtonStyle(on: open, size: style.size))
            .help(open ? "Hide what's in this chat (⌥⌘I)" : "What's in this chat: Remote Control\(remote ? " (on)" : ""), artifacts and files (⌥⌘I)")
            .accessibilityLabel("What's in this chat").accessibilityValue(remote ? "Remote Control is on" : "")
        }
        if !inOwnWindow, model.filledPane == sessionId, model.selectedSessions.count > 1 {
            Button { model.filledPane = nil } label: { Image(systemName: "square.split.2x1") }
                .help("Show all \(model.selectedSessions.count) panes again").accessibilityLabel("Show all panes")
        }
        Menu {
            SessionMenu(sessionId: sessionId, place: inOwnWindow ? .window : .pane, onRename: { BarState.shared.renaming = sessionId }) { showBrowsers = true }
        } label: {
            Image(systemName: "ellipsis")
        }
        .menuStyle(.button).menuIndicator(.hidden).fixedSize()
        .help("More").accessibilityLabel("More")
        .popover(isPresented: $showBrowsers, arrowEdge: .bottom) {
            if let accountId { ConnectedBrowsersList(accountId: accountId).environment(model) }
        }
        .onChange(of: showBrowsers) { _, shown in if shown, let accountId { model.browsersOpened(accountId) } }
        .onChange(of: isClaude && accountId.map(model.hasBrowsers) == true, initial: true) { _, has in if has, let accountId { model.browsersShown(accountId) } }
        if compact, !inOwnWindow {
            Button { model.closeTab(sessionId) } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .medium)) }
                .help(session?.kind == .shell ? "Close this terminal"
                      : "Close this pane. The \(model.isTerminal(sessionId) ? "terminal" : "conversation") keeps running.")
                .accessibilityLabel("Close pane")
        }
    }

    private var changes: String {
        let changes = model.chat(sessionId).changes
        let added = changes.reduce(0) { $0 + $1.added }, removed = changes.reduce(0) { $0 + $1.removed }
        return "\(changes.count == 1 ? "1 file" : "\(changes.count) files") changed, +\(added) −\(removed)"
    }
}

/// `● shop / Fix checkout total`: the account's dot (or the agent's mark), the folder, then the title.
/// Whose it is joins in, in words, when the sidebar isn't there to show it.
private struct Breadcrumb: View {
    @Environment(AppModel.self) private var model
    let sessionId: UUID
    let compact: Bool
    let inOwnWindow: Bool
    let onBrowsers: () -> Void
    @State private var bar = BarState.shared
    /// Waits a moment for a second click, which changes the name instead.
    @State private var opening: Task<Void, Never>?
    @State private var closed = Date.distantPast

    var body: some View {
        let session = model.terminals[sessionId]
        let record = model.record(sessionId)
        let folder = URL(fileURLWithPath: model.projectFolder(session?.folder.path ?? record?.folder ?? "/"), isDirectory: true)
        let whose = model.whose(record, shell: session), about = record.map(model.whoseInFull) ?? model.name(whose)
        let named = (inOwnWindow || !model.sidebarShown) && (model.accounts.count > 1 || !model.makersShown.isEmpty)
        HStack(spacing: 7) {
            if let whose, model.togetherOnBar?[seat: sessionId] == nil { WhoseSign(whose: whose).help(about).accessibilityElement(children: .ignore).accessibilityLabel(about) }
            if isHere, bar.renaming == sessionId {
                place(folder, whose: nil)
                RenameField(id: sessionId) { if bar.renaming == sessionId { bar.renaming = nil } }
                    .padding(.horizontal, 5).frame(minWidth: 80, idealWidth: 280, maxWidth: 360).frame(height: 22)
                    .background(Theme.bubble, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .padding(.leading, -5)
            } else if let seat = model.togetherOnBar?[seat: sessionId] {
                // Several at one task: the bar over them has the title, and here it's whose this is.
                Button(action: pressed) { SeatName(seat: seat) }.buttonStyle(TitleStyle(quiet: false)).accessibilityHint("Opens its details")
                    .contextMenu { SessionMenu(sessionId: sessionId, place: inOwnWindow ? .window : .pane, onRename: { bar.renaming = sessionId }, onBrowsers: onBrowsers) }
                    .popover(isPresented: showsDetails, arrowEdge: .bottom) { SessionDetails(sessionId: sessionId) { bar.details = nil }.environment(model) }
            } else {
                // All of it, or less of it as the room runs out; the title is the last to go.
                ViewThatFits(in: .horizontal) {
                    if named { HStack(spacing: 7) { place(folder, whose: whose); title.fixedSize() } }
                    HStack(spacing: 7) { place(folder, whose: nil); title.fixedSize() }
                    HStack(spacing: 7) { place(folder, whose: nil); title.frame(minWidth: 0, idealWidth: 150, maxWidth: .infinity, alignment: .leading) }
                    title
                }
                .popover(isPresented: showsDetails, arrowEdge: .bottom) { SessionDetails(sessionId: sessionId) { bar.details = nil }.environment(model) }
            }
        }
        .font(.system(size: 13))
    }

    /// Its bar in the main window and the one in a window of its own don't both answer.
    private var isHere: Bool { inOwnWindow == model.poppedOut.contains(sessionId) }

    private var showsDetails: Binding<Bool> {
        Binding(get: { isHere && bar.details == sessionId }, set: { if !$0, bar.details == sessionId { bar.details = nil; closed = Date() } })
    }

    private func place(_ folder: URL, whose: Whose?) -> some View {
        HStack(spacing: 7) {
            if let whose {
                Text(model.name(whose)).foregroundStyle(Theme.inkSecondary).lineLimit(1).truncationMode(.middle).frame(maxWidth: 160)
                slash
            }
            HStack(spacing: 5) {
                if let project = model.record(sessionId)?.project.flatMap(model.project) {
                    Button { if model.projectLed(by: sessionId) == nil { model.openChat(sessionId, in: project) } else { model.openProject(project.id) } } label: {
                        HStack(spacing: 6) { ProjectGlyph(project, size: 11); Text(project.name).foregroundStyle(Theme.inkSecondary).lineLimit(1).truncationMode(.tail) }.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help("Open the project, with this chat beside its conversation")
                } else { Text(folder.folderName).foregroundStyle(Theme.inkSecondary).lineLimit(1).truncationMode(.middle) }
                if let copy = model.reports[sessionId]?.worktree ?? model.ownCopy(of: sessionId)?.lastPathComponent {
                    Image(systemName: "arrow.triangle.branch").font(.system(size: 10.5)).foregroundStyle(Theme.inkTertiary)
                        .help("Works in its own copy of the project: \(copy)").accessibilityLabel("In its own copy of the project")
                }
            }
            slash.padding(.trailing, 2)
        }
        .fixedSize()
        .help(model.paths.displayPath(folder))
    }

    private var slash: some View { Text("/").foregroundStyle(Theme.inkTertiary).accessibilityHidden(true) }

    private var title: some View {
        let focused = !compact || model.focusedPane == sessionId, title = model.title(of: sessionId)
        return Button(action: pressed) { Text(title).fontWeight(.medium).lineLimit(1).truncationMode(.tail) }
            .buttonStyle(TitleStyle(quiet: !focused))
            .contextMenu { SessionMenu(sessionId: sessionId, place: inOwnWindow ? .window : .pane, onRename: { bar.renaming = sessionId }, onBrowsers: onBrowsers) }
            .help("\(title)\nClick for its details. Double-click to rename it.").accessibilityHint("Opens its details")
            .accessibilityAction(named: "Rename") { bar.renaming = sessionId }
    }

    private func pressed() {
        if !inOwnWindow { model.focus(sessionId) }
        opening?.cancel()
        // The second click of a double one, whether or not the details came up in between.
        if let event = NSApp.currentEvent, [.leftMouseUp, .leftMouseDown].contains(event.type), event.clickCount == 2 {
            bar.details = nil
            // Lanes' own shells aren't kept, so there's no name to keep.
            if model.record(sessionId) != nil { bar.renaming = sessionId }
            return
        }
        // The click that closed the details doesn't open them again.
        guard bar.details != sessionId, Date().timeIntervalSince(closed) > 0.3 else { bar.details = nil; return }
        opening = Task {
            try? await Task.sleep(nanoseconds: 220_000_000)
            if !Task.isCancelled { bar.details = sessionId }
        }
    }

    /// The title, with a chevron and a fill under the pointer.
    private struct TitleStyle: ButtonStyle {
        let quiet: Bool

        func makeBody(configuration: Configuration) -> some View { Styled(configuration: configuration, quiet: quiet) }

        private struct Styled: View {
            let configuration: Configuration
            let quiet: Bool
            @State private var hovering = false

            var body: some View {
                HStack(spacing: 4) {
                    configuration.label.foregroundStyle(quiet && !hovering ? AnyShapeStyle(Theme.inkSecondary) : AnyShapeStyle(Theme.ink))
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold)).foregroundStyle(Theme.inkTertiary)
                        .opacity(hovering ? 1 : 0)
                }
                .padding(.leading, 5).padding(.trailing, 4).frame(height: 22)
                .background(hovering ? AnyShapeStyle(Theme.hover) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .padding(.leading, -5)
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
            }
        }
    }
}
