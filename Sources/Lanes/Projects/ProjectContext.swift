import SwiftUI
import AppKit
import LanesCore

/// Files and folders on their way into a project.
@MainActor
enum ProjectIntake {
    /// Files are copied in. A folder stays where it is, and the project works in it from now on. For a file whose
    /// name is taken by another one, it asks.
    static func add(_ urls: [URL], to id: UUID, _ model: AppModel, asks: @MainActor (String) -> Choice = ask) {
        guard let project = model.project(id) else { return }
        let place = model.place(of: id)
        var failed: [String] = []
        for url in urls {
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) else { continue }
            if isFolder.boolValue {
                let folder = model.asListed(url).path
                if !project.folders.contains(folder) { model.updateProject(id) { $0.folders.append(folder) } }
                continue
            }
            let choice = place.hasOther(url) ? asks(url.lastPathComponent) : .both
            guard choice != .skip else { continue }
            do { try place.add(url, replacing: choice == .replace) } catch { failed.append("\(url.lastPathComponent) (\(error.localizedDescription))") }
        }
        if !failed.isEmpty { model.banner = "Lanes couldn't add \(ListFormatter.localizedString(byJoining: failed))." }
    }

    enum Choice { case replace, both, skip }

    static func ask(_ name: String) -> Choice {
        let alert = NSAlert()
        alert.messageText = "The project already has a file called “\(name)”"
        alert.informativeText = "Replace it with the new one, or keep both?"
        for title in ["Keep Both", "Replace", "Cancel"] { alert.addButton(withTitle: title) }
        switch alert.runModal() {
        case .alertFirstButtonReturn: return .both
        case .alertSecondButtonReturn: return .replace
        default: return .skip
        }
    }
}

/// The Overview's Context: the files every chat can read, what the chats made, and the folders they work in.
struct ProjectContext: View {
    @Environment(AppModel.self) private var model
    let project: LanesProject
    let host: ChatStore
    let shown: Bool
    @State private var files: [ProjectFile] = []
    @State private var looked = false
    @State private var dropping = false

    private struct Made: Identifiable { let link: ArtifactLink, path: String, chat: SessionRecord; var id: String { path } }

    var body: some View {
        let all = everythingMade, own = EntryLinker.canonicalPath(model.place(of: project.id).files) + "/"
        let made = all.filter { !$0.path.hasPrefix(own) }.prefix(30), makers = Dictionary(all.map { ($0.path, $0.chat.maker) }) { first, _ in first }
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                heading("Files", first: true) { Button("Add files…") { add(ProjectChooser.choose(folders: false)) }.buttonStyle(QuietLinkStyle()) }
                if files.isEmpty, looked { drop } else {
                    ForEach(files) { file in
                        // One its chats made says who.
                        FileLine(link: file.link, name: file.name, detail: "\(file.bytes.formatted(.byteCount(style: .file))) · \(ConversationDate.label(for: file.modified))", maker: makers[EntryLinker.canonicalPath(file.url)], isOpen: host.panel == .file(file.link),
                                 open: { open(file.link) }, remove: { trash(file) })
                    }
                }
                if !made.isEmpty {
                    heading("Made by chats") { EmptyView() }
                    ForEach(made) { one in
                        FileLine(link: one.link, name: one.link.title, detail: model.title(of: one.chat.id), maker: one.chat.maker, showsKind: false, isOpen: host.panel == .file(one.link), open: { open(one.link) }, remove: nil)
                    }
                }
                heading("Folders") { Button("Add a folder…") { add(ProjectChooser.choose(folders: true)) }.buttonStyle(QuietLinkStyle()) }
                if project.folders.isEmpty {
                    Text("None of yours. Its chats work in a folder of their own that Lanes keeps.").font(.system(size: 12.5)).foregroundStyle(Theme.inkSecondary).lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 8).padding(.vertical, 4)
                }
                ForEach(project.folders, id: \.self) { ProjectFolderLine(path: $0, project: project) }
            }
            .padding(.horizontal, 6).padding(.bottom, 28)
        }
        .overlay {
            if dropping {
                ZStack {
                    RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).fill(Theme.surface.opacity(0.9))
                    RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(Theme.accent, lineWidth: 1.5)
                    Text("Drop to add to “\(project.name)”").font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.ink)
                }
                .padding(8).allowsHitTesting(false).transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.12), value: dropping)
        .onDrop(of: [.fileURL], isTargeted: $dropping) { WritingBox<EmptyView>.load($0) { add($0) }; return true }
        .task(id: "\(project.id)\(shown)") {
            // Its chats add files too.
            while shown, !Task.isCancelled {
                if NSApp.isSeen || !looked { await look() }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
        .task(id: shown) { if shown { await ProjectDesk.shared.glances.follow(model) { model.project(project.id).map { model.chats(in: $0) + (model.conversation(of: $0).flatMap(model.record).map { [$0] } ?? []) } ?? [] } } }
    }

    private var drop: some View {
        Button { add(ProjectChooser.choose(folders: false)) } label: {
            VStack(spacing: 6) {
                Image(systemName: "doc.badge.plus").font(.system(size: 18, weight: .light)).foregroundStyle(Theme.inkTertiary)
                Text("Drop files here").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.ink)
                Text("Notes, data, pictures. Every chat can read them.").font(.system(size: 12)).foregroundStyle(Theme.inkSecondary)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 22)
            .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(Theme.line, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).padding(.horizontal, 8).padding(.top, 2).accessibilityLabel("Add files")
    }

    private func heading<Action: View>(_ title: String, first: Bool = false, @ViewBuilder action: () -> Action) -> some View {
        HStack {
            Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.inkSecondary).accessibilityAddTraits(.isHeader)
            Spacer()
            action()
        }
        .padding(.horizontal, 8).padding(.top, first ? 14 : 22).padding(.bottom, 6)
    }

    /// Pages, documents and pictures its chats wrote, wherever they are, the latest chat first.
    private var everythingMade: [Made] {
        var seen = Set<String>()
        return model.chats(in: project).flatMap { chat in
            (ProjectDesk.shared.glances[chat.id]?.made ?? []).compactMap { thing in thing.link.path.map { Made(link: thing.link, path: EntryLinker.canonicalPath(URL(fileURLWithPath: $0)), chat: chat) } }
        }
        .filter { FileManager.default.fileExists(atPath: $0.path) && seen.insert($0.path).inserted }
    }

    private func look() async {
        let place = model.place(of: project.id), found = await Task.detached { place.listFiles() }.value
        if found != files { withAnimation(looked ? .easeOut(duration: 0.15) : nil) { files = found } }
        looked = true
    }

    private func open(_ link: ArtifactLink) { host.panel = .file(link) }

    private func add(_ urls: [URL]) {
        ProjectIntake.add(urls, to: project.id, model)
        Task { await look() }
    }

    private func trash(_ file: ProjectFile) {
        do { try ProjectDesk.shared.trash(file.url) } catch { model.banner = "Lanes couldn't move \(file.name) to the Trash: \(error.localizedDescription)" }
        Task { await look() }
    }
}

