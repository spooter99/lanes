import SwiftUI
import AppKit
import LanesCore

/// The sidebar, like Claude's: New session and Search at the top; then the conversations, pinned ones
/// first and the rest by account, by project or by day; Accounts and Settings at the bottom. Click a
/// conversation to open it. ⌥-click opens it beside the others, ⌘-click too, or takes it away again;
/// ⌥⌘-click gives it a window of its own.
struct SidebarView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.lanesGlass) private var glass
    let onAddAccount: () -> Void
    /// The row that's being brought into view, and what scrolls.
    @State private var sought: UUID?
    @State private var scroll: NSScrollView?
    /// Accounts folded away, by id: they stay so next time.
    @AppStorage("foldedAccounts") private var folded = ""
    /// Pinned ones and projects folded away, a line for each.
    @AppStorage("foldedGroups") private var foldedGroups = ""
    /// Projects whose chats show, by id.
    @AppStorage("openProjects") private var openProjects = ""
    /// Groups showing all their conversations, not just the first few.
    @State private var showingAll: Set<ConversationGroup.Kind> = []
    /// The row the arrow keys are on, while the sidebar has the keyboard.
    @State private var cursor: UUID?
    @FocusState private var hasKeyboard: Bool
    /// A name is being changed in the list: the keys are for its field.
    private var isRenaming: Bool { BarState.shared.renamingRow != nil }
    /// How many of an account's or a project's conversations show before "Show more".
    private let shortList = 7

    var body: some View {
        VStack(spacing: 0) {
            WindowDragArea().frame(height: Theme.barHeight)
            VStack(spacing: 0) {
                NavRow(title: "New session", systemImage: "square.and.pencil", hint: "⌘N", active: model.selectedSessions.isEmpty && model.page == .newSession) {
                    model.openNewSession()
                }
                .disabled(!model.hasAnyone)
                NavRow(title: "Search", systemImage: "magnifyingglass", hint: "⌘K", active: false) { model.showPalette = true }
                    .help("Find a conversation, a folder or an action")
                NavRow(title: "Projects", systemImage: "square.stack.3d.up", active: model.selectedSessions.isEmpty && model.page == .projects) { model.openPage(.projects) }
                    .help("Streams of work, each with one place to talk to it")
                NavRow(title: "Scheduled", systemImage: "calendar", active: model.selectedSessions.isEmpty && model.page == .schedules) { model.openPage(.schedules) }
                    .disabled(!model.hasAnyone)
                NavRow(title: "Other computers", systemImage: "laptopcomputer", active: model.selectedSessions.isEmpty && model.page == .remote) { model.openPage(.remote) }
                    .help("Your accounts' sessions that run somewhere else").disabled(model.accounts.isEmpty)
            }
            .padding(.bottom, 8)

            // With projects, each of the two has its heading in the list itself.
            if !model.records.isEmpty, model.projectsInSidebar.isEmpty { ListHeading().padding(.bottom, 2) }
            list

            if !model.resumable.isEmpty { ResumeBar().padding(.horizontal, 8).padding(.top, 8) }
            HStack(spacing: 0) {
                NavRow(title: "Accounts", systemImage: "person.2", active: model.selectedSessions.isEmpty && ![.newSession, .schedules, .remote, .projects].contains(model.page) && !showsHistory && model.shownProject == nil, quiet: true) {
                    model.openPage(.home)
                }
                Button { model.openSettings() } label: { Image(systemName: "gearshape") }
                    .buttonStyle(BarButtonStyle()).help("Settings (⌘,)").accessibilityLabel("Settings")
                    .padding(.trailing, 8)
            }
            .padding(.vertical, 8)
        }
        .background(Theme.chrome)
        // VoiceOver reads each part of the window to its end, instead of line by line across all of them.
        .accessibilityElement(children: .contain).accessibilityLabel("Sidebar")
    }

    private var showsHistory: Bool { if case .history = model.page { return true } else { return false } }

    // MARK: Conversations

    private var list: some View {
        let groups = model.sidebarGroups, how = model.preferences.sidebar
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: glass ? [] : .sectionHeaders) {
                    ScrollFinder { scroll = $0 }.frame(height: 0)
                    // One that's already open asks where you're looking; the list doesn't move down to say so again.
                    if !waiting.isEmpty { NeedsYouList(waiting: waiting).padding(.horizontal, 8).padding(.bottom, 8) }
                    if model.accounts.isEmpty, model.makersShown.isEmpty { MoreRow(title: "Add an account", action: onAddAccount) }
                    if !model.remoteSessions.isEmpty, !how.runningOnly {
                        ForEach(model.remoteSessions, id: \.session) { RemoteSessionRow(account: $0.account, session: $0.session) }
                        Color.clear.frame(height: 10)
                    }
                    projects
                    ForEach(groups) { group in
                        Section {
                            if !isFolded(group.kind) { conversations(in: group, how: how) }
                            Color.clear.frame(height: 10)
                        } header: {
                            header(group)
                        }
                    }
                    if how.runningOnly {
                        if groups.isEmpty { nothingRuns }
                    } else if groups.isEmpty, !model.makersShown.isEmpty {
                        // Nobody's lane is there yet, and with it the way to what an agent did before Lanes.
                        MoreRow(title: "Earlier conversations") { model.openPage(.history(nil)) }
                    } else if how.grouping != .account {
                        // What Claude Code has saved beyond this list, of every account.
                        let earlier = model.accounts.reduce(0) { $0 + model.earlierCount($1.id) } + model.makersShown.reduce(0) { $0 + model.earlier(of: $1).count }
                        if earlier > 0 { MoreRow(title: "\(earlier) earlier") { model.openPage(.history(nil)) } }
                    }
                }
            }
            .scrollIndicators(.never).coordinateSpace(.named(Self.space))
            // A row that's scrolled to stands clear of the fade.
            .safeAreaPadding(.bottom, 14)
            // Rows fade out at the foot of the list rather than being cut.
            .overlay(alignment: .bottom) { if !glass { Fade(color: Theme.chrome, height: 16).rotationEffect(.degrees(180)) } }
            // By Tab, not by a click: after a click the cursor belongs in the conversation.
            .focusable(interactions: .activate)
            .focused($hasKeyboard)
            .focusEffectDisabled()
            .onKeyPress(keys: [.downArrow, .upArrow]) { press in
                guard !isRenaming else { return .ignored }
                move(press.key == .downArrow ? 1 : -1, proxy)
                return .handled
            }
            .onKeyPress(keys: [.return, .space]) { press in
                guard let cursor, !isRenaming else { return .ignored }
                if press.modifiers.isSuperset(of: [.command, .option]) { model.openInOwnWindow(cursor) }
                else if !press.modifiers.isDisjoint(with: [.command, .option]) { model.showBeside(cursor) } else { model.openRow(cursor) }
                return .handled
            }
            .onChange(of: hasKeyboard) { _, has in cursor = has && !isRenaming ? model.selectedSessions.first ?? model.shownProject?.id ?? visible.first : nil }
            .onChange(of: model.selectedSessions) { old, new in
                // Without an animation: one that's still running while the window changes size sends
                // macOS round in circles laying the window out, until it gives up and quits Lanes.
                if let opened = new.first(where: { !old.contains($0) }) {
                    bring(opened, proxy)
                    // What stands under another isn't shown without it.
                    if let head = model.record(opened)?.beside { bring(head, proxy) }
                }
            }
            .onHover { model.holdOrder = $0 }
            .accessibilityLabel("Conversations")
        }
    }

    /// The projects, each with its chats folded under it.
    @ViewBuilder private var projects: some View {
        let list = model.projectsInSidebar
        if !list.isEmpty {
            ProjectsHeading()
            ForEach(list) { project in
                let folded = !openProjects.contains(project.id.uuidString), row = model.row(of: project)
                ProjectRow(project: project, folded: folded, cursor: cursor == row) { foldChats(of: project) }.id(row)
                let shown = projectChats(project)
                ForEach(shown, id: \.self) { id in ConversationRow(id: id, cursor: cursor == id, inProject: true) { open(id) }.id(id) }
                if !folded {
                    let chats = model.listedChats(in: project)
                    if shown.count < chats.count { MoreRow(title: "Show all \(chats.count)") { model.openOverview(project.id, at: .chats) } }
                }
            }
            Color.clear.frame(height: 10)
            if !model.records.isEmpty { ListHeading().padding(.bottom, 2) }
        }
    }

    /// The ones to show under it; folded, only one that's open.
    private func projectChats(_ project: LanesProject) -> [UUID] {
        let ids = model.listedChats(in: project).map(\.id)
        guard openProjects.contains(project.id.uuidString) else { return ids.filter(model.selectedSessions.contains) }
        guard ids.count > shortList + 1 else { return ids }
        return ids.enumerated().filter { $0.offset < shortList || model.isRunning($0.element) || model.selectedSessions.contains($0.element) || model.isUnread($0.element) }.map(\.element)
    }

    private func foldChats(of project: LanesProject) {
        let id = project.id.uuidString
        openProjects = openProjects.contains(id) ? openProjects.replacingOccurrences(of: id + " ", with: "") : openProjects + id + " "
    }

    private var waiting: [SessionRecord] { model.waiting.filter { !model.selectedSessions.contains($0.id) && !model.chatsInPanes.contains($0.id) } }

    @ViewBuilder private func header(_ group: ConversationGroup) -> some View {
        switch group.kind {
        case .account(let id):
            if let account = model.account(id) {
                AccountHeader(account: account, folded: isFolded(group.kind)) { fold(group.kind) }
            } else if let maker = Maker(lane: id) {
                AgentHeader(maker: maker, folded: isFolded(group.kind)) { fold(group.kind) }
            }
        case .all: EmptyView()
        case .pinned, .project, .day: GroupHeader(group: group, folded: isFolded(group.kind)) { fold(group.kind) }
        }
    }

    @ViewBuilder private func conversations(in group: ConversationGroup, how: SidebarArrangement) -> some View {
        let ids = shown(group)
        let lane: UUID? = if case .account(let id) = group.kind { id } else { nil }
        ForEach(rows(ids, in: group), id: \.id) { row in
            ConversationRow(id: row.id, cursor: cursor == row.id, lane: lane, under: row.under, more: row.more) { open(row.id) }.id(row.id)
                .background { if sought == row.id, !glass { Color.clear.onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Self.space)).minY } action: { uncover($0) } } }
        }
        if showingAll.contains(group.kind) || ids.count < group.ids.count { showMore(group.kind, hidden: group.ids.count - ids.count) }
        if case .account(let id) = group.kind, !how.runningOnly {
            let earlier = model.earlierCount(id)
            if group.ids.isEmpty, earlier == 0 {
                let own = model.records.filter { $0.accountId == id }
                Text(own.isEmpty ? "No conversations yet" : own.allSatisfy(\.pinned) ? "All pinned, above" : own.contains { $0.project != nil } ? "All in projects, above" : "All above, beside others").font(.system(size: 12)).foregroundStyle(Theme.inkTertiary)
                    .padding(.leading, SidebarMetrics.textStart).frame(height: 24)
            }
            // What Claude Code has saved beyond this list: from before Lanes, Terminal or the Claude app.
            if earlier > 0, showingAll.contains(group.kind) || ids.count == group.ids.count {
                MoreRow(title: "\(earlier) earlier") { model.openPage(.history(id)) }
            } else if let maker = Maker(lane: id), model.crew.earlier[maker]?.readAt == nil, model.crew.status(maker).isReady, ids.count == group.ids.count {
                // How many isn't known until its program is asked, which happens as the page opens.
                MoreRow(title: "Earlier…") { model.openPage(.history(id)) }
            }
        }
    }

    /// Each with the one it stands under, if any, and whether another comes after it there.
    private func rows(_ ids: [UUID], in group: ConversationGroup) -> [(id: UUID, under: UUID?, more: Bool)] {
        var head: UUID?
        return ids.enumerated().map { n, id in
            guard group.under.contains(id) else { head = id; return (id, nil, false) }
            return (id, head, ids.indices.contains(n + 1) && group.under.contains(ids[n + 1]))
        }
    }

    private var nothingRuns: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Nothing is running").font(.system(size: 12)).foregroundStyle(Theme.inkTertiary)
                .padding(.leading, SidebarMetrics.textStart).frame(height: 24)
            MoreRow(title: "Show all") { model.updatePreferences { $0.sidebar.runningOnly = false } }
        }
    }

    /// Plain click opens one. ⌥-click opens it beside the others, as in Claude's app; ⌘-click does too,
    /// or takes it away again, as ⌘ does in any list on the Mac; both together open it in a window of
    /// its own. ⇧-click opens everything from the last one to it.
    private func open(_ id: UUID) {
        let keys = NSApp.currentEvent?.modifierFlags ?? []
        let open = model.selectedSessions
        // Even when it's the one that's open already.
        model.setUnread(id, false)
        if keys.isSuperset(of: [.command, .option]) {
            model.openInOwnWindow(id)
        } else if keys.contains(.option), !open.isEmpty {
            if open.contains(id) { model.goTo(id) } else { model.showBeside(id) }
        } else if keys.contains(.shift), let last = open.last, let from = visible.firstIndex(of: last), let to = visible.firstIndex(of: id) {
            model.selectSessions(Set(open).union(visible[min(from, to)...max(from, to)]), sidebarOrder: visible)
        } else if keys.contains(.command), !open.isEmpty {
            model.selectSessions(Set(open).symmetricDifference([id]), sidebarOrder: visible)
        } else {
            model.show(id)
            // Already open: the click still means "I'll write here".
            if open == [id], model.showsChat(id) { model.chat(id).focusRequests += 1 }
        }
    }

    /// A row that's sought is `y` below the list's top, where a heading may be.
    private func uncover(_ y: CGFloat) {
        guard y < SidebarMetrics.heading, let scroll else { return }
        let clip = scroll.contentView
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: max(0, clip.bounds.minY + y - SidebarMetrics.heading)))
        scroll.reflectScrolledClipView(clip)
    }

    private static let space = "conversations"

    private func move(_ step: Int, _ proxy: ScrollViewProxy) {
        let rows = visible
        guard !rows.isEmpty else { return }
        let next = cursor.flatMap(rows.firstIndex).map { min(rows.count - 1, max(0, $0 + step)) } ?? (step > 0 ? 0 : rows.count - 1)
        cursor = rows[next]
        bring(rows[next], proxy)
    }

    /// Scrolls a row into view, and out from under the heading that stays at the top.
    private func bring(_ id: UUID, _ proxy: ScrollViewProxy) {
        sought = id
        proxy.scrollTo(id)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { if sought == id { sought = nil } }
    }

    private var visible: [UUID] {
        model.projectsInSidebar.flatMap { [model.row(of: $0)] + projectChats($0) } + visibleInGroups
    }

    private var visibleInGroups: [UUID] { model.sidebarGroups.filter { !isFolded($0.kind) }.flatMap(shown) }

    /// An account's or a project's first few, plus any further down that are running, open or not
    /// looked at yet. Days are read down the page, so they show whole.
    private func shown(_ group: ConversationGroup) -> [UUID] {
        switch group.kind {
        case .pinned, .day, .all: return group.ids
        case .account, .project: break
        }
        guard !showingAll.contains(group.kind) else { return group.ids }
        return group.shortened(to: shortList) { model.isRunning($0) || model.selectedSessions.contains($0) || model.isUnread($0) }
    }

    private func showMore(_ kind: ConversationGroup.Kind, hidden: Int) -> some View {
        let all = showingAll.contains(kind)
        return MoreRow(title: all ? "Show fewer" : "Show \(hidden) more") {
            withAnimation(.easeOut(duration: 0.15)) {
                if all { showingAll.remove(kind) } else { showingAll.insert(kind) }
            }
        }
    }

    private func isFolded(_ kind: ConversationGroup.Kind) -> Bool {
        if case .account(let id) = kind { return folded.contains(id.uuidString) }
        return Self.line(kind).map { foldedGroups.split(separator: "\n").contains(Substring($0)) } ?? false
    }

    private func fold(_ kind: ConversationGroup.Kind) {
        withAnimation(.easeOut(duration: 0.15)) {
            if case .account(let id) = kind {
                folded = isFolded(kind) ? folded.replacingOccurrences(of: id.uuidString + " ", with: "") : folded + id.uuidString + " "
            } else if let line = Self.line(kind) {
                let others = foldedGroups.split(separator: "\n").map(String.init).filter { $0 != line }
                foldedGroups = (isFolded(kind) ? others : others + [line]).joined(separator: "\n")
            }
        }
    }

    /// How a folded group is remembered; nil for those that don't fold.
    private static func line(_ kind: ConversationGroup.Kind) -> String? {
        switch kind {
        case .pinned: "pinned"
        case .project(let path): path
        case .account, .day, .all: nil
        }
    }
}

