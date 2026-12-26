import SwiftUI
import AppKit
import LanesCore

/// A project before its conversation begins, or one that has none. Once there's a conversation, that has
/// the window (`SessionPane`), under the same bar and beside the same Overview.
struct ProjectPage: View {
    @Environment(AppModel.self) private var model
    let id: UUID

    var body: some View {
        if let project = model.project(id) {
            VStack(spacing: 0) {
                ProjectHeader(project: project, chat: model.chat(id))
                ChatView(sessionId: id)
            }
            .background(Theme.canvas)
            .accessibilityElement(children: .contain).accessibilityLabel(project.name)
        }
    }
}

/// The bar over a project: its icon and name, what it's for, then its Overview, its settings and the rest.
struct ProjectHeader: View {
    @Environment(AppModel.self) private var model
    @Environment(\.barInset) private var inset
    let project: LanesProject
    let chat: ChatStore
    /// Its conversation, once there is one.
    var conversation: UUID?
    var inOwnWindow = false
    @State private var bar = BarState.shared
    @State private var hovering = false
    /// Room for the goal beside the name and what's going on; in less, what's going on comes first.
    @State private var width: CGFloat = 1000

    var body: some View {
        let counts = model.standings(in: project), open = chat.showsOverview, going = open || width - inset < 380 ? nil : Self.going(counts)
        HStack(spacing: 2) {
            Button { ProjectDesk.shared.settings = project.id } label: {
                HStack(spacing: 8) {
                    ProjectIcon(project, size: 22)
                    Text(project.name).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.tail).layoutPriority(1)
                }
                .padding(.leading, 4).padding(.trailing, 7).frame(height: 28)
                .background(hovering ? AnyShapeStyle(Theme.hover) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).onHover { hovering = $0 }.help("\(project.name)\nClick for its settings")
            .layoutPriority(1)
            Menu {
                ProjectMenu(project: project, here: true)
                if let conversation {
                    Divider()
                    Menu("This Conversation") { SessionMenu(sessionId: conversation, place: inOwnWindow ? .window : .pane) }
                }
            } label: { Image(systemName: "ellipsis") }
                .menuStyle(.button).menuIndicator(.hidden).fixedSize().help("More").accessibilityLabel("More")
            // Before its conversation begins, the page itself says it.
            if conversation != nil, !project.goal.isEmpty, width - inset > (going == nil && !project.paused ? 380 : 620) {
                Text(project.goal).font(.system(size: 12.5)).foregroundStyle(Theme.inkTertiary).lineLimit(1).truncationMode(.tail).help(project.goal).padding(.leading, 2)
            }
            Spacer(minLength: 10)
            if project.paused {
                Label("Paused", systemImage: "pause.fill").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.caution).fixedSize().padding(.trailing, 6)
            }
            if let going {
                Button { chat.toggleOverview() } label: { Text(going.words).font(.system(size: 12)).foregroundStyle(going.loud ? AnyShapeStyle(Theme.caution) : AnyShapeStyle(Theme.inkSecondary)).fixedSize() }
                    .fixedSize().layoutPriority(2).help("Shows its chats")
            }
            if let conversation, model.maker(of: conversation) == .claude, model.canChat(conversation), !model.showsChat(conversation) {
                Button { model.toggleChat(conversation) } label: { Image(systemName: "text.bubble") }.help("Show the chat: the same session (⌥⌘T)").accessibilityLabel("Show the chat")
            }
            Button { ProjectDesk.shared.settings = project.id } label: { Image(systemName: "gearshape") }.help("Project settings").accessibilityLabel("Project settings")
            Button { chat.toggleOverview() } label: {
                Image(systemName: "sidebar.right").overlay(alignment: .topTrailing) {
                    if !open, counts[.waiting] != nil { Circle().fill(Theme.caution).frame(width: 6, height: 6).offset(x: 2, y: -2) }
                }
            }
            .buttonStyle(BarButtonStyle(on: open)).help(open ? "Hide the Overview (⌥⌘O)" : "Show the Overview: chats, context, instructions and memory (⌥⌘O)")
            .accessibilityLabel(open ? "Hide the Overview" : "Show the Overview")
        }
        .buttonStyle(BarButtonStyle())
        .padding(.leading, inset > 0 ? inset : 12).padding(.trailing, 8)
        .frame(height: Theme.barHeight)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        // With the Overview closed nothing else reads which chats ended by asking something.
        .task(id: "\(project.id)\(open)") { if !open { await ProjectDesk.shared.glances.follow(model, every: 8) { model.project(project.id).map { model.chats(in: $0) } ?? [] } } }
        .background { WindowDragArea() }
        .popover(isPresented: Binding(get: { conversation != nil && bar.details == conversation }, set: { if !$0 { bar.details = nil } }), arrowEdge: .bottom) {
            if let conversation { SessionDetails(sessionId: conversation) { bar.details = nil }.environment(model) }
        }
    }

    /// "2 working", or what waits for you first.
    static func going(_ counts: [ChatStanding: Int]) -> (words: String, loud: Bool)? {
        if let waiting = counts[.waiting] { return ("\(waiting) waiting on you", true) }
        if let working = counts[.working] { return ("\(working) working", false) }
        return counts[.ready].map { ("\($0) ready to look at", false) }
    }
}

