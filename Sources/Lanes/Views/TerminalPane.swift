import SwiftUI
import AppKit
import LanesCore

/// Hosts a session's terminal view. The view belongs to the session, so it can
/// move between the main window and its own window without stopping anything.
struct TerminalHost: NSViewRepresentable {
    let session: TerminalSession

    func makeNSView(context: Context) -> TerminalContainer {
        let container = TerminalContainer()
        container.attach(session.terminal)
        return container
    }

    func updateNSView(_ container: TerminalContainer, context: Context) {
        container.attach(session.terminal)
    }
}

/// Holds a terminal with a little breathing room, in the terminal's own background colour.
final class TerminalContainer: NSView {
    static let inset: CGFloat = 8

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// The terminal this container shows. Exactly one at a time: keystrokes must only
    /// ever reach the session whose header is on screen.
    private weak var current: NSView?

    func attach(_ terminal: NSView) {
        if let lanes = terminal as? LanesTerminalView {
            // Straight from a question's card over the chat, it still wears the card's colour.
            lanes.setCard(nil)
            layer?.backgroundColor = lanes.containerBackground
        }
        // Take out any other terminal first (SwiftUI may reuse this container for another session).
        for view in subviews where view !== terminal { view.removeFromSuperview() }
        current = terminal
        guard terminal.superview !== self else { return }
        terminal.removeFromSuperview()
        place()
        addSubview(terminal)
        // Newly shown here, so typing goes to it. Later updates leave focus where the person put it.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.current === terminal, terminal.superview === self else { return }
            self.window?.makeFirstResponder(terminal)
        }
    }

    override func layout() {
        super.layout()
        place()
    }

    /// Until there's room (just made, or squeezed away), the terminal keeps its size: a rectangle
    /// inset past nothing is infinite, and the program would draw itself for a screen that isn't there.
    private func place() {
        guard bounds.width > 4 * Self.inset, bounds.height > 4 * Self.inset else { return }
        current?.frame = bounds.insetBy(dx: Self.inset, dy: Self.inset)
    }

    /// A click in the margin still puts the cursor in the terminal.
    override func mouseDown(with event: NSEvent) {
        if let current { window?.makeFirstResponder(current) }
    }
}

/// The open conversations: one fills the window; two to eight share it as cards, with edges to drag.
/// A double click on a card's bar gives it the whole window, and another brings the rest back.
struct SessionGrid: View {
    @Environment(AppModel.self) private var model
    @Environment(\.barInset) private var barInset
    /// The shares each arrangement was left with.
    @AppStorage("paneShares") private var saved = ""
    /// The shares while an edge is being dragged.
    @State private var dragging: PaneLayout.Shares?
    @State private var dragFrom: PaneLayout.Shares?

    var body: some View {
        let open = model.selectedSessions
        let filled = open.count > 1 ? open.first { $0 == model.filledPane } : nil
        let ids = filled.map { [$0] } ?? open
        // Several at one task: a line over them says what it is, and its results take the panes' place when they're compared.
        let run = model.togetherOnBar, comparing = run != nil && model.together.comparing == run?.id
        VStack(spacing: 0) {
            if let run { TogetherBar(run: run) }
            // Hidden, not removed: the conversations stay as they were left.
            panes(ids, run).opacity(comparing ? 0 : 1).disabled(comparing).allowsHitTesting(!comparing).accessibilityHidden(comparing)
                .overlay { if comparing, let run { CompareView(run: run).id(run.id).transition(.opacity) } }
                .animation(.easeOut(duration: 0.16), value: comparing)
        }
        .background(ids.count > 1 && !comparing ? Theme.chrome : Theme.canvas)
        .onChange(of: open) { old, new in
            // Another one opened: show it, beside the rest.
            if new.contains(where: { !old.contains($0) }) { model.filledPane = nil }
            // One of a task's conversations was opened by itself: that's what's wanted, not the results.
            if model.together.comparing != nil, model.together.comparing != run?.id || new.count < old.count { model.together.comparing = nil }
            if let last = new.last, new.count > old.count || !new.contains(where: { $0 == model.focusedPane }) { model.focusedPane = last }
        }
        .onAppear { if model.focusedPane == nil { model.focusedPane = open.first } }
    }

    private static let leastHeight: CGFloat = 230

