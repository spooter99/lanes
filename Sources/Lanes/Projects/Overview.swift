import SwiftUI
import AppKit
import LanesCore

/// The pane beside a project's conversation: its chats and who waits for you, what they all share, and
/// what starts by itself. Chats and files open in the same pane, a tab away.
struct OverviewPane: View {
    @Environment(AppModel.self) private var model
    let chat: ChatStore
    let content: PanelContent
    let shown: Bool
    @State private var query = ""

    var body: some View {
        if let project = model.project(chat.id) ?? model.projectLed(by: chat.id) {
            // One nobody leads lists its chats on its own page.
            let tabs = OverviewTab.allCases.filter { $0 != .chats || project.coordinates }
            let kept = ProjectDesk.shared.tabs[project.id], tab = kept.flatMap { tabs.contains($0) ? $0 : nil } ?? tabs[0]
            VStack(spacing: 0) {
                PaneBar(chat: chat, content: content) { EmptyView() } actions: {
                    if tab == .chats, !project.archived {
                        Menu { NewChatMenu(project: project) } label: { Label("New chat", systemImage: "plus").labelStyle(.titleAndIcon) } primaryAction: { model.newChat(in: project.id) }
                            .menuStyle(.button).buttonStyle(PaneButtonStyle()).menuIndicator(.hidden).fixedSize().disabled(project.paused).accessibilityLabel("New chat")
                            .help("Start a chat with \(project.worker.maker.name). Hold for another agent.")
                    }
                }
                TabRow(tabs: tabs, tab: tab, counts: counts(project), color: project.color) { ProjectDesk.shared.tabs[project.id] = $0 }
                part(tab, project)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .environment(\.overviewShown, shown)
            }
        }
    }

    private func counts(_ project: LanesProject) -> [OverviewTab: Int] {
        [.chats: model.calls(in: project), .scheduled: model.schedules(in: project.id).count]
    }

    @ViewBuilder private func part(_ tab: OverviewTab, _ project: LanesProject) -> some View {
        switch tab {
        case .chats:
            VStack(spacing: 0) {
                if !model.chats(in: project).isEmpty { ChatSearchField(text: $query) { model.openFirst(query, in: project) } }
                ScrollView { ChatList(project: project, host: chat, query: query).padding(.horizontal, 6).padding(.top, 2).padding(.bottom, 24) }
                    // What a search finds begins at the top.
                    .id(query.isEmpty)
            }
        case .context: ProjectContext(project: project, host: chat, shown: shown)
        case .instructions: ProjectInstructions(project: project)
        case .memory: ProjectMemory(project: project)
        case .scheduled: ProjectScheduled(project: project)
        }
    }

    /// The Overview's parts, under the pane's bar.
    private struct TabRow: View {
        let tabs: [OverviewTab]
        let tab: OverviewTab
        let counts: [OverviewTab: Int]
        let color: AccountColor
        let choose: (OverviewTab) -> Void

        var body: some View {
            // Closer together in a narrow pane; narrower still, they scroll.
            ViewThatFits(in: .horizontal) {
                row(room: 7)
                row(room: 4.5)
                FadingRow { row(room: 4.5) }
            }
            .padding(.horizontal, 7).frame(maxWidth: .infinity, alignment: .leading).frame(height: 34)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
            .accessibilityElement(children: .contain).accessibilityLabel("Overview")
        }

        private func row(room: CGFloat) -> some View {
            HStack(spacing: room < 7 ? 0 : 1) {
                ForEach(tabs) { one in Part(name: one.title, count: counts[one] ?? 0, calls: one == .chats ? color : nil, room: room, on: one == tab) { choose(one) } }
            }
            // The names stand under the title, however close.
            .padding(.leading, 7 - room)
        }

        private struct Part: View {
            let name: String
            let count: Int
            /// It counts what waits for the person or is new, so it stands out in the project's colour.
            var calls: AccountColor?
            let room: CGFloat
            let on: Bool
            let choose: () -> Void
            @State private var hovering = false