/// What can be done with a project, wherever it shows.
struct ProjectMenu: View {
    @Environment(AppModel.self) private var model
    let project: LanesProject
    /// It's open already.
    var here = false

    var body: some View {
        if !here { Button("Open") { model.openProject(project.id) }; Divider() }
        if !project.archived { Button(project.pinned ? "Unpin" : "Pin") { model.updateProject(project.id) { $0.pinned.toggle() } } }
        if !project.archived { NewChatMenu(project: project) }
        Button("Add Files…") {
            model.openOverview(project.id, at: .context)
            ProjectIntake.add(ProjectChooser.choose(folders: false), to: project.id, model)
        }
        if project.coordinates, model.conversation(of: project) != nil { Button("Start a New Conversation") { model.startOver(project.id) } }
        Divider()
        Button("Project Settings…") { ProjectDesk.shared.settings = project.id }
        Button("Show Its Folder in Finder") { OpenIn.finder(model.folder(of: project)) }
        Divider()
        if !project.archived { Button(project.paused ? "Resume" : "Pause") { model.setPaused(project.id, !project.paused) } }
        Button(project.archived ? "Unarchive" : "Archive") { model.setArchived(project.id, !project.archived) }
        Button("Delete…", role: .destructive) { ProjectDesk.shared.deleting = project.id }
    }
}

/// "New Chat", and with whom.
struct NewChatMenu: View {
    @Environment(AppModel.self) private var model
    let project: LanesProject

    var body: some View {
        Button("New Chat") { model.newChat(in: project.id) }.disabled(project.paused)
        Menu("New Chat With") { NewChatChoices(project: project) }.disabled(project.paused)
    }
}

struct NewChatChoices: View {
    @Environment(AppModel.self) private var model
    let project: LanesProject
    /// The chat whose work it begins with.
    var from: UUID?

    var body: some View {
        let accounts = model.signedInAccounts
        ForEach(accounts) { account in
            Button { model.newChat(in: project.id, agent: .init(maker: .claude, account: account.id), from: from) } label: {
                Label { Text(accounts.count > 1 ? "Claude, \(model.displayName(account))" : "Claude") } icon: { Image(nsImage: MakerMark.image(.claude)) }
            }
        }
        ForEach(Maker.others.filter { model.preferences[$0].on && model.crew.status($0).program != nil }) { maker in
            Button { model.newChat(in: project.id, agent: .init(maker: maker), from: from) } label: { Label { Text(maker.name) } icon: { Image(nsImage: MakerMark.image(maker)) } }
        }
    }
}

// MARK: The first page

/// Where a project begins: what it's for, a box to say what's next, and a few first steps. In a project
/// nobody leads, the box starts a chat, and the chats are listed under it.
struct ProjectHome: View {
    @Environment(AppModel.self) private var model
    let project: LanesProject
    @Bindable var chat: ChatStore
    let compact: Bool
    /// For a chat in a project nobody leads.
    @State private var agent: LanesProject.Agent?
    @State private var query = ""