    private func panes(_ ids: [UUID], _ run: TogetherRun?) -> some View {
        return GeometryReader { geo in
            // The cards' bars sit level with the window's buttons, so the gap above them is a little smaller.
            let layout = PaneLayout(count: ids.count, size: geo.size, top: run != nil ? 2 : Theme.barHeight / 2 - PaneHeader.height(compact: true) / 2, shares: dragging ?? shares)
            // Where several at one task would each have room for little more than its box, one shows at a time: the marks on the bar lead to the others.
            let alone = run != nil && layout.frames.contains { $0.height < Self.leastHeight } ? ids.first { $0 == model.focusedPane } ?? ids.first : nil, cards = ids.count > 1 && alone == nil
            ZStack(alignment: .topLeading) {
                // Always the same list, so a conversation keeps its place in the text and its cursor
                // while others open and close around it.
                ForEach(Array(ids.enumerated()), id: \.element) { index, id in
                    let frame = cards && layout.frames.indices.contains(index) ? layout.frames[index] : CGRect(origin: .zero, size: geo.size)
                    SessionPane(sessionId: id, compact: cards)
                        .environment(\.barInset, index == 0 && barInset > 0 && run == nil ? barInset - frame.minX : 0)
                        .frame(width: max(0, frame.width), height: max(0, frame.height))
                        .clipShape(RoundedRectangle(cornerRadius: cards ? Theme.radius : 0, style: .continuous))
                        .overlay { if cards { CardEdge(focused: model.focusedPane == id) } }
                        .modifier(Lands(index: index, isNew: run.map { Date().timeIntervalSince($0.made) < 2 } ?? false))
                        .offset(x: frame.minX, y: frame.minY)
                        .opacity(alone == nil || alone == id ? 1 : 0).allowsHitTesting(alone == nil || alone == id).accessibilityHidden(alone != nil && alone != id)
                }
                if cards {
                    ForEach(layout.dividers) { divider in edge(divider, layout) }
                }
            }
            .onChange(of: alone != nil, initial: true) { _, one in if model.together.oneAtATime != one { model.together.oneAtATime = one } }
            .background {
                FocusWatch { point in
                    // The ⌘K panel lies over the panes: a cursor there says nothing about which one you're in.
                    guard cards, !model.showPalette, let index = layout.frames.firstIndex(where: { $0.contains(point) }), ids.indices.contains(index) else { return }
                    if model.focusedPane != ids[index] { model.focusedPane = ids[index] }
                }
            }
        }
    }

    private func edge(_ divider: PaneLayout.Divider, _ layout: PaneLayout) -> some View {
        PaneEdge(isVertical: divider.isVertical) { distance in
            let from = dragFrom ?? shares
            dragFrom = from
            dragging = layout.moving(divider, by: distance, from: from)
        } onEnd: {
            if let dragging { shares = dragging }
            dragging = nil
            dragFrom = nil
        } onReset: {
            shares[divider.key] = nil
        }
        .frame(width: divider.frame.width, height: divider.frame.height)
        .offset(x: divider.frame.minX, y: divider.frame.minY)
    }

    private var shares: PaneLayout.Shares {
        get { (try? JSONDecoder().decode(PaneLayout.Shares.self, from: Data(saved.utf8))) ?? [:] }
        nonmutating set { saved = (try? JSONEncoder().encode(newValue)).map { String(decoding: $0, as: UTF8.self) } ?? "" }
    }
}

extension AppModel {
    /// Puts the cursor in one of the open panes.
    func focus(_ id: UUID) {
        guard selectedSessions.count > 1, let index = selectedSessions.firstIndex(of: id) else { return }
        focusedPane = id
        focusPane(index)
    }
}

/// A card's hairline, a little brighter on the one with the cursor.
private struct CardEdge: View {
    let focused: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
            .strokeBorder(focused ? AnyShapeStyle(Theme.inkTertiary.opacity(0.55)) : AnyShapeStyle(Theme.line), lineWidth: 1)
            .allowsHitTesting(false)
    }
}

/// The gap between two panes: drag it to give one of them more room; a double click makes them even.
private struct PaneEdge: View {
    let isVertical: Bool
    let onDrag: (CGFloat) -> Void
    let onEnd: () -> Void
    let onReset: () -> Void
    @State private var hovering = false
    @State private var dragging = false