/// Over the projects. Under the pointer: a new one.
private struct ProjectsHeading: View {
    @Environment(AppModel.self) private var model
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 0) {
            Text("Projects").font(.system(size: 12)).foregroundStyle(Theme.inkTertiary).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            Button { model.makeProject() } label: { Image(systemName: "plus").font(.system(size: 12)) }
                .buttonStyle(BarButtonStyle(size: CGSize(width: 24, height: 22))).help("New project (⌥⌘N)").accessibilityLabel("New project").opacity(hovering ? 1 : 0)
        }
        .padding(.leading, SidebarMetrics.iconStart).padding(.trailing, 2).frame(height: 24).contentShape(Rectangle())
        .padding(.horizontal, 8).padding(.bottom, 2).onHover { hovering = $0 }
    }
}

/// Over the list: what it shows, and (under the pointer) how it's grouped and ordered.
private struct ListHeading: View {
    @Environment(AppModel.self) private var model
    @State private var hovering = false

    var body: some View {
        let how = model.preferences.sidebar
        HStack(spacing: 0) {
            Text(how.runningOnly ? "Running" : "Conversations").font(.system(size: 12)).foregroundStyle(Theme.inkTertiary)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            Menu { ArrangementMenu() } label: { Image(systemName: "line.3.horizontal.decrease").font(.system(size: 12)) }
                .menuStyle(.button).buttonStyle(BarButtonStyle(on: how.runningOnly, size: CGSize(width: 24, height: 22))).menuIndicator(.hidden).fixedSize()
                .help("Group and sort").accessibilityLabel("Group and sort")
                // It stays while something's left out of the list.
                .opacity(hovering || how.runningOnly ? 1 : 0)
        }
        .padding(.leading, SidebarMetrics.iconStart).padding(.trailing, 2).frame(height: 24)
        .contentShape(Rectangle())
        .padding(.horizontal, 8)
        .onHoverHoldingMenus($hovering)
        .contextMenu { ArrangementMenu() }
    }
}

