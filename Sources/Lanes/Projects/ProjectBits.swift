import SwiftUI
import AppKit
import LanesCore

// MARK: In the chat

/// The chats a project's conversation started, live, where it started them.
struct StartedChats: View {
    @Environment(AppModel.self) private var model
    let call: ToolCall
    let chat: ChatStore

    var body: some View {
        let project = model.record(chat.id)?.project.flatMap(model.project)
        let chats = project.map { project in model.records.filter { $0.project == project.id && $0.id != project.conversation }.map { (id: $0.id, title: model.title(of: $0.id)) } } ?? []
        let started = call.startedChats(among: chats)
        VStack(alignment: .leading, spacing: 6) {
            ForEach(started, id: \.self) { id in if let record = model.record(id), let project { StartedChat(record: record, project: project, host: chat) } }
            if started.isEmpty { waiting }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: started) { await ProjectDesk.shared.glances.follow(model) { started.compactMap(model.record) } }
    }

    /// Being started, not started, or taken off the list since.
    private var waiting: some View {
        HStack(spacing: 10) {
            if call.state == .running { Spinner(size: 11, quiet: true) } else { Image(systemName: call.state == .failed ? "exclamationmark.triangle" : "text.bubble").font(.system(size: 12)).foregroundStyle(Theme.inkTertiary) }
            Text(call.askedTitle.map { Redaction.text($0) } ?? "A chat").foregroundStyle(Theme.ink).lineLimit(1)
            Text(call.state == .running ? "Starting…" : call.state == .failed ? "It couldn't start" : "Not in Lanes any more").foregroundStyle(Theme.inkTertiary).fixedSize()
        }
        .font(.system(size: 13)).padding(.horizontal, 12).frame(height: 38)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .help(call.state == .failed ? String(call.output.prefix(400)) : "")
    }
}

private struct StartedChat: View {
    @Environment(AppModel.self) private var model
    let record: SessionRecord
    let project: LanesProject
    let host: ChatStore
    @State private var hovering = false

    var body: some View {
        let standing = model.stands(record), glance = ProjectDesk.shared.glances[record.id], isOpen = host.panel == .chat(record.id), title = model.title(of: record.id)
        let words = ChatWords.line(record, standing, glance, model)
        VStack(alignment: .leading, spacing: 0) {
            line(standing, glance, isOpen, title, words)
            ChatWorkNote(id: record.id, place: .card).padding(.leading, 48).padding(.trailing, 13).padding(.bottom, 11)
        }
        .background(hovering || isOpen ? AnyShapeStyle(Theme.bubble) : AnyShapeStyle(Theme.surface), in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .onHover { hovering = $0 }.contextMenu { SessionMenu(sessionId: record.id, place: .sidebar) }
        .frame(maxWidth: 520, alignment: .leading)
    }

    private func line(_ standing: ChatStanding, _ glance: ChatGlance?, _ isOpen: Bool, _ title: String, _ words: (text: String, loud: Bool)) -> some View {
        Button { if isOpen { host.panel = .overview } else { model.openChat(record.id, in: project) } } label: {
            HStack(spacing: 11) {
                MakerTile(record: record, working: standing == .working && !model.leadDesk.isInLine(record.id), size: 26)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.tail)
                    Text(Redaction.text(words.text)).font(.system(size: 12)).foregroundStyle(words.loud ? AnyShapeStyle(Theme.caution) : AnyShapeStyle(Theme.inkSecondary)).lineLimit(1).truncationMode(.tail)
                }
                Spacer(minLength: 8)
                if let glance, glance.files > 0, model.work(of: record.id)?.isWaiting != true || standing == .working { LineCounts(added: glance.added, removed: glance.removed) }
                state(standing)
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.inkTertiary).opacity(hovering || isOpen ? 1 : 0.5)
            }
            .padding(.leading, 11).padding(.trailing, 13).padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(isOpen ? "Back to the Overview" : "Open it beside this conversation")
        .accessibilityElement(children: .ignore).accessibilityLabel("Chat: \(title)").accessibilityValue("\(record.maker.name), \(standing.title). \(words.text)").accessibilityAddTraits(.isButton)
    }

    @ViewBuilder private func state(_ standing: ChatStanding) -> some View {
        switch standing {
        case .waiting: ActivityIndicator(activity: .needsYou("Waiting on you"), size: 12)
        case .working: EmptyView()
        case .ready: ActivityIndicator(activity: .unseen, size: 12)
        case .done: Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.inkTertiary).help("Done")
        case .idle: EmptyView()
        }
    }
}