    private struct Step: Identifiable {
        let symbol: String, title: String, detail: String
        var says: String?
        var opens: OverviewTab?
        var id: String { title }
    }

    var body: some View {
        let leads = project.coordinates, chats = leads ? [] : model.chats(in: project)
        GeometryReader { page in
            ScrollView {
                VStack(spacing: 0) {
                    ProjectIcon(project, size: 52)
                    Text(project.name).font(Theme.greeting(compact ? 24 : 30)).foregroundStyle(Theme.ink).multilineTextAlignment(.center).lineLimit(2).padding(.top, 16)
                        .accessibilityAddTraits(.isHeader)
                    Text(project.goal.isEmpty ? (leads ? "What should this project do?" : "Chats here share the same instructions, files and memory.") : project.goal)
                        .font(.system(size: 14)).foregroundStyle(Theme.inkSecondary).multilineTextAlignment(.center).lineSpacing(3).lineLimit(3).padding(.top, 6)
                    if project.paused { ProjectPausedNote(project: project).padding(.top, 20) }
                    box.padding(.top, 26)
                    if leads || chats.isEmpty { steps.padding(.top, 22) }
                    if !chats.isEmpty {
                        ChatSearchField(text: $query) { model.openFirst(query, in: project, full: true) }.padding(.top, 28)
                        ChatList(project: project, host: chat, full: true, query: query)
                    }
                }
                .frame(maxWidth: 680).padding(.horizontal, compact ? 16 : 32).padding(.vertical, 32)
                .frame(maxWidth: .infinity, minHeight: page.size.height, alignment: chats.isEmpty ? .center : .top)
            }
            .scrollIndicators(.never)
        }
        .modifier(TakesDrops(chat: chat))
        .onAppear { chat.focusRequests += 1 }
    }