/// How the sidebar's list is grouped and ordered: behind its heading, and in the View menu.
struct ArrangementMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View { ArrangementChoices(model: model) }
}

struct ArrangementChoices: View {
    let model: AppModel

    var body: some View {
        Picker("Group by", selection: choice(\.grouping)) {
            Text("Account").tag(SidebarArrangement.Grouping.account)
            Text("Project").tag(SidebarArrangement.Grouping.project)
            Text("None").tag(SidebarArrangement.Grouping.none)
        }
        .pickerStyle(.inline)
        Picker("Sort by", selection: choice(\.sorting)) {
            Text("Last active").tag(SidebarArrangement.Sorting.lastActive)
            Text("Name").tag(SidebarArrangement.Sorting.name)
        }
        .pickerStyle(.inline)
        Divider()
        Toggle("Only What's Running", isOn: choice(\.runningOnly))
        Button("All Conversations…") { model.openPage(.history(nil)) }
    }

    private func choice<Value>(_ path: WritableKeyPath<SidebarArrangement, Value>) -> Binding<Value> {
        Binding(get: { model.preferences.sidebar[keyPath: path] }, set: { value in model.updatePreferences { $0.sidebar[keyPath: path] = value } })
    }
}

/// From the conversation above, down to the row and in to it; and on to the next one there.
private struct UnderLine: Shape {
    let goesOn: Bool

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let x = rect.midX.rounded() + 0.5, y = rect.midY.rounded() + 0.5, turn: CGFloat = 5
        path.move(to: CGPoint(x: x, y: rect.minY))
        path.addLine(to: CGPoint(x: x, y: y - turn))
        path.addQuadCurve(to: CGPoint(x: x + turn, y: y), control: CGPoint(x: x, y: y))
        path.addLine(to: CGPoint(x: rect.maxX + 2, y: y))
        if goesOn { path.move(to: CGPoint(x: x, y: y - turn)); path.addLine(to: CGPoint(x: x, y: rect.maxY)) }
        return path
    }
}