// MARK: In the sidebar

/// A project in the sidebar. A click opens it; the arrow shows or hides its chats.
struct ProjectRow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.lanesGlass) private var glass
    let project: LanesProject
    let folded: Bool
    var cursor = false
    let onFold: () -> Void
    @State private var hovering = false

    var body: some View {
        let chats = model.listedChats(in: project), selected = model.shownProject?.id == project.id
        let lead = model.conversation(of: project).map { model.mark($0) } ?? .none
        Button { model.openProject(project.id) } label: {
            HStack(spacing: SidebarMetrics.gap) {
                ProjectGlyph(project, size: 11.5).frame(width: SidebarMetrics.icon)
                Text(project.name).font(.system(size: 13, weight: lead.isLoud ? .medium : .regular)).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.tail)
                if project.pinned { Image(systemName: "pin.fill").font(.system(size: 7.5)).foregroundStyle(Theme.inkTertiary).help("Pinned").accessibilityLabel("Pinned") }
                if !chats.isEmpty {
                    Button { withAnimation(.easeOut(duration: 0.15)) { onFold() } } label: {
                        Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.inkTertiary).rotationEffect(.degrees(folded ? 0 : 90)).frame(width: 16, height: 20).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).padding(.leading, -3).opacity(hovering || folded ? 1 : 0).help(folded ? "Show its chats" : "Hide its chats").accessibilityHidden(true)
                }
                Spacer(minLength: 4)
                if hovering { Color.clear.frame(width: 42) } else if project.paused { Image(systemName: "pause.fill").font(.system(size: 9)).foregroundStyle(Theme.inkTertiary).frame(width: 14).help("Paused") }
                else if lead != .none { MarkIcon(mark: lead) } else if folded { FoldedMark(ids: chats.map(\.id)) }
            }
            .padding(.leading, SidebarMetrics.iconStart).padding(.trailing, 8)
            .modifier(RowFill(selected: selected, hovering: hovering, cursor: cursor))
        }
        .buttonStyle(.plain)
        .overlay(alignment: .trailing) {
            if hovering {
                HStack(spacing: 0) {
                    Menu { ProjectMenu(project: project) } label: { Image(systemName: "ellipsis").font(.system(size: 12)) }.menuStyle(.button).menuIndicator(.hidden).fixedSize().accessibilityLabel("More for \(project.name)")
                    Button { model.newChat(in: project.id) } label: { Image(systemName: "plus").font(.system(size: 12)) }.disabled(project.paused)
                        .help("New chat in “\(project.name)”").accessibilityLabel("New chat in \(project.name)")
                }
                .buttonStyle(BarButtonStyle(size: CGSize(width: 24, height: 22))).padding(.trailing, 10)
            }
        }
        .onHoverHoldingMenus($hovering).contextMenu { ProjectMenu(project: project) }
        .dropDestination(for: URL.self) { urls, _ in
            ProjectIntake.add(urls, to: project.id, model)
            return true
        }
        .help([project.name, project.goal].filter { !$0.isEmpty }.joined(separator: "\n"))
        .accessibilityElement(children: .contain).accessibilityLabel("Project: \(project.name)")
        .accessibilityAction(named: folded ? "Show chats" : "Hide chats", onFold)
    }
}

// MARK: In menus

/// "Project" in a conversation's menu: which one it's in, moving it, or making one from it.
struct ConversationProjectMenu: View {
    @Environment(AppModel.self) private var model
    let record: SessionRecord

    var body: some View {
        let mine = model.project(record.project)
        if model.canMove(record) {
            if let mine { Button("Open “\(mine.name)”") { model.openChat(record.id, in: mine) } }
            Menu(mine == nil ? "Move to a Project" : "Move to Another Project") {
                ForEach(model.openProjects.filter { $0.id != record.project }) { project in Button { model.askToMove(record.id, to: project.id) } label: { Label(project.name, systemImage: project.symbol) } }
                if model.openProjects.contains(where: { $0.id != record.project }) { Divider() }
                Button("New Project From This…") { model.makeProject(from: model.isProjectsOwn(record.folder) ? nil : URL(fileURLWithPath: record.folder, isDirectory: true), chat: record.id) }
            }
            if let mine { Button("Take Out of “\(mine.name)”") { model.move(record.id, to: nil) } }
            if record.maker == .claude, record.hasConversation, !model.isEmpty(record) { Button("Send to a Claude Project…") { model.sendToClaudeProject(record.id) }.help("One of Claude's own projects, in Anthropic's cloud") }
        }
    }
}