            var body: some View {
                Button(action: choose) {
                    HStack(spacing: 4) {
                        // As wide as when it's chosen, so that the others keep their places.
                        Text(name).font(.system(size: 12, weight: .medium)).hidden()
                            .overlay { Text(name).font(.system(size: 12, weight: on ? .medium : .regular)).foregroundStyle(on || hovering ? AnyShapeStyle(Theme.ink) : AnyShapeStyle(Theme.inkSecondary)).fixedSize() }
                        if count > 0, let calls {
                            Text("\(count)").font(.system(size: 10.5, weight: .semibold)).monospacedDigit().foregroundStyle(Theme.canvasSolid)
                                .padding(.horizontal, 5).frame(minWidth: 17, minHeight: 15).background(ProjectFill(calls), in: Capsule()).help(count == 1 ? "1 chat waits for you or has something new" : "\(count) chats wait for you or have something new")
                        } else if count > 0 { Text("\(count)").font(.system(size: 11)).monospacedDigit().foregroundStyle(Theme.inkTertiary) }
                    }
                    .lineLimit(1).fixedSize().padding(.horizontal, room).frame(maxHeight: .infinity)
                    .overlay(alignment: .bottom) { Rectangle().fill(Theme.ink).frame(height: 1.5).padding(.horizontal, room).opacity(on ? 1 : 0) }
                    .contentShape(Rectangle()).accessibilityElement(children: .ignore).accessibilityLabel(count > 0 ? "\(name), \(count)" : name)
                }
                .buttonStyle(.plain).onHover { hovering = $0 }.accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

extension EnvironmentValues {
    /// Another tab of the pane is on top: nothing under it looks at files meanwhile.
    @Entry var overviewShown = true
}

// MARK: Chats

/// A project's chats, by where each stands: the ones that wait for you first.
struct ChatList: View {
    @Environment(AppModel.self) private var model
    let project: LanesProject
    let host: ChatStore
    /// On the project's own page: a click gives a chat the window.
    var full = false
    /// What's looked for: only the chats that have it show, all of them.
    var query = ""
    /// Groups that aren't as they usually are: folded, or for what's done, open.
    @AppStorage("overviewFolds") private var folds = ""
    @State private var whole: Set<ChatStanding> = []
    @Environment(\.overviewShown) private var shown

    /// A long group shows this many first.
    private static let most = 5

    var body: some View {
        let all = model.chats(in: project), looking = !query.trimmingCharacters(in: .whitespaces).isEmpty
        let groups = ChatStanding.groups(looking ? all.filter { model.matches($0, query) } : all, standing: model.stands)
        VStack(alignment: .leading, spacing: 0) {
            if !looking {
                ProjectShelf(project: project, host: host)
                JustBroughtIn(project: project)
            }
            ForEach(groups, id: \.standing) { group in
                let folded = !looking && isFolded(group.standing), long = !looking && group.chats.count > Self.most + 1
                GroupTitle(title: group.standing.title, count: group.chats.count, folded: folded, folds: !looking) { withAnimation(.easeOut(duration: 0.15)) { fold(group.standing) } }
                if !folded {
                    ForEach(long && !whole.contains(group.standing) ? Array(group.chats.prefix(Self.most)) : group.chats) { ChatLine(record: $0, standing: group.standing, project: project, host: host, query: looking ? query : nil) { open($0) } }
                    if long {
                        let more = !whole.contains(group.standing)
                        Button(more ? "Show more · \(group.chats.count - Self.most)" : "Show fewer") { if more { whole.insert(group.standing) } else { whole.remove(group.standing) } }
                            .buttonStyle(QuietLinkStyle()).frame(maxWidth: .infinity).padding(.vertical, 6)
                    }
                }
            }
            if all.isEmpty { empty } else if groups.isEmpty { Text("No chat here has “\(query)” in its name or last words.").font(.system(size: 13)).foregroundStyle(Theme.inkSecondary).lineLimit(2).padding(.horizontal, 8).padding(.top, 16) }
        }
        .task(id: shown) {
            if shown { await ShelfDesk.shared.follow(project.id, model) }
        }
        // Something can have been merged, or taken back, in Terminal meanwhile.
        .task(id: shown) { if shown { await model.lookAtCopies(in: project.id) } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if shown { Task { await model.lookAtCopies(in: project.id) } }
        }
    }

    private func isFolded(_ standing: ChatStanding) -> Bool { folds.contains(key(standing)) != (standing == .done) }
    private func key(_ standing: ChatStanding) -> String { "\(project.id.uuidString).\(standing.rawValue) " }
    private func fold(_ standing: ChatStanding) { folds = folds.contains(key(standing)) ? folds.replacingOccurrences(of: key(standing), with: "") : folds + key(standing) }

    private func open(_ id: UUID) {
        let keys = NSApp.currentEvent?.modifierFlags ?? []
        if keys.contains(.option) || keys.contains(.command) { model.showBeside(id) } else if full { model.show(id) } else { model.openChat(id, in: project) }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(project.coordinates ? "No chats yet. Say what you need in the conversation, and it starts one for each piece of work." : "No chats yet.")
                .font(.system(size: 13)).foregroundStyle(Theme.inkSecondary).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8).padding(.top, 12)
    }
}

/// One of the project's chats: how it stands, its name and whose it is, what it wants, does or last said, and
/// the last thing it made.
private struct ChatLine: View {
    @Environment(AppModel.self) private var model
    let record: SessionRecord
    let standing: ChatStanding
    let project: LanesProject
    let host: ChatStore
    /// What it was found by, in a search.
    var query: String?
    let open: (UUID) -> Void
    @State private var hovering = false