/// Every row's icon sits in one column and its text starts on one line.
enum SidebarMetrics {
    static let row: CGFloat = 28
    static let icon: CGFloat = 16
    static let iconStart: CGFloat = 6
    static let gap: CGFloat = 7
    /// An account's name, which stays at the top while its conversations scroll by.
    static let heading: CGFloat = 28
    /// From the sidebar's edge: the row's margin, then the icon's column.
    static let textStart: CGFloat = 8 + iconStart + icon + gap
}

/// A row's fill: open, under the pointer, or where the arrow keys are.
struct RowFill: ViewModifier {
    var selected = false
    var hovering = false
    var cursor = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous)
        content
            .frame(maxWidth: .infinity, minHeight: SidebarMetrics.row - 1, maxHeight: SidebarMetrics.row - 1, alignment: .leading)
            .background(selected ? AnyShapeStyle(Theme.selected) : hovering || cursor ? AnyShapeStyle(Theme.hover) : AnyShapeStyle(.clear), in: shape)
            .overlay { if cursor { shape.strokeBorder(Theme.inkTertiary, lineWidth: 1) } }
            // A point between neighbours, so two open ones don't run together; the click reaches across it.
            .padding(.vertical, 0.5)
            .contentShape(Rectangle())
            .padding(.horizontal, 8)
    }
}

/// A session on another computer. It opens on claude.ai, which the arrow says.
private struct RemoteSessionRow: View {
    @Environment(AppModel.self) private var model
    let account: Account
    let session: RemoteSession
    @State private var hovering = false

