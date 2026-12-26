import SwiftUI
import AppKit
import LanesCore

/// What sort of thing a file is, for its card and how the panel shows it.
enum FileKind: Equatable {
    case page, document, picture, pdf, table, code
    /// Something macOS itself can show: Office and iWork files, films, sound, fonts.
    case other

    init(_ link: ArtifactLink) {
        guard let path = link.path else { self = .page; return }
        switch (path as NSString).pathExtension.lowercased() {
        case "html", "htm", "svg": self = .page
        case "md", "markdown": self = .document
        case "png", "jpg", "jpeg", "gif", "webp", "heic", "tiff", "tif", "bmp", "ico", "icns": self = .picture
        case "pdf": self = .pdf
        case "csv", "tsv": self = .table
        case "docx", "doc", "xlsx", "xls", "pptx", "ppt", "pages", "numbers", "key", "rtf", "rtfd", "mp4", "mov", "m4v", "mp3", "m4a", "wav", "aiff",
             "ttf", "otf", "usdz", "epub": self = .other
        default: self = .code
        }
    }

    var name: String {
        switch self {
        case .page: "Web page"
        case .document: "Document"
        case .picture: "Picture"
        case .pdf: "PDF"
        case .table: "Table"
        case .code: "Code"
        case .other: "File"
        }
    }

    var symbol: String {
        switch self {
        case .page: "macwindow"
        case .document: "doc.richtext"
        case .picture: "photo"
        case .pdf, .other: "doc"
        case .table: "tablecells"
        case .code: "chevron.left.forwardslash.chevron.right"
        }
    }

    /// Both a finished look and the code behind it.
    var hasPreview: Bool { [.page, .document, .table].contains(self) }
}

extension PanelContent: Identifiable {
    /// The same thing opened twice is one tab.
    var id: String {
        switch self {
        case .file(let link): "file " + (link.path ?? link.url?.absoluteString ?? link.title)
        case .changes: "changes"
        case .reading(let id, _): "reading " + id
        case .task(let id, _): "task " + id
        case .helper(let file, _): "helper " + file
        case .site(let url): "site " + url.absoluteString
        case .overview: "overview"
        case .inside: "inside"
        case .chat(let id): "chat " + id.uuidString
        }
    }

    /// Its name on a tab.
    @MainActor func title(_ model: AppModel) -> String { if case .chat(let id) = self { model.title(of: id) } else { title } }

    var title: String {
        switch self {
        case .overview: "Overview"
        case .inside: "In this chat"
        case .chat: "Chat"
        case .file(let link): link.title
        case .changes: "Changes"
        case .reading(_, let text): Self.firstWords(text)
        case .task(_, let title), .helper(_, let title): title
        case .site(let url): LocalSite.name(url)
        }
    }

    /// A reply's heading, or how it begins.
    private static func firstWords(_ text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline).first { $0.contains(where: \.isLetter) } ?? "Reply"
        let plain = line.drop { !$0.isLetter && !$0.isNumber }.filter { !"*`#_".contains($0) }
        return plain.count > 48 ? plain.prefix(48).trimmingCharacters(in: .whitespaces) + "…" : String(plain)
    }
}

/// The card beside the chat. Whatever was opened since it came up stays as it was left, a tab away.
struct SidePanel: View {
    let chat: ChatStore
    let content: PanelContent
    /// There's no room for both, so it has taken the chat's place.
    var instead = false

    var body: some View {
        ZStack {
            ForEach(chat.opened) { opened in
                let shown = opened.id == content.id
                pane(opened, shown: shown)
                    .opacity(shown ? 1 : 0)
                    .allowsHitTesting(shown)
                    .accessibilityHidden(!shown)
            }
        }
        .environment(\.paneInstead, instead)
        // A chat keeps the look it has everywhere: the page's own colour, with an edge round it.
        .background(isChat ? Theme.canvas : Theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .overlay { if isChat { RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(Theme.line, lineWidth: 1).allowsHitTesting(false) } }
        .accessibilityElement(children: .contain).accessibilityLabel("Beside the chat")
    }

    private var isChat: Bool { if case .chat = content { true } else { false } }

    @ViewBuilder private func pane(_ content: PanelContent, shown: Bool) -> some View {
        switch content {
        case .file(let link): FilePane(link: link, content: content, chat: chat, shown: shown).modifier(CountsAsOpened(link: link, chat: chat.id, shown: shown))
        case .changes(let path): ChangesPane(path: path, content: content, chat: chat, shown: shown)
        case .reading(_, let text): ReadingPane(text: text, content: content, chat: chat)
        case .task(let id, _): TaskPane(id: id, content: content, chat: chat, shown: shown)
        case .site(let url): SitePane(url: url, content: content, chat: chat, shown: shown)
        case .helper(let file, _): HelperPane(file: file, content: content, chat: chat, shown: shown)
        case .inside: InsidePane(content: content, chat: chat, shown: shown)
        case .overview: OverviewPane(chat: chat, content: content, shown: shown)
        case .chat(let id): ProjectChatPane(id: id, content: content, host: chat, shown: shown)
        }
    }
}

extension EnvironmentValues {
    /// The panel has taken the chat's place: its header leads back to the chat.
    @Entry var paneInstead = false
}

/// A pane's header: what's open (its name, or tabs once there are several), its few actions, close.
struct PaneBar<Detail: View, Actions: View>: View {
    @Environment(AppModel.self) private var model
    @Environment(\.paneInstead) private var instead
    let chat: ChatStore
    let content: PanelContent
    @ViewBuilder var detail: Detail
    @ViewBuilder var actions: Actions