    var body: some View {
        let id = record.id, glance = ProjectDesk.shared.glances[id], title = model.title(of: id), words = said(glance), isOpen = host.panel == .chat(id)
        let made = standing == .done ? nil : ShelfDesk.shared.latest[id]
        VStack(alignment: .leading, spacing: 0) {
            Button { open(id) } label: {
                HStack(alignment: .top, spacing: 10) {
                    StandingSign(standing: standing, maker: record.maker, failed: model.mark(id, record: record) == .failed, inLine: model.leadDesk.isInLine(id))
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(title).font(.system(size: 13, weight: standing == .ready || standing == .waiting ? .medium : .regular)).foregroundStyle(standing == .done ? AnyShapeStyle(Theme.inkSecondary) : AnyShapeStyle(Theme.ink))
                                .lineLimit(1).truncationMode(.tail)
                            whose
                            Spacer(minLength: 4)
                            if !hovering { trailing(glance) }
                        }
                        .frame(height: 18)
                        Text(Redaction.text(query.flatMap { model.reason(record, $0, shown: words.text) } ?? words.text)).font(.system(size: 12.5)).foregroundStyle(Theme.inkSecondary).lineSpacing(2)
                            .lineLimit(standing == .idle || standing == .done ? 1 : 2).multilineTextAlignment(.leading)
                    }
                }
                .padding(.horizontal, 8).padding(.top, 7).padding(.bottom, made == nil ? 7 : 8).frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).help(title)
            .accessibilityElement(children: .ignore).accessibilityLabel(title).accessibilityValue("\(record.maker.name), \(standing.title). \(words.text)").accessibilityAddTraits(.isButton)
            .accessibilityAction { open(id) }
            .accessibilityActions { if let made { Button("Open \(made.name)") { model.open(made, in: host, of: project.id) } } }
            ChatWorkNote(id: id, place: .list).padding(.leading, 36).padding(.trailing, 8).padding(.top, 1).padding(.bottom, 9)
            if let made { LatestThing(thing: made, project: project, host: host).padding(.leading, 36).padding(.bottom, 10).accessibilityHidden(true) }
        }
        .background(alignment: .topLeading) {
            if made != nil { ThreadLine(top: 21, rise: LatestThing.size.height / 2).stroke(Theme.inkTertiary.opacity(0.5), lineWidth: 1).frame(width: 25).padding(.leading, 8).padding(.top, 7).padding(.bottom, 10).allowsHitTesting(false) }
        }
        .background(isOpen ? AnyShapeStyle(Theme.selected) : hovering ? AnyShapeStyle(Theme.hover) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
        .overlay(alignment: .topTrailing) { if hovering { actions.padding(.top, 5).padding(.trailing, 6) } }
        .onHoverHoldingMenus($hovering)
        .contextMenu { ChatLineMenu(record: record, project: project) }
    }