    var body: some View {
        Color.clear
            .overlay {
                Capsule().fill(Theme.inkTertiary).frame(width: isVertical ? 3 : 36, height: isVertical ? 36 : 3)
                    .opacity(hovering || dragging ? 1 : 0)
            }
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .resizePointer(columns: isVertical)
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global).onChanged { drag in
                dragging = true
                onDrag((isVertical ? drag.translation.width : drag.translation.height).rounded())
            }.onEnded { _ in
                dragging = false
                onEnd()
            })
            .simultaneousGesture(TapGesture(count: 2).onEnded(onReset))
            .accessibilityHidden(true)
    }
}

/// Says where the cursor went, in points from its own top left corner, so the grid knows which pane has it.
private struct FocusWatch: NSViewRepresentable {
    let moved: (CGPoint) -> Void

    func makeNSView(context: Context) -> WatchView { WatchView() }
    func updateNSView(_ view: WatchView, context: Context) { view.moved = moved }

    final class WatchView: NSView {
        var moved: ((CGPoint) -> Void)?
        private var watch: NSKeyValueObservation?
        override var isFlipped: Bool { true }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            watch = window?.observe(\.firstResponder, options: [.initial, .new]) { [weak self] _, _ in
                // Once the views have settled: a pane may have just been made.
                DispatchQueue.main.async { self?.look() }
            }
        }

        private func look() {
            // The window itself, or the view around everything, says nothing about which pane.
            guard let view = window?.firstResponder as? NSView, view.window === window, !isDescendant(of: view) else { return }
            let shown = view.convert(view.visibleRect, to: self)
            moved?(CGPoint(x: shown.midX, y: shown.midY))
        }
    }
}

/// One conversation (or terminal): its bar, then the chat or its terminal.
struct SessionPane: View {
    @Environment(AppModel.self) private var model
    let sessionId: UUID
    var compact = false
    var inOwnWindow = false

    var body: some View {
        let session = model.terminals[sessionId]
        VStack(spacing: 0) {
            if !compact, let project = model.projectLed(by: sessionId) {
                ProjectHeader(project: project, chat: model.chat(sessionId), conversation: sessionId, inOwnWindow: inOwnWindow)
            } else { PaneHeader(sessionId: sessionId, compact: compact, inOwnWindow: inOwnWindow) }
            // Above the terminal, never under it: the terminal view is opaque.
            ForEach(session?.notices ?? [], id: \.self) { Notice(kind: .warning, text: $0).padding(.horizontal, 8).padding(.bottom, 8) }
            if let failure = session?.startFailure { Notice(kind: .error, text: failure).padding(.horizontal, 8).padding(.bottom, 8) }
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Theme.canvas)
        .accessibilityElement(children: .contain).accessibilityLabel(model.title(of: sessionId))
    }

    @ViewBuilder private var content: some View {
        let session = model.terminals[sessionId]
        let record = model.records.first { $0.id == sessionId }
        let noun = model.isTerminal(sessionId) ? "terminal" : "conversation"
        if model.poppedOut.contains(sessionId), !inOwnWindow {
            placeholder("macwindow", "This \(noun) is open in its own window.", button: "Show it here") { model.poppedOut.remove(sessionId) }
        } else if inOwnWindow, !model.poppedOut.contains(sessionId) {
            // Only one window shows a conversation at a time.
            placeholder("macwindow", "This \(noun) is shown in the main window.", button: "Show it here") { model.poppedOut.insert(sessionId) }
        } else if let record, model.lostFile(record) {
            placeholder("clock.arrow.circlepath", "Claude Code no longer has this conversation. It deletes old ones after a while.", button: "Start fresh") { model.startFresh(sessionId) }
        } else if model.showsChat(sessionId) {
            ChatView(sessionId: sessionId, compact: compact)
        } else if let session {
            TerminalHost(session: session).id(session.id)
        } else if let record {
            if record.kind == .terminal {
                placeholder("apple.terminal", "This terminal isn't running. Restart opens a new one in its folder.", button: "Restart") { model.restart(sessionId) }
            } else if model.openElsewhere(record) {
                placeholder("arrow.up.forward.app", "This conversation is open somewhere else now, like Terminal or the Claude app. Close it there to continue it here.", button: nil) {}
            } else if model.isEmpty(record) {
                placeholder("text.bubble", "Nothing was said in this conversation, so there's nothing to continue.", button: "Start fresh") { model.startFresh(sessionId) }
            } else {
                placeholder("text.bubble", "This conversation isn't running. Claude Code keeps it, so it can continue.", button: "Resume") { model.requestResume(record) }
            }
        } else {
            placeholder("apple.terminal", "This terminal has closed.", button: nil) {}
        }
    }