    var body: some View {
        Button { model.openRemoteSession(session, of: account.id) } label: {
            HStack(spacing: SidebarMetrics.gap) {
                Image(systemName: "laptopcomputer").font(.system(size: 11)).foregroundStyle(account.color.color).frame(width: SidebarMetrics.icon)
                Text(Redaction.text(session.name)).font(.system(size: 13)).foregroundStyle(Theme.inkSecondary).lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "arrow.up.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.inkTertiary).opacity(hovering ? 1 : 0)
            }
            .padding(.leading, SidebarMetrics.iconStart).padding(.trailing, 8)
            .modifier(RowFill(hovering: hovering))
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
        .help("On another computer. Opens on claude.ai, as \(model.displayName(account)).")
        .accessibilityLabel("\(session.name), on another computer")
        .contextMenu { RemoteSessionMenu(account: account, session: session) }
    }
}

/// A row at the top or the bottom of the sidebar: New session, Search, Accounts.
private struct NavRow: View {
    let title: String
    let systemImage: String
    var hint: String?
    let active: Bool
    var quiet = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: SidebarMetrics.gap) {
                Image(systemName: systemImage).font(.system(size: 13)).frame(width: SidebarMetrics.icon)
                    .foregroundStyle(quiet || !active ? AnyShapeStyle(Theme.inkSecondary) : AnyShapeStyle(Theme.ink))
                Text(title).font(.system(size: 13)).foregroundStyle(quiet && !hovering && !active ? AnyShapeStyle(Theme.inkSecondary) : AnyShapeStyle(Theme.ink))
                Spacer(minLength: 4)
                if let hint, hovering { Text(hint).font(.system(size: 11.5)).foregroundStyle(Theme.inkTertiary) }
            }
            .padding(.leading, SidebarMetrics.iconStart).padding(.trailing, 8)
            .modifier(RowFill(selected: active, hovering: hovering))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

struct MoreRow: View {
    let title: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 12)).foregroundStyle(hovering ? AnyShapeStyle(Theme.inkSecondary) : AnyShapeStyle(Theme.inkTertiary))
                .padding(.leading, SidebarMetrics.textStart - 8)
                .modifier(RowFill(hovering: hovering))
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
    }
}

/// An account's name over its conversations, which stays in view while they scroll. A click folds
/// them away; under the pointer: a new session, and everything else in a menu. Drag it to put the
/// accounts in another order.
private struct AccountHeader: View {
    @Environment(AppModel.self) private var model
    @Environment(\.lanesGlass) private var glass
    let account: Account
    let folded: Bool
    let onFold: () -> Void
    @State private var hovering = false
    @State private var dropping = false

    var body: some View {
        let status = model.status(account.id)
        let signedOut = status.auth.map { !$0.loggedIn } ?? false
        HStack(spacing: SidebarMetrics.gap) {
            AccountDot(color: account.color, size: 7).frame(width: SidebarMetrics.icon)
            Text(model.displayName(account)).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.inkSecondary)
                .lineLimit(1).truncationMode(.middle)
            Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.inkTertiary)
                .rotationEffect(.degrees(folded ? 0 : 90))
                .opacity(hovering || folded ? 1 : 0)
            Spacer(minLength: 2)
            if signedOut {
                // One click starts the sign-in (on the account's page).
                Button("Sign in") {
                    model.openPage(.account(account.id))
                    model.pendingSignIn = account.id
                }
                .buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.caution)
                .padding(.trailing, 6)
                .disabled(model.claudePath == nil)
                .help("Not signed in. Click to sign in.")
            } else if hovering {
                HStack(spacing: 0) {
                    Menu { menu(signedOut: signedOut) } label: { Image(systemName: "ellipsis").font(.system(size: 12)) }
                        .menuStyle(.button).menuIndicator(.hidden).fixedSize().accessibilityLabel("More for \(model.displayName(account))")
                    // One click: a session for this account in its last folder.
                    Button { model.quickStart(accountId: account.id) } label: { Image(systemName: "plus").font(.system(size: 12)) }
                        .help("New session in \(model.lastFolder(of: account.id).map { model.paths.displayPath($0) } ?? "a folder")")
                        .accessibilityLabel("New session for \(model.displayName(account))")
                }
                .buttonStyle(BarButtonStyle(size: CGSize(width: 24, height: 22)))
            } else {
                if folded { FoldedMark(ids: model.ordered(account.id).filter { !$0.pinned }.map(\.id)) }
                LowUsage(usage: status.usage)
            }
        }
        .padding(.leading, SidebarMetrics.iconStart).padding(.trailing, 2)
        .frame(height: SidebarMetrics.row)
        .contentShape(Rectangle())
        .onTapGesture(perform: onFold)
        .padding(.horizontal, 8)
        // The rows pass under it. (In the Glass look the sidebar is see-through, so there it scrolls along.)
        .background { if !glass { Rectangle().fill(Theme.chrome) } }
        .overlay(alignment: .top) { if dropping { Capsule().fill(Theme.ink).frame(height: 2).padding(.horizontal, 12) } }
        .onHoverHoldingMenus($hovering)
        .draggable(account.id.uuidString)
        .dropDestination(for: String.self) { ids, _ in
            guard let id = ids.first.flatMap(UUID.init(uuidString:)), model.account(id) != nil else { return false }
            withAnimation(.easeOut(duration: 0.15)) { model.moveAccount(id, to: account.id) }
            return true
        } isTargeted: { dropping = $0 }
        .contextMenu { menu(signedOut: signedOut) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Account: \(model.displayName(account))")
        .accessibilityAddTraits(.isHeader)
        .accessibilityAction(named: folded ? "Show conversations" : "Hide conversations", onFold)
    }

    @ViewBuilder private func menu(signedOut: Bool) -> some View {
        Button("New Session…") { model.openNewSession(accountId: account.id) }
            .disabled(signedOut)
        // A terminal doesn't need the account signed in.
        Button("New Terminal…") { model.openNewSession(accountId: account.id, kind: .terminal) }
        Button("Resume Earlier Conversation…") { model.openNewSession(accountId: account.id, earlier: true) }
            .disabled(signedOut)
        Divider()
        if signedOut {
            Button("Sign In…") {
                model.openPage(.account(account.id))
                model.pendingSignIn = account.id
            }
        }
        Button("Open claude.ai") { model.openClaudeCode(account.id) }
        Button("Account Settings") { model.openSettings(account: account.id) }
        if model.accounts.count > 1 {
            Divider()
            Button("Move Up") { withAnimation(.easeOut(duration: 0.15)) { model.moveAccount(account.id, by: -1) } }.disabled(model.accounts.first?.id == account.id)
            Button("Move Down") { withAnimation(.easeOut(duration: 0.15)) { model.moveAccount(account.id, by: 1) } }.disabled(model.accounts.last?.id == account.id)
        }
        if model.records.contains(where: { $0.accountId == account.id && model.isEmpty($0) }) {
            Button("Clear Empty Conversations") { model.forgetEmpty(account.id) }
        }
        Divider()
        Button("Remove Account…", role: .destructive) { model.removingAccount = account.id }
    }
}