    var body: some View {
        let tabs = chat.opened.count > 1
        HStack(spacing: 2) {
            // From something opened out of the Overview, the way back leads there first.
            if instead, chat.opened.first != .overview || content == .overview {
                Button { chat.closePanel() } label: { Image(systemName: "chevron.left") }
                    .buttonStyle(PaneButtonStyle()).help("Back to the chat (Escape)").accessibilityLabel("Back to the chat")
            }
            if tabs {
                PaneTabs(chat: chat, content: content)
            } else {
                HStack(spacing: 8) {
                    Text(Redaction.text(content.title(model))).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.ink)
                        .lineLimit(1).truncationMode(.middle).layoutPriority(1)
                    detail
                }
                .padding(.leading, instead ? 2 : 8)
                Spacer(minLength: 8)
            }
            actions
            if !instead {
                Button { chat.closePanel() } label: { Image(systemName: "xmark") }
                    .buttonStyle(PaneButtonStyle()).help("Close (Escape)").accessibilityLabel("Close the panel")
            }
        }
        .padding(.horizontal, 6)
        .frame(height: 36)
    }
}

private struct PaneTabs: View {
    let chat: ChatStore
    let content: PanelContent
    @State private var room: CGFloat = 400
    @State private var more = ScrollEnds()

    var body: some View {
        // The Overview is always there to go back to, and takes no room from what's open now.
        let back = chat.opened.first == .overview && content != .overview
        HStack(spacing: 0) {
            if back {
                Button { chat.panel = .overview } label: { Image(systemName: "chevron.left") }
                    .buttonStyle(PaneButtonStyle()).help("Back to the Overview (Escape)").accessibilityLabel("Back to the Overview")
            }
            tabs(chat.opened.filter { !back || $0 != .overview })
        }
    }