/// A file with a small picture of it. A click opens it in the pane; it can be dragged to another app.
private struct FileLine: View {
    let link: ArtifactLink
    let name: String
    let detail: String
    var maker: Maker?
    var showsKind = true
    let isOpen: Bool
    let open: () -> Void
    /// To the Trash.
    let remove: (() -> Void)?
    @State private var hovering = false
    @State private var picture: NSImage?

    var body: some View {
        let kind = FileKind(link), path = link.path ?? ""
        HStack(spacing: 11) {
            ZStack {
                Rectangle().fill(Theme.bubble)
                if let picture { Image(nsImage: picture).resizable().interpolation(.high).scaledToFill() } else {
                    Image(systemName: kind == .document ? "doc.text" : kind.symbol).font(.system(size: 13)).foregroundStyle(Theme.inkTertiary)
                }
            }
            .frame(width: 42, height: 32).clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
            VStack(alignment: .leading, spacing: 2) {
                Text(Redaction.text(name)).font(.system(size: 13)).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
                HStack(spacing: 5) {
                    if let maker { MakerMark(maker: maker, size: 10, speaks: true).help("\(maker.name) made it") }
                    Text(showsKind ? "\(kind.name) · \(detail)" : detail).font(.system(size: 12)).foregroundStyle(Theme.inkSecondary).lineLimit(1)
                }
            }
            Spacer(minLength: 6)
            if hovering, let remove {
                Button(action: remove) { Image(systemName: "trash") }.buttonStyle(PaneButtonStyle()).help("Move it to the Trash").accessibilityLabel("Move \(name) to the Trash")
            }
        }
        .padding(.leading, 8).padding(.trailing, 6).padding(.vertical, 6)
        .background(isOpen ? AnyShapeStyle(Theme.selected) : hovering ? AnyShapeStyle(Theme.hover) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
        .contentShape(Rectangle()).onHover { hovering = $0 }
        .opensOnClick(open)
        .onDrag { NSItemProvider(contentsOf: URL(fileURLWithPath: path)) ?? NSItemProvider() }
        .contextMenu {
            Button("Open Here", action: open)
            FileActions(url: URL(fileURLWithPath: path))
            if let remove { Divider(); Button("Move to Trash", role: .destructive, action: remove) }
        }
        .task(id: path) { if [.page, .picture, .pdf].contains(kind) { picture = await Pictures.small(.file(path), width: 42, height: 32) } }
    }
}

/// A folder of the person's that the project works in. Taking it out leaves the folder itself alone.
struct ProjectFolderLine: View {
    @Environment(AppModel.self) private var model
    let path: String
    let project: LanesProject
    @State private var hovering = false

    var body: some View {
        let there = FileManager.default.fileExists(atPath: path), main = project.folders.first == path
        HStack(spacing: 11) {
            Image(systemName: "folder").font(.system(size: 13)).foregroundStyle(Theme.inkTertiary).frame(width: 42)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 7) {
                    Text((path as NSString).lastPathComponent).font(.system(size: 13)).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
                    if main, project.folders.count > 1 { Text("Main").font(.system(size: 11)).foregroundStyle(Theme.inkTertiary).help("Chats start here") }
                }
                Text(there ? model.paths.displayPath(path) : "It isn't there any more").font(.system(size: 12)).foregroundStyle(there ? AnyShapeStyle(Theme.inkSecondary) : AnyShapeStyle(Theme.caution)).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 6)
            if hovering { Menu { actions(main) } label: { Image(systemName: "ellipsis") }.menuStyle(.button).buttonStyle(PaneButtonStyle()).menuIndicator(.hidden).fixedSize().help("More").accessibilityLabel("More") }
        }
        .padding(.leading, 8).padding(.trailing, 6).padding(.vertical, 6)
        .background(hovering ? AnyShapeStyle(Theme.hover) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
        .contentShape(Rectangle()).onHoverHoldingMenus($hovering).contextMenu { actions(main) }
    }

    @ViewBuilder private func actions(_ main: Bool) -> some View {
        Button("Show in Finder") { OpenIn.finder(URL(fileURLWithPath: path)) }
        if !main { Button("Make It the Main Folder") { model.updateProject(project.id) { project in project.folders.removeAll { $0 == path }; project.folders.insert(path, at: 0) } } }
        Button("Take Out of the Project") { model.updateProject(project.id) { $0.folders.removeAll { $0 == path } } }
    }
}