/// A heading over pinned conversations, a project's or a day's. A click folds them away.
private struct GroupHeader: View {
    @Environment(AppModel.self) private var model
    @Environment(\.lanesGlass) private var glass
    let group: ConversationGroup
    let folded: Bool
    let onFold: () -> Void
    @State private var hovering = false

    var body: some View {
        let project: String? = if case .project(let path) = group.kind { path } else { nil }
        let folds = if case .day = group.kind { false } else { true }
        HStack(spacing: SidebarMetrics.gap) {
            if project != nil {
                Image(systemName: "folder").font(.system(size: 11)).foregroundStyle(Theme.inkTertiary).frame(width: SidebarMetrics.icon).accessibilityHidden(true)
            } else if group.kind == .pinned {
                Image(systemName: "pin").font(.system(size: 11)).foregroundStyle(Theme.inkTertiary).frame(width: SidebarMetrics.icon).accessibilityHidden(true)
            }
            Text(group.title).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.inkSecondary).lineLimit(1).truncationMode(.middle)
            if folds {
                Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.inkTertiary)
                    .rotationEffect(.degrees(folded ? 0 : 90)).opacity(hovering || folded ? 1 : 0).accessibilityHidden(true)
            }
            Spacer(minLength: 2)
            if let project, hovering {
                Menu { Button("Make a Project From This Folder…") { model.makeProject(from: URL(fileURLWithPath: project, isDirectory: true)) } } label: { Image(systemName: "ellipsis").font(.system(size: 12)) }
                    .menuStyle(.button).menuIndicator(.hidden).fixedSize().buttonStyle(BarButtonStyle(size: CGSize(width: 24, height: 22))).accessibilityLabel("More for \(group.title)")
                Button { start(project) } label: { Image(systemName: "plus").font(.system(size: 12)) }
                    .buttonStyle(BarButtonStyle(size: CGSize(width: 24, height: 22)))
                    .help("New session in \(model.paths.displayPath(project))").accessibilityLabel("New session in \(group.title)")
            } else if folded {
                FoldedMark(ids: group.ids)
            }
        }
        .padding(.leading, SidebarMetrics.iconStart).padding(.trailing, 2)
        .frame(height: SidebarMetrics.row)
        .contentShape(Rectangle())
        .onTapGesture { if folds { onFold() } }
        .padding(.horizontal, 8)
        .background { if !glass { Rectangle().fill(Theme.chrome) } }
        .onHoverHoldingMenus($hovering)
        .contextMenu { if let project { Button("Make a Project From This Folder…") { model.makeProject(from: URL(fileURLWithPath: project, isDirectory: true)) } } }
        .help(project.map { model.paths.displayPath($0) } ?? "")
        .accessibilityElement(children: .contain).accessibilityLabel(group.title).accessibilityAddTraits(.isHeader)
        .accessibilityActions { if folds { Button(folded ? "Show conversations" : "Hide conversations", action: onFold) } }
    }

    /// With the account last used there.
    private func start(_ path: String) {
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        if let account = model.lastAccount(for: folder), model.status(account).auth?.loggedIn == true, FileManager.default.fileExists(atPath: path) {
            model.startSession(accountId: account, folder: folder, remoteControl: true)
        } else {
            model.openNewSession()
        }
    }
}

/// What's going on among folded conversations: the most pressing of them.
struct FoldedMark: View {
    @Environment(AppModel.self) private var model
    let ids: [UUID]

    var body: some View {
        let marks = ids.map { (id: $0, mark: model.mark($0)) }
        if let one = marks.first(where: { if case .needsYou = $0.mark { true } else { false } }) ?? marks.first(where: { $0.mark == .working }) ?? marks.first(where: \.mark.isLoud) {
            MarkIcon(mark: one.mark, maker: model.maker(of: one.id)).padding(.trailing, 6)
        }
    }
}

/// A conversation's state as a small shape at the end of its row.
struct MarkIcon: View {
    let mark: ConversationMark
    var maker = Maker.claude

    var body: some View {
        Group {
            switch mark {
            case .working: ActivityIndicator(activity: .working, size: 11, maker: maker)
            case .needsYou(let what): ActivityIndicator(activity: .needsYou(what), size: 11)
            case .finished: ActivityIndicator(activity: .unseen, size: 11)
            case .unread: Circle().fill(Theme.ink).frame(width: 7, height: 7).help("Unread").accessibilityLabel("Unread")
            case .failed:
                Image(systemName: "exclamationmark.circle.fill").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.danger)
                    .help("Something went wrong there").accessibilityLabel("Something went wrong")
            case .asleep: Image(systemName: "moon.fill").font(.system(size: 9)).foregroundStyle(Theme.inkTertiary).accessibilityLabel("Asleep")
            case .none: EmptyView()
            }
        }
        .frame(width: 14)
    }
}

/// "12% left", beside an account's name, once a limit runs low. The account's page and the ring
/// by the writing box always show both.
struct LowUsage: View {
    let usage: UsageReport?

    var body: some View {
        if let usage, let (name, window) = lowest(usage) {
            LeftWords(left: max(0, 100 - window.usedPercent), name: name, resetsAt: window.resetsAt, note: UsageLeftPill.reported(usage.updatedAt))
        }
    }

    private func lowest(_ usage: UsageReport) -> (String, UsageReport.Window)? {
        [("5-hour limit", usage.fiveHour), ("Weekly limit", usage.sevenDay)]
            .compactMap { name, window in window.map { (name, $0) } }
            .filter { 100 - $0.1.usedPercent <= 30 }.max { $0.1.usedPercent < $1.1.usedPercent }
    }
}