    private func said(_ glance: ChatGlance?) -> (text: String, loud: Bool) {
        let words = ChatWords.line(record, standing, glance, model)
        guard standing == .done, case .isIn? = model.work(of: record.id) else { return words }
        return ("In the project. " + words.text, false)
    }

    /// Its agent's mark, and which account when it isn't the one Claude usually has here.
    private var whose: some View {
        HStack(spacing: 4) {
            MakerMark(maker: record.maker, size: 11).opacity(standing == .done ? 0.6 : 0.9).help(record.maker.name)
            if record.maker == .claude, record.accountId != model.account(for: project.worker.maker == .claude ? project.worker : project.lead, in: project), let account = model.account(record.accountId) { AccountDot(color: account.color, size: 6).help(model.displayName(account)) }
        }
        .fixedSize()
    }

    private func trailing(_ glance: ChatGlance?) -> some View {
        HStack(spacing: 7) {
            if let pull = model.reports[record.id]?.pullRequest { Text(pull.label).foregroundStyle(Theme.inkTertiary) }
            // One whose work waits says it under its name.
            if let glance, glance.files > 0, model.work(of: record.id)?.isWaiting != true || standing == .working { LineCounts(added: glance.added, removed: glance.removed).help(glance.files == 1 ? "1 file changed" : "\(glance.files) files changed") }
            HStack(spacing: 6) {
                if model.isNews(record.id) { Circle().fill(ProjectInk(project.color)).frame(width: 7, height: 7).help("New since you last looked").accessibilityHidden(true) }
                Text(standing == .working ? "now" : ShortAge.words(model.lastActive(record))).foregroundStyle(Theme.inkTertiary).frame(minWidth: 24, alignment: .trailing).help(ConversationDate.full(for: model.lastActive(record)))
            }
        }
        .font(.system(size: 11.5)).monospacedDigit().lineLimit(1).fixedSize()
    }

    private var actions: some View {
        HStack(spacing: 0) {
            Button { withAnimation(.easeOut(duration: 0.2)) { model.setResolved(record.id, !record.resolved) } } label: { Image(systemName: record.resolved ? "arrow.uturn.backward" : "checkmark") }
                .help(record.resolved ? "Not done yet" : "Mark as done").accessibilityLabel(record.resolved ? "Not done yet" : "Mark as done")
            Button { model.show(record.id) } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }.help("Give it the whole window").accessibilityLabel("Open full")
            Menu { ChatLineMenu(record: record, project: project) } label: { Image(systemName: "ellipsis") }.menuStyle(.button).menuIndicator(.hidden).fixedSize().help("More").accessibilityLabel("More")
        }
        .buttonStyle(PaneButtonStyle())
        .background(Theme.surface.opacity(0.001))
    }
}

private struct ChatLineMenu: View {
    @Environment(AppModel.self) private var model
    let record: SessionRecord
    let project: LanesProject

    var body: some View {
        Button(record.resolved ? "Not Done Yet" : "Mark as Done") { model.setResolved(record.id, !record.resolved) }
        Divider()
        SessionMenu(sessionId: record.id, place: .sidebar)
    }
}

/// The agent's mark on its square; it breathes while it works.
struct MakerTile: View {
    @Environment(AppModel.self) private var model
    let record: SessionRecord
    var working = false
    var size: CGFloat = 24

