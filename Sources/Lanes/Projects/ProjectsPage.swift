import SwiftUI
import AppKit
import LanesCore

/// Every project: what each is for, and what goes on in it. A folder dropped here begins a new one.
struct ProjectsPage: View {
    @Environment(AppModel.self) private var model
    @State private var text = ""
    @State private var archived = false
    @State private var dropping = false

    var body: some View {
        let all = model.projects ?? [], put = all.filter(\.archived), shown = found(all)
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Projects").font(Theme.pageTitle).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                        Text("Talk to a project in one place. Its chats share instructions, files and memory.")
                            .font(.system(size: 13)).foregroundStyle(Theme.inkSecondary).lineSpacing(2)
                    }
                    Spacer(minLength: 16)
                    Button("New project") { model.makeProject() }.buttonStyle(PrimaryButtonStyle()).disabled(model.projects == nil)
                }
                if all.count > 3 || !put.isEmpty {
                    HStack(spacing: 10) {
                        HStack(spacing: 8) {
                            Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(Theme.inkTertiary).accessibilityHidden(true)
                            TextField("", text: $text).prompt("Search projects", shown: text.isEmpty).textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(Theme.ink).accessibilityLabel("Search projects")
                        }
                        .padding(.horizontal, 11).frame(height: 32).background(Theme.bubble, in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
                        if !put.isEmpty { QuietSwitch(choices: [(false, "Active"), (true, "Archived \(put.count)")], selection: $archived) }
                    }
                }
                if shown.isEmpty { if all.isEmpty { Beginnings() } else { Text(text.isEmpty ? (archived ? "Nothing is archived." : "Every project is archived.") : "Nothing matches “\(text)”.").font(.system(size: 13)).foregroundStyle(Theme.inkSecondary) } } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 270), spacing: 12, alignment: .top)], spacing: 12) { ForEach(shown) { ProjectCard(project: $0) } }
                }
                ClaudeProjectsLink()
            }
            .modifier(PageColumn())
        }
        .background(Theme.canvas)
        // Which chats ended by asking something is in what they said.
        .task { await ProjectDesk.shared.glances.follow(model, every: 8) { model.openProjects.flatMap { model.chats(in: $0) } } }
        .overlay { if dropping { RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(Theme.accent, lineWidth: 1.5).padding(8).allowsHitTesting(false) } }
        .onDrop(of: [.fileURL], isTargeted: $dropping) { providers in
            WritingBox<EmptyView>.load(providers) { urls in if ProjectDesk.shared.making == nil { model.makeProject() }; ProjectDesk.shared.making?.take(urls) }
            return true
        }
    }

    private func found(_ all: [LanesProject]) -> [LanesProject] {
        let query = text.trimmingCharacters(in: .whitespaces)
        return all.filter { $0.archived == (archived && all.contains(where: \.archived)) && (query.isEmpty || (FuzzyMatch.score(query, in: "\($0.name) \($0.goal)") ?? 0) >= 60) }
            .sorted { model.lastActive(in: $0) > model.lastActive(in: $1) }
    }
}

/// A project on its page: its icon, name and goal, who's at work, and when anything last happened.
private struct ProjectCard: View {
    @Environment(AppModel.self) private var model
    let project: LanesProject
    @State private var hovering = false

