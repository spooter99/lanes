import SwiftUI
import AppKit
import LanesCore

/// A project that's being made.
struct ProjectDraft: Identifiable {
    let id = UUID()
    var name = ""
    var goal = ""
    var symbol = "folder"
    /// Until the person picks one, the icon goes with the name.
    var iconByHand = false
    var color: AccountColor
    var folders: [URL] = []
    var files: [URL] = []
    var coordinates = true
    var lead = LanesProject.Agent()
    /// Who does its chats, unless another is asked for.
    var worker = LanesProject.Agent()
    /// A conversation that moves into it.
    var chat: UUID?

    init(folder: URL? = nil, chat: UUID? = nil, color: AccountColor = .teal, name: String = "", goal: String = "") {
        (self.chat, self.color, self.name, self.goal) = (chat, color, name, goal)
        if let folder {
            folders = [folder]
            if name.isEmpty { self.name = folder.folderName.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ").capitalizedFirst }
        }
        follow()
    }

    mutating func follow() { if !iconByHand { symbol = ProjectSymbol.suited(to: name, goal: goal) } }

    /// Folders stay where they are and are worked in; files are copied in.
    mutating func add(_ urls: [URL]) {
        for url in urls {
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) else { continue }
            if isFolder.boolValue { if !folders.contains(url) { folders.append(url) } } else if !files.contains(url) { files.append(url) }
        }
    }

    var project: LanesProject {
        LanesProject(name: name.trimmingCharacters(in: .whitespacesAndNewlines), goal: goal.trimmingCharacters(in: .whitespacesAndNewlines), symbol: symbol, color: color,
                     folders: folders.map(\.path), coordinates: coordinates, lead: lead, worker: worker)
    }
}

extension AppModel {
    /// Makes it, puts its files in, and opens it.
    @discardableResult
    func make(_ draft: ProjectDraft) -> UUID? {
        var project = draft.project
        guard !project.name.isEmpty else { return nil }
        project.folders = draft.folders.map { asListed($0).path }
        guard addProject(project) else { return nil }
        let place = place(of: project.id)
        var failed: [String] = []
        for file in draft.files { do { try place.add(file) } catch { failed.append(file.lastPathComponent) } }
        openProject(project.id)
        if !failed.isEmpty { banner = "“\(project.name)” is ready, but Lanes couldn't copy \(ListFormatter.localizedString(byJoining: failed)) into it." }
        if let chat = draft.chat { askToMove(chat, to: project.id) }
        return project.id
    }
}

