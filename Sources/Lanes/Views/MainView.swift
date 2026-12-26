import SwiftUI
import LanesCore

/// The main window, like Claude's: conversations on the left; on the right, the open
/// conversation (or up to eight side by side), or a page: New session, Accounts, an account.
struct MainView: View {
    @Environment(AppModel.self) private var model
    @State private var showAddAccount = false
    @State private var renameText = ""
    @AppStorage("sidebarWidth") private var sidebarWidth = 264.0
    @State private var fullScreen = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            if model.sidebarShown {
                SidebarView(onAddAccount: { showAddAccount = true })
                    .frame(width: sidebarWidth)
                    .overlay(alignment: .trailing) { SidebarEdge(width: $sidebarWidth, line: !cards) }
                    .transition(reduceMotion ? .opacity : .move(edge: .leading))
                    // Its edge reaches a little over the page, so it can be caught from either side.
                    .zIndex(1)
            }
            detail
                .environment(\.barInset, model.sidebarShown ? 0 : buttonsWidth + 40)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.canvas)
                .overlay(alignment: .top) { notes }
                .accessibilityElement(children: .contain)
        }
        .overlay(alignment: .topLeading) { sidebarButton }
        // Hidden, not removed: terminals, scroll places and drafts stay as they are under Settings.
        // Disabled too, so its shortcuts and the Tab key leave it alone.
        .opacity(model.settingsPart == nil ? 1 : 0).disabled(model.settingsPart != nil)
        .allowsHitTesting(model.settingsPart == nil).accessibilityHidden(model.settingsPart != nil)
        .overlay {
            if let part = model.settingsPart {
                SettingsScreen(part: part).environment(\.barInset, buttonsWidth).overlay(alignment: .top) { message }.transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: model.settingsPart == nil)
        .ignoresSafeArea(.container, edges: .top)
        .background(WindowChrome(fullScreen: $fullScreen))
        .overlay { if model.showPalette { CommandPalette().transition(.opacity) } }
        .animation(.easeOut(duration: 0.12), value: model.showPalette)
        .modifier(SwitcherLayer())
        .navigationTitle(windowTitle)
        .sheet(isPresented: $showAddAccount) { AddAccountSheet() }
        .modifier(ProjectSheets())
        .alert(renamingTerminal ? "Rename terminal" : "Rename conversation", isPresented: renameShown) {
            TextField("Name", text: $renameText)
            Button("Rename") { if let id = model.renaming { model.rename(id, to: renameText) } }
            Button(renamingTerminal ? "Use the Folder's Name" : "Use \(renamingMaker.name)'s Name") {
                if let id = model.renaming { model.rename(id, to: "") }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(renamingTerminal ? "Lanes shows this name instead of the folder's."
                                  : "Lanes shows this name. \(renamingMaker.program) names each conversation by itself; this replaces that name in Lanes.")
        }
        .alert(profileTitle, isPresented: profileShown, presenting: model.profilePrompt) { prompt in
            Button("Create Chrome Profile") { model.createChromeProfile(prompt.accountId, opening: prompt.url) }
            Button("Keep Using \(model.account(prompt.accountId)?.browser.displayName ?? "This Browser")") {
                model.keepBrowser(prompt.accountId, opening: prompt.url)
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("A Chrome profile just for this account keeps its claude.ai sign-in apart, so both accounts can be open in Chrome at once. Sign in there once; Lanes opens it from then on.")
        }
        .confirmationDialog(removeTitle, isPresented: removeShown,
                            presenting: model.removingAccount.flatMap { model.account($0) }) { account in
            Button("Remove from Lanes") { Task { await model.removeAccount(account, signOutAndTrash: false) } }
            if model.trashBlocker(account) == nil {
                Button("Remove, Sign Out and Move Folder to Trash", role: .destructive) {
                    Task { await model.removeAccount(account, signOutAndTrash: true) }
                }
            }
        } message: { account in
            if let blocker = model.trashBlocker(account) {
                Text("Lanes forgets the account and keeps its folder and sign-in. \(blocker)")
            } else {
                Text("“Remove from Lanes” keeps the folder and sign-in, so you can add it again. The other choice signs it out and moves \(model.paths.displayPath(account.folder.url(home: model.paths.home))) to the Trash.")
            }
        }
        .onChange(of: model.renaming) { _, id in
            if let id { renameText = model.records.first { $0.id == id }?.customTitle ?? model.title(of: id) }
        }
        .onChange(of: model.pendingAddAccount, initial: true) { _, pending in
            guard pending else { return }
            model.pendingAddAccount = false
            showAddAccount = true
        }
        .onChange(of: model.pendingNewSession, initial: true) { _, pending in
            guard pending else { return }
            model.pendingNewSession = false
            model.openNewSession()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.becameActive()
        }
    }

    /// Several conversations share the window.
    private var cards: Bool { model.selectedSessions.count > 1 && !model.selectedSessions.contains { $0 == model.filledPane } && (model.together.comparing == nil || model.togetherShown == nil) }

    /// The room the window's buttons take at its left edge; none in full screen.
    private var buttonsWidth: CGFloat { fullScreen ? 8 : WindowChrome.buttonsWidth }

    /// Shows and hides the sidebar. It stays put, so a second click undoes the first.
    private var sidebarButton: some View {
        Button { withAnimation(.easeOut(duration: 0.18)) { model.sidebarShown.toggle() } } label: { Image(systemName: "sidebar.left") }
            .buttonStyle(BarButtonStyle())
            .help(model.sidebarShown ? "Hide the sidebar (⌃⌘S)" : "Show the sidebar (⌃⌘S)")
            .accessibilityLabel(model.sidebarShown ? "Hide the sidebar" : "Show the sidebar")
            .padding(.leading, buttonsWidth).frame(height: Theme.barHeight)
    }

    /// Short messages, over the page rather than in its way.
    @ViewBuilder private var notes: some View {
        VStack(spacing: 8) {
            if let banner = model.banner { note(banner) }
            if !model.sidebarShown, !model.resumable.isEmpty { ResumeBar(oneLine: true).modifier(Floating()) }
        }
        .padding(.top, Theme.barHeight + 4).padding(.horizontal, 16)
        .animation(.easeOut(duration: 0.15), value: model.banner)
    }

    /// The message, while Settings lies over the page it would show on.
    @ViewBuilder private var message: some View {
        if let banner = model.banner { note(banner).padding(.top, Theme.barHeight + 4).padding(.horizontal, 16) }
    }

    private func note(_ text: String) -> some View {
        BannerNote(text: text) { withAnimation(.easeOut(duration: 0.15)) { model.banner = nil } }
    }

    private var profileShown: Binding<Bool> {
        Binding(get: { model.profilePrompt != nil }, set: { if !$0 { model.profilePrompt = nil } })
    }

    private var profileTitle: String {
        "Give \(model.displayName(model.profilePrompt?.accountId)) its own Chrome profile?"
    }

    private var removeShown: Binding<Bool> {
        Binding(get: { model.removingAccount != nil }, set: { if !$0 { model.removingAccount = nil } })
    }

    private var removeTitle: String {
        "Remove \(model.displayName(model.removingAccount))?"
    }

    private var renameShown: Binding<Bool> {
        Binding(get: { model.renaming != nil }, set: { if !$0 { model.renaming = nil } })
    }

    private var renamingMaker: Maker { model.renaming.map(model.maker(of:)) ?? .claude }

    private var renamingTerminal: Bool {
        model.renaming.map(model.isTerminal) ?? false
    }

    private var windowTitle: String {
        let open = model.selectedSessions
        // A conversation's header shows its name; the window doesn't repeat it.
        if open.count == 1 { return "Lanes" }
        if open.count > 1 { return "\(open.count) conversations" }
        switch model.page {
        case .home: return "Lanes"
        case .newSession: return "New session"
        case .account(let id): return model.displayName(id)
        case .schedules: return "Scheduled"
        case .remote: return "Other computers"
        case .history: return "All conversations"
        case .projects: return "Projects"
        case .project(let id): return model.project(id)?.name ?? "Projects"
        }
    }

    @ViewBuilder private var detail: some View {
        if !model.selectedSessions.isEmpty {
            SessionGrid()
        } else if case .project(let id) = model.page, model.project(id) != nil {
            ProjectPage(id: id).id(id)
        } else {
            VStack(spacing: 0) {
                // The pages' own bar: empty, level with the window's buttons, and it moves the window.
                WindowDragArea().frame(height: Theme.barHeight)
                page.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    @ViewBuilder private var page: some View {
        switch model.page {
        case .newSession:
            // A new identity for each request: the page reads its preset only when it appears,
            // so one already showing would ignore "Resume Earlier Conversation…" for another account.
            NewSessionPage()
                .id(model.newSessionRequest)
        case .schedules: SchedulesPage()
        case .remote: OtherComputersPage()
        case .projects, .project: ProjectsPage()
        case .history(let id): HistoryPage(accountId: id).id(id)
        case .account(let id) where model.account(id) != nil:
            AccountView(accountId: id, onNewSession: { model.openNewSession(accountId: id) },
                        onResumeEarlier: { model.openNewSession(accountId: id, earlier: true) })
        default:
            WelcomeView(onAddAccount: { showAddAccount = true })
        }
    }
}

/// The sidebar's edge: drag it to make the sidebar wider or narrower.
private struct SidebarEdge: View {
    @Binding var width: Double
    /// Off beside several panes: they're cards on the sidebar's own colour.
    let line: Bool
    @State private var start: Double?

    var body: some View {
        Rectangle().fill(Theme.line).opacity(line ? 1 : 0).frame(width: 1)
            .overlay(Color.clear.frame(width: 9).contentShape(Rectangle())
                .resizePointer(columns: true)
                .onTapGesture(count: 2) { width = 264 }
                .gesture(DragGesture(coordinateSpace: .global).onChanged { drag in
                    let from = start ?? width
                    start = from
                    width = min(420, max(210, from + drag.translation.width))
                }.onEnded { _ in start = nil }))
    }
}

/// Sets a note apart from the page it lies over.
private struct Floating: ViewModifier {
    @Environment(\.lanesGlass) private var glass

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
        content
            .background { if glass { shape.fill(.regularMaterial) } }
            .overlay(shape.strokeBorder(Theme.line, lineWidth: 1))
            .background(shape.fill(.black.opacity(0.2)).shadow(color: .black.opacity(0.28), radius: 14, y: 5))
    }
}

/// A message at the top of the page, until you close it.
private struct BannerNote: View {
    let text: String
    let onClose: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            // A line limit, never `fixedSize`: see `Notice`.
            Text(text).font(.system(size: 13)).lineSpacing(2).foregroundStyle(Theme.ink).lineLimit(6).textSelection(.enabled)
                .padding(.vertical, 9)
            Button(action: onClose) { Image(systemName: "xmark").font(.system(size: 11, weight: .medium)) }
                .buttonStyle(BarButtonStyle(size: CGSize(width: 24, height: 24))).padding(.top, 5)
                .help("Close").accessibilityLabel("Close this message")
        }
        .padding(.leading, 14).padding(.trailing, 6)
        .background(Theme.bubble, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .modifier(Floating())
        .frame(maxWidth: 560)
        .transition(.opacity)
        .accessibilityElement(children: .contain)
    }
}

struct IdentifiedUUID: Identifiable {
    let id: UUID
}

/// "3 sessions were running when Lanes quit": a small card at the foot of the sidebar (or a strip
/// over the page, while the sidebar's hidden). Any that are open somewhere else now (Terminal, the Claude
/// app) stay out of Resume all, and the card says which.
struct ResumeBar: View {
    @Environment(AppModel.self) private var model

    /// Over a page: a strip rather than a card.
    var oneLine = false

    var body: some View {
        let elsewhere = model.resumable.filter(model.openElsewhere)
        let title = model.resumingAll ? "Resuming, \(model.resumable.count) to go"
            : model.resumable.count == 1 ? "1 session was running" : "\(model.resumable.count) sessions were running"
        Group {
            if oneLine {
                HStack(spacing: 12) {
                    Text(title).font(.system(size: 13)).foregroundStyle(Theme.ink).lineLimit(1).help(note(elsewhere) ?? "When Lanes last quit.")
                    buttons(elsewhere)
                }
                .padding(.leading, 14).padding(.trailing, 6).frame(height: 36)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.ink).lineLimit(1)
                        // A few lines at most, never `fixedSize`: SwiftUI measures the window's minimum
                        // size at a tiny width, where a fixed-height note grows tall enough to push the
                        // whole window's content off its top edge.
                        Text(note(elsewhere) ?? "When Lanes last quit.").font(.system(size: 12)).foregroundStyle(Theme.inkSecondary).lineLimit(5)
                            .help(note(elsewhere) ?? "")
                    }
                    buttons(elsewhere)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(Theme.bubble, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
    }

    private func buttons(_ elsewhere: [SessionRecord]) -> some View {
        HStack(spacing: 4) {
            Button("Resume all") { Task { await model.resumeAll() } }
                .buttonStyle(CardButtonStyle(filled: true))
                .disabled(model.resumingAll || elsewhere.count == model.resumable.count)
            Button("Not now") { withAnimation(.easeOut(duration: 0.15)) { model.resumable = [] } }
                .buttonStyle(CardButtonStyle(filled: false))
        }
    }

    /// Which of them are open somewhere else now, if any.
    private func note(_ elsewhere: [SessionRecord]) -> String? {
        guard !elsewhere.isEmpty else { return nil }
        let one = elsewhere.count == 1
        let all = elsewhere.count == model.resumable.count
        let who = one ? "“\(model.title(of: elsewhere[0].id))” is"
            : all ? (elsewhere.count == 2 ? "Both are" : "All \(elsewhere.count) are")
            : "\(elsewhere.count) of them are"
        let it = one ? "it" : "them"
        let leftOut = all ? "" : ", so Resume all leaves \(it) out"
        return "\(who) open somewhere else now, like Terminal or the Claude app\(leftOut). Close \(it) there to continue \(it) here."
    }
}

/// The two buttons on a small card: one filled in grey, one plain words.
private struct CardButtonStyle: ButtonStyle {
    let filled: Bool
    func makeBody(configuration: Configuration) -> some View { Styled(configuration: configuration, filled: filled) }

    private struct Styled: View {
        let configuration: Configuration
        let filled: Bool
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        var body: some View {
            configuration.label.font(.system(size: 12, weight: .medium))
                .foregroundStyle(filled || hovering ? AnyShapeStyle(Theme.ink) : AnyShapeStyle(Theme.inkSecondary))
                .padding(.horizontal, 10).frame(height: 24)
                .background {
                    let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
                    if filled { shape.fill(Theme.selected) }
                    if hovering, isEnabled { shape.fill(Theme.hover) }
                }
                .opacity(isEnabled ? configuration.isPressed ? 0.7 : 1 : 0.45)
                .contentShape(Rectangle()).onHover { hovering = $0 }
        }
    }
}