    private func placeholder(_ symbol: String, _ text: String, button: String?, action: @escaping () -> Void) -> some View {
        VStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 22, weight: .light)).foregroundStyle(Theme.inkTertiary).accessibilityHidden(true)
            Text(text).font(.system(size: 13)).lineSpacing(3).foregroundStyle(Theme.inkSecondary).multilineTextAlignment(.center).frame(maxWidth: 320)
            if let button { Button(button, action: action).buttonStyle(QuietButtonStyle()).padding(.top, 4) }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The session's folder in an editor, Finder, a terminal, or on GitHub.
struct OpenFolderMenu: View {
    @Environment(AppModel.self) private var model
    let sessionId: UUID
    /// Its choices themselves, for a menu that already says "Open in".
    var flat = false
    /// The editors on this Mac, looked up now and then: a menu is made again with every change around it.
    @MainActor private static var known: (at: Date, editors: [OpenIn.Editor])?

    private var editors: [OpenIn.Editor] {
        if let known = Self.known, Date().timeIntervalSince(known.at) < 60 { return known.editors }
        let editors = OpenIn.editors()
        Self.known = (Date(), editors)
        return editors
    }

    var body: some View {
        if let folder = model.folder(of: sessionId) {
            if flat { places(folder) } else { Menu("Open Folder In") { places(folder) } }
        }
    }

    @ViewBuilder private func places(_ folder: URL) -> some View {
        ForEach(editors) { editor in Button(editor.name) { OpenIn.open(folder, with: editor.app) } }
        Button("Finder") { OpenIn.finder(folder) }
        if let own = model.terminals[sessionId]?.accountId ?? model.record(sessionId)?.accountId, let accountId = model.account(own)?.id ?? model.lastAccount(for: folder) ?? model.accounts.first?.id {
            Button("A Lanes Terminal") { model.startTerminal(accountId: accountId, folder: folder) }
        }
        if let page = model.reports[sessionId]?.repositoryURL {
            Button(page.host == "github.com" ? "GitHub" : page.host ?? "Its Web Page") { model.openChatLink(page, from: sessionId) }
        }
    }
}

/// A conversation in its own window.
struct SessionWindow: View {
    @Environment(AppModel.self) private var model
    let sessionId: UUID
    @State private var fullScreen = false

    var body: some View {
        let accountId = model.terminals[sessionId]?.accountId ?? model.records.first { $0.id == sessionId }?.accountId
        SessionPane(sessionId: sessionId, inOwnWindow: true)
            .environment(\.barInset, fullScreen ? 0 : WindowChrome.buttonsWidth + 8)
            .ignoresSafeArea(.container, edges: .top)
            .background(WindowChrome(fullScreen: $fullScreen))
            .navigationTitle("\(model.title(of: sessionId)) — \(model.displayName(accountId))")
            // One that macOS brought back (after a crash) shows its conversation, as if it was opened now.
            .onAppear { if !model.selectedSessions.contains(sessionId) { model.poppedOut.insert(sessionId) } }
            .onDisappear { model.poppedOut.remove(sessionId) }
            // Coming to this window clears its conversation's "finished, not opened" mark.
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
                model.markSeen()
            }
    }
}

/// The account's connected browsers (Claude in Chrome), from a conversation's More menu. Click one to open its profile on
/// this Mac (the first time, say which profile it is); ⋯ renames it or says where it is.
struct ConnectedBrowsersList: View {
    @Environment(AppModel.self) private var model
    let accountId: UUID
    @State private var renaming: String?
    @State private var newName = ""
    @State private var choosingProfile: String?
    @State private var showOtherProfiles = false