    private func tabs(_ opened: [PanelContent]) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(opened) { tab in PaneTab(tab: tab, open: tab.id == content.id, chat: chat, room: room).id(tab.id) }
                }
                .frame(height: 36)
                .onGeometryChange(for: ScrollEnds.self) { [room] in ScrollEnds($0.frame(in: .named("tabs")), in: room) } action: { more = $0 }
            }
            .coordinateSpace(.named("tabs")).fading(more, before: 18, after: 18)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { room = $0 }
            .onAppear { proxy.scrollTo(content.id) }
            .onChange(of: chat.panel?.id) { _, id in if let id { proxy.scrollTo(id) } }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct PaneTab: View {
    @Environment(AppModel.self) private var model
    let tab: PanelContent
    let open: Bool
    let chat: ChatStore
    /// For all the tabs: the open one never takes more, so its name and its × are in view.
    let room: CGFloat
    @State private var hovering = false

    var body: some View {
        let title = tab.title(model), stays = tab == .overview, most: CGFloat = min(chat.opened.count > 2 ? 150 : 210, max(48, room - 33))
        HStack(spacing: 4) {
            Button { chat.panel = tab } label: {
                Text(Redaction.text(title)).font(.system(size: 12.5, weight: open ? .medium : .regular))
                    .foregroundStyle(open || hovering ? AnyShapeStyle(Theme.ink) : AnyShapeStyle(Theme.inkSecondary))
                    .lineLimit(1).truncationMode(.middle).frame(maxWidth: most).fixedSize()
                    .padding(.leading, 9).padding(.trailing, stays ? 9 : 0).frame(height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(open ? .isSelected : [])
            if !stays { Button { chat.closeTab(tab) } label: {
                Image(systemName: "xmark").font(.system(size: 8, weight: .semibold)).foregroundStyle(Theme.inkSecondary)
                    .frame(width: 16, height: 16).contentShape(Rectangle())
            }
            .buttonStyle(.plain).opacity(open || hovering ? 1 : 0).padding(.trailing, 4)
            .help("Close \(title)").accessibilityLabel("Close \(title)") }
        }
        .background(open ? AnyShapeStyle(Theme.selected) : hovering ? AnyShapeStyle(Theme.hover) : AnyShapeStyle(.clear),
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .onHover { hovering = $0 }
    }
}

/// In place of something that can't be shown: what it is, why, and what to do about it.
struct PaneMessage<Actions: View>: View {
    var icon: NSImage?
    let title: String
    let detail: String
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: 6) {
            if let icon { Image(nsImage: icon).resizable().frame(width: 56, height: 56).padding(.bottom, 6).accessibilityHidden(true) }
            Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.ink)
            Text(detail).font(.system(size: 13)).foregroundStyle(Theme.inkSecondary).lineSpacing(2)
            HStack(spacing: 8) { actions }.buttonStyle(QuietButtonStyle()).padding(.top, 10)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 320).padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// One reply on its own, large and calm: for long answers, and for Arabic, which a terminal can't set properly.
private struct ReadingPane: View {
    let text: String
    let content: PanelContent
    let chat: ChatStore
    @AppStorage("readingTextSize") private var size = 16.0

    var body: some View {
        VStack(spacing: 0) {
            PaneBar(chat: chat, content: content) { EmptyView() } actions: {
                Button { size = max(13, size - 1) } label: { Image(systemName: "textformat.size.smaller") }
                    .buttonStyle(PaneButtonStyle()).disabled(size <= 13).help("Smaller text").accessibilityLabel("Smaller text")
                Button { size = min(26, size + 1) } label: { Image(systemName: "textformat.size.larger") }
                    .buttonStyle(PaneButtonStyle()).disabled(size >= 26).help("Bigger text").accessibilityLabel("Bigger text")
                CopyButton(text: text).buttonStyle(PaneButtonStyle()).help("Copy this reply")
            }
            ScrollView { Article(text: text, size: size) }
        }
    }
}

/// Words set for reading: a narrow column, open lines.
struct Article: View {
    let text: String
    let size: CGFloat

    var body: some View {
        MarkdownView(text: text, size: size, lineSpacing: size * 0.42).equatable()
            .frame(maxWidth: size * 41)
            .padding(.horizontal, 32).padding(.top, 20).padding(.bottom, 48)
            .frame(maxWidth: .infinity)
    }
}

/// Where a file or folder can be opened.
enum OpenIn {
    /// Whether opening a file would start something instead of showing it. An agent can have made it, and macOS only asks
    /// about files that came from somewhere else: these are shown in the Finder, never opened with a click in Lanes.
    static func starts(_ url: URL) -> Bool {
        let real = url.resolvingSymlinksInPath(), kinds: Set = ["app", "command", "tool", "terminal", "fileloc", "inetloc", "jar", "workflow", "action", "pkg", "mpkg", "prefpane", "saver", "mobileconfig", "webloc", "url", "term"]
        var isFolder: ObjCBool = false
        return kinds.contains(url.pathExtension.lowercased()) || kinds.contains(real.pathExtension.lowercased())
            || (FileManager.default.fileExists(atPath: real.path, isDirectory: &isFolder) && !isFolder.boolValue && FileManager.default.isExecutableFile(atPath: real.path))
    }

    /// Shows a folder in the Finder. One that macOS takes for a single thing, as it does an app, would be opened by that,
    /// and an app would start: that one is only pointed at.
    static func finder(_ folder: URL) {
        if isPackage(folder) { NSWorkspace.shared.activateFileViewerSelecting([folder]) } else { NSWorkspace.shared.open(folder) }
    }

    static func isPackage(_ folder: URL) -> Bool { NSWorkspace.shared.isFilePackage(atPath: ProjectKey.realPath(folder).path) }

    static func defaultApp(for url: URL) -> String? {
        NSWorkspace.shared.urlForApplication(toOpen: url).map { $0.deletingPathExtension().lastPathComponent }
    }

    struct Editor: Identifiable { let id: String; let name: String; let app: URL }

    /// The code editors on this Mac.
    static func editors() -> [Editor] {
        [("com.microsoft.VSCode", "VS Code"), ("com.todesktop.230313mzl4w4u92", "Cursor"), ("dev.zed.Zed", "Zed"), ("com.apple.dt.Xcode", "Xcode"),
         ("com.sublimetext.4", "Sublime Text"), ("com.jetbrains.intellij", "IntelliJ IDEA"), ("com.jetbrains.WebStorm", "WebStorm"), ("com.jetbrains.pycharm", "PyCharm"),
         ("com.google.android.studio", "Android Studio"), ("com.panic.Nova", "Nova")]
            .compactMap { id, name in NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { Editor(id: id, name: name, app: $0) } }
    }

    static func open(_ folder: URL, with app: URL) {
        NSWorkspace.shared.open([folder], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }
}