    private var box: some View {
        let who = Binding(get: { project.coordinates ? project.lead : agent ?? project.worker }, set: { new in
            if project.coordinates { model.updateProject(project.id) { $0.lead = new } } else { agent = new }
        })
        let folder = model.folder(of: project), account = model.account(for: who.wrappedValue, in: project).flatMap(model.account)
        let ready = model.isReady(who.wrappedValue, in: project), written = chat.hasWritten
        return VStack(spacing: 4) {
            WritingBox(text: $chat.draft, files: $chat.files, placeholder: project.coordinates ? "What's the first piece of work?" : "What should this chat do?", folder: folder,
                       configFolder: account?.folder.url(home: model.paths.home), commands: [], minLines: 2, suggestionRows: 6, focusRequests: chat.focusRequests,
                       onMake: { chat.field = $0 }, history: { [] }, onCommand: { _ in }, onSend: { send(who.wrappedValue) }) {
                Button { send(who.wrappedValue) } label: { Image(systemName: "arrow.up").font(.system(size: 13, weight: .semibold)) }
                    .buttonStyle(SendButtonStyle(ready: written && ready)).disabled(!written || project.paused).help("Send (Return). Shift-Return starts a new line.").accessibilityLabel("Send")
            }
            HStack(spacing: 0) {
                AddMenu(files: $chat.files, text: $chat.draft, folder: folder, configFolder: account?.folder.url(home: model.paths.home)) { chat.focusRequests += 1 }
                Spacer(minLength: 0)
                AgentButton(agent: who, project: project, quiet: true)
            }
            .padding(.horizontal, 2)
            if !ready, !project.paused {
                Text(who.wrappedValue.maker == .claude ? "No Claude account is signed in for this project. Choose another agent, or sign in under Accounts." : "\(who.wrappedValue.maker.name) isn't ready on this Mac. Choose another agent, or set it up in Settings > Other agents.")
                    .font(.system(size: 12)).foregroundStyle(Theme.caution).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.top, 4)
            }
        }
    }

    private func send(_ who: LanesProject.Agent) {
        guard chat.hasWritten, !project.paused else { return }
        let message = MessageFiles.join(chat.draft.trimmingCharacters(in: .whitespacesAndNewlines), files: MessageFiles.paths(chat.files))
        if project.coordinates { model.beginProject(project.id, saying: message); return }
        guard model.newChat(in: project.id, agent: who, message: message, beside: false) != nil else { return }
        (chat.draft, chat.files) = ("", [])
    }

    // MARK: First steps

    private var steps: some View {
        let list = suggested
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: compact ? 1 : 2), spacing: 10) {
            ForEach(list) { step in
                StepCard(symbol: step.symbol, title: step.title, detail: step.detail) {
                    if let tab = step.opens { model.openOverview(project.id, at: tab); return }
                    // In the box, to change or to send.
                    chat.draft = step.says ?? ""
                    chat.focusRequests += 1
                }
            }
        }
        .opacity(chat.draft.isEmpty && chat.files.isEmpty ? 1 : 0.35)
        .animation(.easeOut(duration: 0.15), value: chat.draft.isEmpty)
    }

    private var suggested: [Step] {
        let has = model.place(of: project.id).listFiles(most: 1).isEmpty == false
        var out: [Step] = []
        if !project.folders.isEmpty {
            out.append(Step(symbol: "binoculars", title: "Look around first", detail: "What's here, and what to do first",
                            says: "Look through the project and tell me what's here, what's half done, and what you'd do first" + (project.goal.isEmpty ? "." : " for our goal.") + " Don't change anything yet."))
        } else if has {
            out.append(Step(symbol: "text.magnifyingglass", title: "Read what I added", detail: "What matters, and what's missing",
                            says: "Read the project's files. Sum up what matters" + (project.goal.isEmpty ? "" : " for our goal") + ", and tell me what's missing."))
        }
        if project.coordinates {
            out.append(Step(symbol: "square.split.2x2", title: "Plan the work", detail: "Pieces that can go side by side",
                            says: (project.goal.isEmpty ? "Here's what I want to get done: \n\n" : "") + "Split the work into pieces that can go side by side. Say which you'd start with and which agent suits each, and wait for my yes before you start any."))
        }
        out.append(Step(symbol: "text.book.closed", title: "Write the instructions", detail: "It asks, you answer",
                        says: "Help me write this project's instructions. Ask me what you need to know, one question at a time, then save them where the project keeps them."))
        if !has { out.append(Step(symbol: "doc.badge.plus", title: "Add files", detail: "Notes, data or pictures", opens: .context)) }
        if out.count.isMultiple(of: 2) == false { out.append(Step(symbol: "calendar", title: "Do something every day", detail: "A chat that starts by itself", opens: .scheduled)) }
        return Array(out.prefix(4))
    }
}

/// A first step: its mark, what it is, and a line about it.
private struct StepCard: View {
    let symbol: String
    let title: String
    let detail: String
    let act: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: act) {
            HStack(alignment: .top, spacing: 11) {
                Image(systemName: symbol).font(.system(size: 13)).foregroundStyle(hovering ? AnyShapeStyle(Theme.ink) : AnyShapeStyle(Theme.inkSecondary)).frame(width: 18, height: 18)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.ink).lineLimit(1)
                    Text(detail).font(.system(size: 12)).foregroundStyle(Theme.inkSecondary).lineLimit(1).truncationMode(.tail)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 13).padding(.vertical, 11)
            .background(hovering ? AnyShapeStyle(Theme.hover) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }.accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
    }
}

/// Over the writing box of a paused project.
struct ProjectPausedNote: View {
    @Environment(AppModel.self) private var model
    let project: LanesProject

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "pause.circle").font(.system(size: 14)).foregroundStyle(Theme.caution)
            Text("This project is paused. Nothing starts in it, and finished chats don't report here.").font(.system(size: 12.5)).foregroundStyle(Theme.inkSecondary).lineLimit(2)
            Spacer(minLength: 8)
            Button("Resume") { model.setPaused(project.id, false) }.buttonStyle(QuietButtonStyle(compact: true)).fixedSize()
        }
        .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 8)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
        .accessibilityElement(children: .contain)
    }
}