    var body: some View {
        let status = model.status(accountId)
        // In use first, then this Mac's, then other computers'.
        let browsers = (status.browsers ?? []).sorted { a, b in
            if a.inUse != b.inUse { return a.inUse }
            let aAway = a.elsewhere(model.browserLabel(a.deviceId, of: accountId))
            let bAway = b.elsewhere(model.browserLabel(b.deviceId, of: accountId))
            if aAway != bAway { return !aAway }
            return (a.connectedAt ?? .distantPast) > (b.connectedAt ?? .distantPast)
        }
        VStack(alignment: .leading, spacing: 10) {
            Text(title(status))
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.ink)
            if status.browsers?.isEmpty == true {
                Text("Open Chrome where the Claude extension is signed in to this account, then Refresh.")
                    .font(.caption).foregroundStyle(Theme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(browsers) { browser in
                row(browser)
            }
            if let error = status.browsersError {
                Text(error).font(.caption).foregroundStyle(Theme.caution)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack(spacing: 8) {
                Text(checked(status)).font(.caption2).foregroundStyle(Theme.inkTertiary)
                Spacer()
                if status.checkingBrowsers { ProgressView().controlSize(.mini) }
                Button("Refresh") { Task { await model.checkBrowsers(accountId) } }
                    .buttonStyle(QuietButtonStyle(compact: true))
                    .disabled(status.checkingBrowsers)
            }
        }
        .padding(12)
        .frame(width: 340, alignment: .leading)
    }

    private func title(_ status: AccountStatus) -> String {
        guard let list = status.browsers else { return status.checkingBrowsers ? "Checking the browsers…" : "Browsers" }
        switch list.count {
        case 0: return "No browser connected"
        case 1: return "1 browser connected"
        default: return "\(list.count) browsers connected"
        }
    }

    private func checked(_ status: AccountStatus) -> String {
        guard let date = status.browsersCheckedAt else {
            return status.browsersError != nil ? "Couldn't check" : "Not checked yet"
        }
        if abs(date.timeIntervalSinceNow) < 60 { return "Checked just now" }
        return "Checked " + RelativeDateTimeFormatter().localizedString(for: date, relativeTo: Date())
    }

    @ViewBuilder
    private func row(_ browser: ConnectedBrowser) -> some View {
        let label = model.browserLabel(browser.deviceId, of: accountId)
        let elsewhere = browser.elsewhere(label)
        let name = model.browserName(browser, of: accountId)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "globe")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(elsewhere ? AnyShapeStyle(Theme.remote) : AnyShapeStyle(Theme.inkTertiary))
                    .frame(width: 16)
                if renaming == browser.deviceId {
                    TextField("Name", text: $newName)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)
                        .onSubmit {
                            model.renameBrowser(browser.deviceId, of: accountId, to: newName)
                            renaming = nil
                        }
                        .onExitCommand { renaming = nil }
                } else {
                    Button { open(browser, label: label, elsewhere: elsewhere) } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 6) {
                                Text(Redaction.text(name))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Theme.ink)
                                    .lineLimit(1)
                                if browser.inUse {
                                    Text("In use").font(.caption2.weight(.medium)).foregroundStyle(Theme.accent)
                                }
                            }
                            Text(Redaction.text(subtitle(browser, label: label, elsewhere: elsewhere)))
                                .font(.caption2)
                                .foregroundStyle(elsewhere ? AnyShapeStyle(Theme.remote) : AnyShapeStyle(Theme.inkSecondary))
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(elsewhere ? "On another computer, so Lanes can't open it here"
                          : label?.profile != nil ? "Open this browser" : "Choose which Chrome profile on this Mac it is")
                }
                menu(browser, label: label, elsewhere: elsewhere, name: name)
            }
            if choosingProfile == browser.deviceId {
                profileChoices(browser, label: label)
                    .padding(.leading, 24)
            }
        }
    }

    private func subtitle(_ browser: ConnectedBrowser, label: BrowserLabel?, elsewhere: Bool) -> String {
        if elsewhere {
            return browser.osPlatform.map { "On another computer (\($0))" } ?? "On another computer"
        }
        if let profile = label?.profile { return profile.displayName }
        return "On this Mac · click to choose its profile"
    }

    private func open(_ browser: ConnectedBrowser, label: BrowserLabel?, elsewhere: Bool) {
        guard !elsewhere else { return }
        if label?.profile != nil {
            model.showBrowser(browser.deviceId, of: accountId)
        } else {
            withAnimation(.easeOut(duration: 0.15)) {
                choosingProfile = choosingProfile == browser.deviceId ? nil : browser.deviceId
            }
        }
    }

    private func menu(_ browser: ConnectedBrowser, label: BrowserLabel?, elsewhere: Bool, name: String) -> some View {
        Menu {
            Button("Rename…") {
                newName = name
                renaming = browser.deviceId
            }
            if label?.name != nil {
                Button("Use the Extension's Name (\(browser.name))") {
                    model.renameBrowser(browser.deviceId, of: accountId, to: "")
                }
            }
            Divider()
            Menu("Which Profile Is It?") {
                let profiles = model.extensionProfiles(for: accountId)
                if profiles.mine.isEmpty {
                    Text("None of this account's profiles has the Claude extension")
                }
                ForEach(profiles.mine) { install in
                    profileMenuItem(install, browser: browser, label: label)
                }
                if !profiles.others.isEmpty {
                    Divider()
                    Menu("Other Profiles") {
                        ForEach(profiles.others) { install in
                            profileMenuItem(install, browser: browser, label: label)
                        }
                    }
                }
            }
            Button {
                model.setBrowserElsewhere(browser.deviceId, of: accountId, to: elsewhere ? false : true)
            } label: {
                if elsewhere {
                    Label("On Another Computer", systemImage: "checkmark")
                } else {
                    Text("On Another Computer")
                }
            }
            if label?.profile != nil || label?.elsewhere != nil {
                Button("Forget Where It Is") {
                    model.setBrowserProfile(browser.deviceId, of: accountId, to: nil)
                    model.setBrowserElsewhere(browser.deviceId, of: accountId, to: nil)
                }
            }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 11, weight: .semibold))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Rename it, or say where it is")
    }

    private func profileMenuItem(_ install: ClaudeExtension.Install, browser: ConnectedBrowser,
                                 label: BrowserLabel?) -> some View {
        Button {
            model.setBrowserProfile(browser.deviceId, of: accountId, to: install.choice)
        } label: {
            if isChosen(install, label) {
                Label(Redaction.text(install.displayName), systemImage: "checkmark")
            } else {
                Text(Redaction.text(install.displayName))
            }
        }
    }

    private func isChosen(_ install: ClaudeExtension.Install, _ label: BrowserLabel?) -> Bool {
        label?.profile?.bundleIdentifier == install.bundleIdentifier
            && label?.profile?.profileDirectory == install.profile.directory
    }

    /// The first click on a browser: which profile on this Mac it is. Picking one opens it.
    /// This account's profiles show; everyone else's wait behind "Other Profiles".
    private func profileChoices(_ browser: ConnectedBrowser, label: BrowserLabel?) -> some View {
        let profiles = model.extensionProfiles(for: accountId)
        return VStack(alignment: .leading, spacing: 4) {
            Text("Which profile is it? Lanes opens it from now on.")
                .font(.caption2).foregroundStyle(Theme.inkSecondary)
            if profiles.mine.isEmpty {
                Text("None of this account's profiles has the Claude extension.")
                    .font(.caption2).foregroundStyle(Theme.inkTertiary)
            }
            ForEach(profiles.mine) { install in
                profileChoice(install, browser: browser)
            }
            if !profiles.others.isEmpty {
                Button {
                    withAnimation(.easeOut(duration: 0.15)) { showOtherProfiles.toggle() }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: showOtherProfiles ? "chevron.down" : "chevron.right")
                            .font(.system(size: 8, weight: .semibold))
                        Text("Other Profiles (\(profiles.others.count))")
                    }
                    .font(.caption2)
                    .foregroundStyle(Theme.inkTertiary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if showOtherProfiles {
                    ForEach(profiles.others) { install in
                        profileChoice(install, browser: browser)
                    }
                }
            }
            Button("It's on Another Computer") {
                model.setBrowserElsewhere(browser.deviceId, of: accountId, to: true)
                choosingProfile = nil
            }
            .buttonStyle(.plain)
            .font(.caption2)
            .foregroundStyle(Theme.remote)
        }
    }

    private func profileChoice(_ install: ClaudeExtension.Install, browser: ConnectedBrowser) -> some View {
        Button {
            model.setBrowserProfile(browser.deviceId, of: accountId, to: install.choice)
            choosingProfile = nil
            showOtherProfiles = false
            model.showBrowser(browser.deviceId, of: accountId)
        } label: {
            Text(Redaction.text(install.displayName))
                .font(.caption)
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