/// The words themselves, for any agent's limit.
struct LeftWords: View {
    let left: Double
    let name: String
    let resetsAt: Date?
    var note = ""

    var body: some View {
        let words = left < 0.5 ? "Used up" : "\(Int(left.rounded()))% left"
        Text(words)
            .font(.system(size: 11)).monospacedDigit()
            .foregroundStyle(left <= 10 ? AnyShapeStyle(Theme.caution) : AnyShapeStyle(Theme.inkTertiary))
            .padding(.trailing, 6)
            .help("\(name): \(words.lowercased())\(resetsAt.map { ", resets \(UsageLeftPill.when($0))" } ?? ""). \(note)")
    }
}

/// A conversation (or a terminal) in the sidebar: its name, then how it's doing.
struct ConversationRow: View {
    @Environment(AppModel.self) private var model
    let id: UUID
    var cursor = false
    /// The account's or agent's group it's in, whose heading says whose it is already.
    var lane: UUID?
    /// The conversation it stands under: it helps beside that one, or began together with it.
    var under: UUID?
    /// Another one stands under that too, right after this row.
    var more = false
    /// Under its project: its agent's mark in front.
    var inProject = false
    let onOpen: () -> Void
    @State private var hovering = false

    var body: some View {
        let record = model.record(id)
        let mark = model.mark(id, record: record)
        let elsewhere = record.map(model.openElsewhere) ?? false
        let selected = model.selectedSessions.contains(id)
        let whose = model.whose(record, shell: model.terminals[id])
        Group {
            if BarState.shared.renamingRow == id {
                HStack(spacing: 0) {
                    leading(whose)
                    RenameField(id: id) { if BarState.shared.renamingRow == id { BarState.shared.renamingRow = nil } }.font(.system(size: 13))
                }
                .padding(.leading, SidebarMetrics.iconStart).padding(.trailing, 8)
                .modifier(RowFill(selected: true, cursor: true))
            } else {
                button(record, mark, whose, selected: selected, elsewhere: elsewhere)
            }
        }
        .onHoverHoldingMenus($hovering)
    }

    private func button(_ record: SessionRecord?, _ mark: ConversationMark, _ whose: Whose?, selected: Bool, elsewhere: Bool) -> some View {
        let title = title(whose), pinned = record?.pinned == true
        let value = state(mark, elsewhere: elsewhere) + ", " + model.name(whose) + (under.map { ", with " + model.title(of: $0) } ?? "") + (pinned ? ", pinned" : "")
        let traits: AccessibilityTraits = selected ? [.isButton, .isSelected] : .isButton
        // In parts: as one expression it takes the compiler seconds, and some give up.
        let row = Button(action: onOpen) { words(title, mark, whose, selected: selected, elsewhere: elsewhere) }
            .buttonStyle(.plain)
            .overlay(alignment: .trailing) { if hovering { moreButton } }
            .contextMenu { menu }
            .help(helpText(title, record, mark, elsewhere: elsewhere))
        return row
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title).accessibilityValue(value).accessibilityAddTraits(traits)
            .accessibilityAction(.default, onOpen)
            .accessibilityAction(named: Text("Open beside")) { model.showBeside(id) }
            .accessibilityAction(named: Text(pinned ? "Unpin" : "Pin")) { if let record { model.setPinned(id, !record.pinned) } }
    }

    /// Its name. Of several that began with the same words, the ones under the first go by their agent.
    private func title(_ whose: Whose?) -> String {
        let title = model.title(of: id)
        guard let under, let whose, title == model.title(of: under) else { return title }
        return model.name(whose)
    }

    private func words(_ title: String, _ mark: ConversationMark, _ whose: Whose?, selected: Bool, elsewhere: Bool) -> some View {
        let quiet = model.activity(of: id) == .stopped && !mark.isLoud && !selected && !hovering
        let ink: AnyShapeStyle = quiet ? AnyShapeStyle(Theme.inkSecondary) : AnyShapeStyle(Theme.ink)
        return HStack(spacing: 0) {
            leading(whose)
            Text(title).font(.system(size: 13, weight: mark.isLoud ? .medium : .regular)).foregroundStyle(ink).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 6)
            if hovering { Color.clear.frame(width: 18) } else { HStack(spacing: 6) { marks(mark, elsewhere: elsewhere) } }
        }
        .padding(.leading, SidebarMetrics.iconStart).padding(.trailing, 8)
        .modifier(RowFill(selected: selected, hovering: hovering, cursor: cursor))
    }

    private var moreButton: some View {
        Menu { menu } label: { Image(systemName: "ellipsis").font(.system(size: 12)) }
            .menuStyle(.button).buttonStyle(BarButtonStyle(size: CGSize(width: 24, height: 22))).menuIndicator(.hidden).fixedSize()
            .padding(.trailing, 10).help("More")
    }

    private var menu: some View { SessionMenu(sessionId: id, place: .sidebar, onRename: { BarState.shared.renamingRow = id }) }

    /// The icons' column: whose it is, or that it's a terminal. A terminal among several accounts' has both.
    /// Under another conversation, a line leads down from that one, and the sign stands where its words begin.
    private func leading(_ whose: Whose?) -> some View {
        let isTerminal = model.terminals[id]?.kind == .shell || model.isTerminal(id)
        let glyph = Image(systemName: "apple.terminal").font(.system(size: 11)).foregroundStyle(Theme.inkTertiary)
        let shown = says(whose) ? whose : nil
        return HStack(spacing: SidebarMetrics.gap) {
            if under != nil { UnderLine(goesOn: more).stroke(Theme.line, lineWidth: 1).frame(width: SidebarMetrics.icon).padding(.vertical, -0.5).accessibilityHidden(true) }
            Group {
                if inProject { MakerMark(maker: model.maker(of: id), size: 11).opacity(0.85) } else if let shown { WhoseSign(whose: shown) } else if isTerminal { glyph } else { Color.clear }
            }
            .frame(width: under == nil ? SidebarMetrics.icon : 12).padding(.leading, inProject ? 14 : 0)
            if shown != nil, isTerminal, !inProject { glyph }
            Color.clear.frame(width: 0)
        }
    }

    /// Whether the row says whose it is: not what the heading above says already, and among other
    /// groups only once there's more than one it could be.
    private func says(_ whose: Whose?) -> Bool {
        switch whose {
        case .agent(let maker): under != nil || maker.lane != lane
        case .account(let account): under != nil || (lane == nil ? model.accounts.count > 1 : lane != account.id)
        case nil: false
        }
    }

    /// At the row's end: its pull request, a warning, how it's doing.
    @ViewBuilder private func marks(_ mark: ConversationMark, elsewhere: Bool) -> some View {
        if let pull = model.reports[id]?.pullRequest {
            Text(pull.label).font(.system(size: 11)).monospacedDigit()
                .foregroundStyle(pull.review == "changes_requested" ? AnyShapeStyle(Theme.caution) : AnyShapeStyle(Theme.inkTertiary))
        }
        if model.sharedConversations.contains(id) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10)).foregroundStyle(Theme.caution)
        } else if elsewhere {
            Image(systemName: "arrow.up.forward.app").font(.system(size: 11)).foregroundStyle(Theme.inkTertiary)
        }
        if mark != .none { MarkIcon(mark: mark, maker: model.maker(of: id)) }
    }

    private func state(_ mark: ConversationMark, elsewhere: Bool) -> String {
        switch mark {
        case .working: return "Working"
        case .needsYou(let what): return what
        case .finished: return "Finished, not opened yet"
        case .unread: return "Unread"
        case .failed: return "Something went wrong there. Open it to see what"
        case .asleep: return "Asleep. Write to it and it carries on"
        case .none:
            let terminal = model.isTerminal(id)
            // Another maker's program comes and goes by itself: writing opens it.
            if model.activity(of: id) != .stopped || (!terminal && model.maker(of: id) != .claude) { return terminal ? "Terminal" : "Ready" }
            return terminal ? "Terminal, not running" : elsewhere ? "Open somewhere else now, like Terminal or the Claude app" : "Not running"
        }
    }

    private func helpText(_ title: String, _ record: SessionRecord?, _ mark: ConversationMark, elsewhere: Bool) -> String {
        var lines = [title, "\(state(mark, elsewhere: elsewhere)) · \(model.paths.displayPath(record?.folder ?? model.terminals[id]?.folder.path ?? ""))"]
        if let record, record.maker != .claude { lines.append(model.whoseInFull(record) + ".") }
        if [.finished, .none].contains(mark), let outcome = model.outcome(id) { lines.append(outcome) }
        if model.sharedConversations.contains(id) { lines.append("Also open somewhere else. Close one copy.") }
        if let record, let days = model.daysLeft(record) {
            lines.append("Claude Code deletes it \(days < 1 ? "today" : days == 1 ? "tomorrow" : "in \(days) days") unless you write to it. Settings > Conversations says how long they're kept.")
        }
        if let report = model.reports[id] {
            if let pull = report.pullRequest { lines.append("\(pull.noun) \(pull.label)\(pull.reviewLabel.map { ": " + $0 } ?? "")") }
            if let used = report.contextUsed { lines.append("\(Int(used.rounded()))% of its context used\(report.model.map { " · " + $0 } ?? "")") }
        }
        if model.isOutdated(id) { lines.append("Runs an older Claude Code. Restart it to update.") }
        return lines.joined(separator: "\n")
    }
}