    var body: some View {
        let counts = model.standings(in: project), chats = model.chats(in: project), makers = Self.makers(chats)
        Button { model.openProject(project.id) } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    ProjectIcon(project, size: 34)
                    Spacer()
                    HStack(spacing: -5) {
                        ForEach(makers, id: \.self) { maker in
                            MakerMark(maker: maker, size: 11).frame(width: 21, height: 21).background(Theme.canvasSolid, in: Circle()).overlay(Circle().strokeBorder(Theme.line, lineWidth: 1))
                        }
                    }
                    .opacity(hovering ? 0 : 1).help(makers.isEmpty ? "" : "At work here: " + ListFormatter.localizedString(byJoining: makers.map(\.name)))
                    .accessibilityElement(children: .ignore).accessibilityLabel(makers.map(\.name).joined(separator: ", ")).accessibilityHidden(makers.isEmpty)
                }
                Text(project.name).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(1).padding(.top, 12)
                Text(project.goal.isEmpty ? (project.coordinates ? "No goal yet" : "Chats that share what they know") : project.goal).font(.system(size: 12.5)).foregroundStyle(project.goal.isEmpty ? AnyShapeStyle(Theme.inkTertiary) : AnyShapeStyle(Theme.inkSecondary))
                    .lineSpacing(2).lineLimit(2).multilineTextAlignment(.leading).frame(height: 34, alignment: .topLeading).padding(.top, 4)
                HStack(spacing: 6) {
                    state(counts, chats.count)
                    Spacer(minLength: 6)
                    Text(ConversationDate.label(for: model.lastActive(in: project))).foregroundStyle(Theme.inkTertiary)
                }
                .font(.system(size: 12)).monospacedDigit().lineLimit(1).padding(.top, 14)
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(hovering ? AnyShapeStyle(Theme.bubble) : AnyShapeStyle(Theme.surface), in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) {
            if hovering {
                Menu { ProjectMenu(project: project) } label: { Image(systemName: "ellipsis") }.menuStyle(.button).buttonStyle(PaneButtonStyle()).menuIndicator(.hidden).fixedSize().padding(10)
                    .help("More").accessibilityLabel("More for \(project.name)")
            }
        }
        .onHoverHoldingMenus($hovering).contextMenu { ProjectMenu(project: project) }
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
    }

    @ViewBuilder private func state(_ counts: [ChatStanding: Int], _ all: Int) -> some View {
        if project.archived { Text("Archived").foregroundStyle(Theme.inkTertiary) } else if project.paused {
            Label("Paused", systemImage: "pause.fill").labelStyle(.titleAndIcon).foregroundStyle(Theme.inkSecondary)
        } else if let going = ProjectHeader.going(counts) {
            if going.loud { StandingSign(standing: .waiting, size: 11.5) } else if counts[.working] != nil { Spinner(size: 10, quiet: true) } else { StandingSign(standing: .ready, size: 11.5) }
            Text(going.words).foregroundStyle(going.loud ? AnyShapeStyle(Theme.caution) : AnyShapeStyle(Theme.inkSecondary))
        } else { Text(all == 0 ? "No chats yet" : all == 1 ? "1 chat" : "\(all) chats").foregroundStyle(Theme.inkTertiary) }
    }

    /// The agents that worked here, the latest first.
    private static func makers(_ chats: [SessionRecord]) -> [Maker] { chats.reduce(into: []) { if !$0.contains($1.maker) { $0.append($1.maker) } } }
}

/// Before there's a project: what one is good for, each a click from being one.
private struct Beginnings: View {
    @Environment(AppModel.self) private var model

    private static let ideas: [(symbol: String, title: String, detail: String, name: String, goal: String)] = [
        ("tray.and.arrow.down", "Something you keep feeding", "Bugs, ideas and requests for one app, sent as they come.", "", "Keep the app healthy: fix what comes in, and tell me what matters"),
        ("square.stack.3d.up", "Something too big for one chat", "A build or a move, in pieces that go side by side.", "", "Build what the plan describes, a piece at a time"),
        ("doc.on.doc", "Work that isn't code", "Papers, research or a book: add the files and ask.", "", "Read what's here, answer from it, and write it up"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("A project suits work that goes on longer than one conversation. For instance:").font(.system(size: 13)).foregroundStyle(Theme.inkSecondary)
            VStack(spacing: 0) {
                ForEach(Array(Self.ideas.enumerated()), id: \.offset) { index, idea in
                    if index > 0 { RowLine() }
                    Row(symbol: idea.symbol, title: idea.title, detail: idea.detail) {
                        model.makeProject()
                        ProjectDesk.shared.making?.goal = idea.goal
                    }
                }
            }
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            Text("Or drop a folder here.").font(.system(size: 12.5)).foregroundStyle(Theme.inkTertiary)
        }
    }

    private struct Row: View {
        let symbol: String, title: String, detail: String
        let act: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: act) {
                HStack(spacing: 13) {
                    Image(systemName: symbol).font(.system(size: 15)).foregroundStyle(Theme.inkSecondary).frame(width: 24)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.ink)
                        Text(detail).font(.system(size: 12.5)).foregroundStyle(Theme.inkSecondary)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.inkTertiary).opacity(hovering ? 1 : 0.5)
                }
                .padding(.horizontal, 14).padding(.vertical, 12).contentShape(Rectangle())
            }
            .buttonStyle(.plain).onHover { hovering = $0 }
        }
    }
}

extension ProjectDraft {
    /// What was dropped, and a name from the first folder when there's none yet.
    mutating func take(_ urls: [URL]) {
        add(urls)
        if name.isEmpty, let folder = folders.first { name = ProjectDraft(folder: folder).name; follow() }
    }
}