/// New project: what it's called, what it's for, what it works with, and who leads it.
struct NewProjectSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var draft: ProjectDraft
    @State private var dropping = false
    @FocusState private var naming: Bool

    var body: some View {
        SheetPage(title: "New project") {
            VStack(alignment: .leading, spacing: 16) {
                field("Name") {
                    HStack(spacing: 10) {
                        ProjectIconButton(symbol: $draft.symbol, color: $draft.color, size: 34) { draft.iconByHand = true }
                        TextField("", text: $draft.name).prompt("Faster checkout", shown: draft.name.isEmpty).quietField().focused($naming).accessibilityLabel("Name")
                            .onChange(of: draft.name) { draft.follow() }
                    }
                }
                field("What do you want to work on?") {
                    TextField("", text: $draft.goal, axis: .vertical).lineLimit(1...3).prompt("Hold the checkout under a second on a slow phone", shown: draft.goal.isEmpty).quietField(grows: true).accessibilityLabel("What do you want to work on?")
                        .onChange(of: draft.goal) { draft.follow() }
                }
                field("Context", note: "Folders on this Mac that it works in, and files every chat can read.") { context }
                RowGroup {
                    SwitchRow(title: "\(draft.lead.maker.name) leads this project", detail: draft.coordinates ? "You talk to the project in one conversation. It starts a chat for each piece of work and follows them."
                                                                                                 : "Only a place for chats that share instructions, files and memory.", isOn: $draft.coordinates)
                    if draft.coordinates {
                        RowLine()
                        SettingRow(title: "Who leads") { AgentButton(agent: $draft.lead, project: draft.project) }
                    }
                }
            }
        } note: { EmptyView() } buttons: {
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(QuietButtonStyle())
            Button("Create project") { model.make(draft); dismiss() }.keyboardShortcut(.defaultAction).buttonStyle(PrimaryButtonStyle())
                .disabled(draft.name.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .onDrop(of: [.fileURL], isTargeted: $dropping) { WritingBox<EmptyView>.load($0) { draft.add($0) }; return true }
        .onAppear { naming = true }
    }

    private func field<Content: View>(_ title: String, note: String? = nil, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.ink)
                if note != nil { Text("Optional").font(.system(size: 12)).foregroundStyle(Theme.inkTertiary) }
            }
            content()
            if let note { Text(note).font(.system(size: 12)).foregroundStyle(Theme.inkTertiary) }
        }
    }

    private var context: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !draft.folders.isEmpty || !draft.files.isEmpty {
                FlowRow(spacing: 6) {
                    ForEach(draft.folders, id: \.self) { url in chip(url, "folder", url == draft.folders.first && draft.folders.count > 1 ? "Main" : nil) { draft.folders.removeAll { $0 == url } } }
                    ForEach(draft.files, id: \.self) { url in chip(url, FileKind(ArtifactLink(title: "", path: url.path)).symbol, nil) { draft.files.removeAll { $0 == url } } }
                }
            }
            HStack(spacing: 8) {
                Button { choose(folders: true) } label: { adds("Add a folder", "folder.badge.plus") }
                Button { choose(folders: false) } label: { adds("Add files", "doc.badge.plus") }
                Spacer(minLength: 0)
                Text(dropping ? "Let go to add" : "or drop them here").foregroundStyle(dropping ? AnyShapeStyle(Theme.ink) : AnyShapeStyle(Theme.inkTertiary)).padding(.trailing, 6)
            }
            .font(.system(size: 12.5)).buttonStyle(ComposerButtonStyle())
        }
        .padding(6).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
            .strokeBorder(dropping ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.line), style: StrokeStyle(lineWidth: dropping ? 1.5 : 1, dash: dropping ? [] : [4, 3])))
    }

    /// The two signs aren't as tall as each other; the words stay on one line.
    private func adds(_ words: String, _ symbol: String) -> some View {
        HStack(spacing: 7) { Image(systemName: symbol).frame(width: 16, height: 16); Text(words) }
    }

    private func chip(_ url: URL, _ symbol: String, _ tag: String?, remove: @escaping () -> Void) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 11)).foregroundStyle(Theme.inkTertiary)
            Text(url.lastPathComponent).font(.system(size: 12.5)).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle).frame(maxWidth: 220).fixedSize()
            if let tag { Text(tag).font(.system(size: 11)).foregroundStyle(Theme.inkTertiary) }
            Button(action: remove) { Image(systemName: "xmark").font(.system(size: 8, weight: .semibold)).foregroundStyle(Theme.inkSecondary).frame(width: 16, height: 16).contentShape(Rectangle()) }
                .buttonStyle(.plain).help("Leave it out").accessibilityLabel("Leave out \(url.lastPathComponent)")
        }
        .padding(.leading, 9).padding(.trailing, 5).frame(height: 28)
        .background(Theme.bubble, in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
        .help(model.paths.displayPath(url))
    }

    private func choose(folders: Bool) { draft.add(ProjectChooser.choose(folders: folders)) }
}

/// macOS's own panel, for folders a project works in or files it keeps.
@MainActor
enum ProjectChooser {
    static func choose(folders: Bool) -> [URL] {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = folders
        panel.canChooseFiles = !folders
        panel.canCreateDirectories = folders
        panel.message = folders ? "Choose the folders this project works in. They stay where they are." : "Choose files for every chat in this project. Lanes copies them in."
        panel.prompt = "Add"
        return panel.runModal() == .OK ? panel.urls : []
    }
}