/// A conversation's name, being changed where it stands. Return or a click elsewhere keeps it,
/// Escape doesn't; with nothing in it, the name goes back to the agent's own.
struct RenameField: View {
    @Environment(AppModel.self) private var model
    let id: UUID
    let onDone: () -> Void
    @State private var text = ""
    @State private var done = false
    @FocusState private var focused: Bool

    var body: some View {
        TextField("", text: $text)
            .prompt(model.record(id)?.kind == .terminal ? "The folder's name" : "\(model.maker(of: id).name)'s own name for it", shown: text.isEmpty)
            .textFieldStyle(.plain).foregroundStyle(Theme.ink).focused($focused).accessibilityLabel("Name")
            .onAppear {
                text = model.title(of: id)
                DispatchQueue.main.async { focused = true }
            }
            .onSubmit { finish(keeping: true); backToWriting() }
            .onExitCommand { finish(keeping: false); backToWriting() }
            .onChange(of: focused) { was, now in if was, !now { finish(keeping: true) } }
            // Another conversation was opened, or the list scrolled on.
            .onDisappear { finish(keeping: true) }
    }

    /// The cursor goes back where it's usually wanted.
    private func backToWriting() {
        if let open = model.focusedSession, model.showsChat(open) { model.chat(open).focusRequests += 1 }
    }

    private func finish(keeping: Bool) {
        guard !done else { return }
        done = true
        if keeping, text != model.title(of: id) { model.rename(id, to: text) }
        onDone()
    }
}

/// The sidebar without its scroll view, for pictures: a scroll view doesn't draw in ImageRenderer.
struct SidebarSnapshot: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            NavRow(title: "New session", systemImage: "square.and.pencil", active: false) {}
            NavRow(title: "Search", systemImage: "magnifyingglass", active: false) {}
            if !model.waiting.isEmpty { NeedsYouList(waiting: model.waiting).padding(8) }
            ForEach(model.accounts) { account in
                AccountHeader(account: account, folded: false) {}.padding(.top, 8)
                ForEach(model.ordered(account.id)) { ConversationRow(id: $0.id, lane: account.id) {} }
            }
            ForEach(model.makersShown) { maker in
                AgentHeader(maker: maker, folded: false) {}.padding(.top, 8)
                ForEach(maker.lane.map(model.ordered) ?? []) { ConversationRow(id: $0.id, lane: maker.lane) {} }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.chrome)
    }
}