    var body: some View {
        Group {
            if working {
                Group { if record.maker == .claude { ClaudeSpark(size: size * 0.62) } else { MakerPulse(maker: record.maker, size: (size * 0.58).rounded()) } }
                    .frame(width: size, height: size).background(record.maker.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
            } else { MakerBadge(maker: record.maker, size: size) }
        }
        // Whose, when Claude is there as several accounts.
        .overlay(alignment: .bottomTrailing) {
            if record.maker == .claude, model.accounts.count > 1, let account = model.account(record.accountId) {
                AccountDot(color: account.color, size: 7).padding(1.5).background(Theme.surface, in: Circle()).offset(x: 3, y: 3).help(model.displayName(account))
            }
        }
        .accessibilityHidden(true)
    }
}

/// A chat's second line: what it asks, what it's doing, or the last thing it said.
@MainActor
enum ChatWords {
    static func line(_ record: SessionRecord, _ standing: ChatStanding, _ glance: ChatGlance?, _ model: AppModel) -> (text: String, loud: Bool) {
        let id = record.id
        if model.leadDesk.isInLine(id) { return ("Waits its turn", false) }
        switch standing {
        case .waiting:
            if case .needsYou(let what) = model.activity(of: id) { return (model.waitingFor(id).map { "\(what): \($0)" } ?? what, true) }
            if let asks = glance?.asks, model.mark(id, record: record) != .failed { return (asks, true) }
            return ("Something went wrong there. Open it to see what.", true)
        case .working where model.isMakingCopy(id): return ("Making its own copy of the project…", false)
        case .working: return ((glance?.doing ?? model.crew.sessions[id]?.doing ?? "Working") + "…", false)
        case .ready, .idle, .done:
            // Until its file has been read the line is empty, but there: nothing moves when the words come.
            if let words = model.outcome(id) ?? glance?.said ?? glance?.asked { return (words, false) }
            // One that gets a copy isn't opened before there's something to do in it.
            let isToBegin = model.work(of: id) == .toCopy
            return (isToBegin && model.drafts.has(id) ? "Not sent yet. What you wrote is in its box." : isToBegin || glance != nil && model.isRunning(id) ? "Ready for its first message" : " ", false)
        }
    }
}

/// One of the project's chats in the pane, with its own writing box.
struct ProjectChatPane: View {
    @Environment(AppModel.self) private var model
    let id: UUID
    let content: PanelContent
    let host: ChatStore
    let shown: Bool

    var body: some View {
        VStack(spacing: 0) {
            PaneBar(chat: host, content: content) { EmptyView() } actions: {
                if let record = model.record(id) {
                    Button { finish(record) } label: { Image(systemName: record.resolved ? "arrow.uturn.backward" : "checkmark") }
                        .buttonStyle(PaneButtonStyle()).help(record.resolved ? "Not done yet" : "Mark as done").accessibilityLabel(record.resolved ? "Not done yet" : "Mark as done")
                    Button { model.show(id) } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                        .buttonStyle(PaneButtonStyle()).help("Give it the whole window").accessibilityLabel("Open full")
                    Menu { SessionMenu(sessionId: id, place: .sidebar) } label: { Image(systemName: "ellipsis") }
                        .menuStyle(.button).buttonStyle(PaneButtonStyle()).menuIndicator(.hidden).fixedSize().help("More").accessibilityLabel("More")
                }
            }
            if model.record(id) == nil {
                PaneMessage(title: "This chat isn't in Lanes any more", detail: "It was removed from the list. If Claude had it, it's still under All conversations.") { EmptyView() }
            } else if shown, let run = model.together.run(of: id), ProjectDesk.shared.results.contains(id) {
                HStack {
                    QuietSwitch(choices: [(false, "Chat"), (true, "Result")], selection: Binding(get: { true }, set: { if !$0 { ProjectDesk.shared.results.remove(id) } })).fixedSize()
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12).frame(height: 38)
                CompareView(run: run)
            } else if shown {
                if model.showsChat(id) { ChatView(sessionId: id, compact: true) } else if let session = model.terminals[id] { TerminalHost(session: session).id(session.id) }
            }
        }
        .onAppear { model.setUnread(id, false) }
    }

    private func finish(_ record: SessionRecord) {
        model.setResolved(id, !record.resolved)
        if !record.resolved { host.closeTab(content) }
    }
}
