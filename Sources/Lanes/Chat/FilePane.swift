import SwiftUI
import AppKit
import PDFKit
import QuickLookUI
import WebKit
import LanesCore

/// A file Claude made or used: the finished thing, or its code. It follows the file as Claude changes it.
struct FilePane: View {
    @Environment(AppModel.self) private var model
    let link: ArtifactLink
    let content: PanelContent
    let chat: ChatStore
    let shown: Bool
    @State private var showCode = false
    @State private var modified: Date?
    @State private var state = FileState.looking
    @State private var text = ""
    @State private var reloads = 0

    private enum FileState { case looking, there, folder, missing }

    var body: some View {
        let kind = FileKind(link)
        let url = link.path.map { URL(fileURLWithPath: CopyFolder.found($0)) }
        VStack(spacing: 0) {
            PaneBar(chat: chat, content: content) {
                if kind == .picture, let url, let size = PictureSize.of(url, modified) {
                    Text(size).font(.system(size: 12)).monospacedDigit().foregroundStyle(Theme.inkTertiary).lineLimit(1)
                }
            } actions: {
                if state == .there { actions(kind) }
                menu(url)
            }
            switch state {
            case .looking:
                if url == nil {
                    PaneMessage(title: link.title, detail: "This page is on claude.ai.") {
                        if let page = link.url { Button("Open on claude.ai") { model.openChatLink(page, from: chat.id) } }
                    }
                } else {
                    Color.clear
                }
            case .missing:
                PaneMessage(title: "This file isn't there any more", detail: "It was moved, renamed or deleted since it was used here.") {}
            case .folder:
                PaneMessage(icon: url.map { NSWorkspace.shared.icon(forFile: $0.path) }, title: link.title, detail: "This is a folder.") {
                    if let url { Button("Show in Finder") { OpenIn.finder(url) } }
                }
            case .there: if let url { viewer(kind, url) }
            }
        }
        .task(id: shown) {
            // Follows the file while it's in view: Claude often writes it several times.
            while shown, let url, !Task.isCancelled {
                await look(at: url, kind)
                try? await Task.sleep(nanoseconds: 800_000_000)
            }
        }
    }

    @ViewBuilder private func actions(_ kind: FileKind) -> some View {
        if kind.hasPreview {
            QuietSwitch(choices: [(false, "Preview"), (true, "Code")], selection: $showCode).padding(.trailing, 4)
        }
        if kind == .page, !showCode {
            Button { reloads += 1 } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(PaneButtonStyle()).help("Load the page again").accessibilityLabel("Reload")
        }
    }

    private func menu(_ url: URL?) -> some View {
        Menu {
            if let page = link.url { Button("Open on claude.ai") { model.openChatLink(page, from: chat.id) } }
            if let url {
                if !OpenIn.starts(url) { Button(FileKind(link) == .page ? "Open in the Browser" : "Open in \(OpenIn.defaultApp(for: url) ?? "Its Usual App")") { NSWorkspace.shared.open(url) } }
                let editors = OpenIn.editors()
                if !editors.isEmpty { Menu("Open With") { ForEach(editors) { editor in Button(editor.name) { OpenIn.open(url, with: editor.app) } } } }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                Divider()
                Button("Copy Contents") { copy(text) }.disabled(text.isEmpty)
                Button("Copy Path") { copy(url.path) }
                Divider()
                Text(model.paths.displayPath(url))
            }
        } label: { Image(systemName: "ellipsis") }
            .menuStyle(.button).buttonStyle(PaneButtonStyle()).menuIndicator(.hidden).fixedSize()
            .help("Open, copy and more").accessibilityLabel("More")
    }

    @ViewBuilder private func viewer(_ kind: FileKind, _ url: URL) -> some View {
        switch kind {
        case .page where !showCode:
            WebPreview(file: url, version: modified ?? .distantPast, reloads: reloads) { model.openChatLink($0, from: chat.id) }
        case .document where !showCode: ScrollView { Article(text: text, size: 15) }
        case .table where !showCode: TableFile(text: text, separator: url.pathExtension.lowercased() == "tsv" ? "\t" : ",").equatable()
        case .picture where CGImageSourceCreateWithURL(url as CFURL, nil).map(PictureRoom.isHuge) == true:
            PaneMessage(icon: NSWorkspace.shared.icon(forFile: url.path), title: "This picture is too big to show here", detail: "Another app on this Mac can open it.") {
                Button("Open in \(OpenIn.defaultApp(for: url) ?? "Another App")") { NSWorkspace.shared.open(url) }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
        case .picture: PictureView(url: url, version: modified)
        case .pdf: PDFPreview(url: url).id(modified)
        case .other: QuickLook(url: url).id(modified)
        default:
            if text.isEmpty {
                let empty = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize == 0
                PaneMessage(icon: NSWorkspace.shared.icon(forFile: url.path), title: empty ? "This file is empty" : "Lanes can't show this kind of file",
                            detail: empty ? "What's written in it will show here." : "Another app on this Mac may know how.") {
                    if !empty, !OpenIn.starts(url) { Button("Open in \(OpenIn.defaultApp(for: url) ?? "Another App")") { NSWorkspace.shared.open(url) } }
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                }
            } else {
                CodeFile(text: Redaction.text(text), language: url.pathExtension.isEmpty ? url.lastPathComponent : url.pathExtension)
            }
        }
    }

    private func look(at url: URL, _ kind: FileKind) async {
        guard let about = try? FileManager.default.attributesOfItem(atPath: ProjectKey.realPath(url).path), let now = about[.modificationDate] as? Date else {
            state = .missing
            return
        }
        guard about[.type] as? FileAttributeType != .typeDirectory else { state = .folder; return }
        if now != modified {
            if ![.picture, .pdf, .other].contains(kind) { text = await Self.read(url) }
            modified = now
        }
        state = .there
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private static func read(_ url: URL) async -> String {
        await Task.detached {
            guard let handle = try? FileHandle(forReadingFrom: url), let data = try? handle.read(upToCount: 1_500_000) else { return "" }
            try? handle.close()
            // Not text (a program, a database): nothing to show.
            return data.prefix(4_000).contains(0) ? "" : String(decoding: data, as: UTF8.self)
        }.value
    }
}

// MARK: Pictures

/// "1200 × 800", read from the file without opening the whole picture.
private enum PictureSize {
    static func of(_ url: URL, _ version: Date?) -> String? {
        guard version != nil, let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let about = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = about[kCGImagePropertyPixelWidth] as? Int, let height = about[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return "\(width) × \(height)"
    }
}

/// A picture, fitted to the pane. Pinch to zoom; a double click switches between fitted and full size.
private struct PictureView: NSViewRepresentable {
    let url: URL
    let version: Date?

    func makeNSView(context: Context) -> Board { Board() }

    func updateNSView(_ view: Board, context: Context) {
        guard view.version != version else { return }
        view.version = version
        view.show(NSImage(contentsOf: url))
    }

    final class Board: NSScrollView {
        var version: Date?
        private let picture = Sheet()
        private var fitted = true

        override init(frame: NSRect) {
            super.init(frame: frame)
            contentView = Centred()
            contentView.drawsBackground = false
            drawsBackground = false
            hasVerticalScroller = true
            hasHorizontalScroller = true
            autohidesScrollers = true
            allowsMagnification = true
            minMagnification = 0.05
            maxMagnification = 16
            documentView = picture
            let twice = NSClickGestureRecognizer(target: self, action: #selector(toggle))
            twice.numberOfClicksRequired = 2
            addGestureRecognizer(twice)
            NotificationCenter.default.addObserver(self, selector: #selector(zoomed), name: NSScrollView.didEndLiveMagnifyNotification, object: self)
        }

        required init?(coder: NSCoder) { fatalError("not used") }

        func show(_ image: NSImage?) {
            picture.image = image
            picture.frame.size = image?.size ?? .zero
            if fitted { fit() }
        }

        override func layout() {
            super.layout()
            if fitted { fit() }
        }

        private func fit() {
            guard let size = picture.image?.size, size.width > 0, size.height > 0, frame.width > 80, frame.height > 80 else { return }
            // Never bigger than itself: a small icon stays sharp.
            let scale = min(1, (frame.width - 48) / size.width, (frame.height - 48) / size.height)
            if abs(magnification - scale) > 0.001 { magnification = scale }
        }

        @objc private func zoomed() { fitted = false }

        @objc private func toggle(_ click: NSClickGestureRecognizer) {
            fitted.toggle()
            if fitted { fit() } else { setMagnification(magnification < 1 ? 1 : 2, centeredAt: click.location(in: picture)) }
        }
    }

    /// Keeps a picture smaller than the pane in its middle.
    private final class Centred: NSClipView {
        override func constrainBoundsRect(_ proposed: NSRect) -> NSRect {
            var rect = super.constrainBoundsRect(proposed)
            guard let page = documentView?.frame else { return rect }
            if rect.width > page.width { rect.origin.x = (page.width - rect.width) / 2 }
            if rect.height > page.height { rect.origin.y = (page.height - rect.height) / 2 }
            return rect
        }
    }

    /// The picture, over small squares where it's see-through.
    private final class Sheet: NSView {
        var image: NSImage? {
            didSet {
                seeThrough = image?.representations.contains { $0.hasAlpha } ?? false
                needsDisplay = true
                setAccessibilityLabel("Picture")
            }
        }
        private var seeThrough = false

        override func draw(_ dirtyRect: NSRect) {
            let dirty = dirtyRect.intersection(bounds)
            guard !dirty.isEmpty else { return }
            if seeThrough {
                let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                NSColor(hex: dark ? 0x262624 : 0xFFFFFF).setFill()
                dirty.fill()
                NSColor(hex: dark ? 0x31312E : 0xECEAE4).setFill()
                let side: CGFloat = 8
                for row in Int(dirty.minY / side)...Int(dirty.maxY / side) {
                    for column in Int(dirty.minX / side)...Int(dirty.maxX / side) where (row + column).isMultiple(of: 2) {
                        NSRect(x: CGFloat(column) * side, y: CGFloat(row) * side, width: side, height: side).intersection(bounds).fill()
                    }
                }
            }
            image?.draw(in: bounds)
        }
    }
}

// MARK: PDF, and what macOS shows by itself

private struct PDFPreview: NSViewRepresentable {
    let url: URL
    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displaysPageBreaks = true
        view.pageBreakMargins = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        view.document = PDFDocument(url: url)
        return view
    }
    func updateNSView(_ view: PDFView, context: Context) { view.backgroundColor = NSColor(Theme.surface.resolve(in: context.environment)) }
}

/// Documents, films, sound and fonts, as Quick Look shows them.
private struct QuickLook: NSViewRepresentable {
    let url: URL
    func makeNSView(context: Context) -> QLPreviewView {
        let view = QLPreviewView(frame: .zero, style: .normal) ?? QLPreviewView()
        view.autostarts = false
        view.previewItem = url as NSURL
        return view
    }
    func updateNSView(_ view: QLPreviewView, context: Context) {}
    static func dismantleNSView(_ view: QLPreviewView, coordinator: ()) { view.close() }
}

// MARK: Tables

/// A CSV as a table: its first row stays in view, and columns of numbers line up on the right.
private struct TableFile: View, Equatable {
    let text: String
    let separator: Character
    private static let most = 5_000

    var body: some View {
        let rows = DelimitedText.rows(text, separator: separator)
        let shape = Shape(rows)
        ScrollView(.horizontal) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: .sectionHeaders) {
                    Section {
                        ForEach(1..<max(1, min(rows.count, Self.most)), id: \.self) { line(rows[$0], shape, heading: false) }
                        if rows.count > Self.most {
                            Text("The first \(Self.most.formatted()) of \(rows.count.formatted()) rows").font(.system(size: 12)).foregroundStyle(Theme.inkTertiary).padding(14)
                        }
                    } header: {
                        if let first = rows.first { line(first, shape, heading: true).background(Theme.surface) }
                    }
                }
                .padding(.bottom, 16)
            }
            .frame(width: shape.width)
        }
        .textSelection(.enabled)
    }

    private func line(_ cells: [String], _ shape: Shape, heading: Bool) -> some View {
        HStack(spacing: 0) {
            ForEach(shape.columns.indices, id: \.self) { index in
                let column = shape.columns[index]
                Text(index < cells.count ? Redaction.text(cells[index]) : "").font(.system(size: 12.5, weight: heading ? .semibold : .regular))
                    .monospacedDigit().foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.tail)
                    .padding(.horizontal, 12)
                    .frame(width: column.width, height: 30, alignment: column.numbers ? .trailing : .leading)
            }
        }
        .padding(.leading, 4)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
    }

    /// How wide each column is, from what's in it.
    private struct Shape {
        var columns: [(width: CGFloat, numbers: Bool)] = []
        var width: CGFloat { columns.reduce(8) { $0 + $1.width } }

        init(_ rows: [[String]]) {
            let sample = rows.prefix(200)
            for index in 0..<min(60, sample.map(\.count).max() ?? 0) {
                let cells = sample.compactMap { index < $0.count ? $0[index] : nil }
                let longest = cells.map(\.count).max() ?? 0
                let filled = cells.dropFirst().filter { !$0.isEmpty }
                let numbers = !filled.isEmpty && filled.allSatisfy { cell in
                    cell.contains(where: \.isNumber) && cell.allSatisfy { $0.isNumber || ".,-+%$€£() ".contains($0) }
                }
                columns.append((min(320, max(64, CGFloat(longest) * 7.6 + 26)), numbers))
            }
        }
    }
}

// MARK: Web pages

/// A web page Claude made, in a browser view of its own: it keeps nothing, knows no sign-in, and
/// its links open in the account's browser.
struct WebPreview: NSViewRepresentable {
    let file: URL
    let version: Date
    var reloads = 0
    let onLink: (URL) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        view.allowsMagnification = true
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        context.coordinator.onLink = onLink
        guard context.coordinator.version != version || context.coordinator.reloads != reloads else { return }
        context.coordinator.version = version
        context.coordinator.reloads = reloads
        // One way of naming both, links followed: WebKit loads nothing, and says nothing, when the
        // file's path isn't plainly inside the folder's.
        let file = URL(fileURLWithPath: ProjectKey.realPath(file).path)
        context.coordinator.file = file
        // The page's own folder, for its pictures and styles; never the whole home folder.
        let folder = file.deletingLastPathComponent()
        let home = ProjectKey.realPath(FileManager.default.homeDirectoryForCurrentUser).path
        let wide = folder.path == "/" || home == folder.path || home.hasPrefix(folder.path + "/")
        view.loadFileURL(file, allowingReadAccessTo: wide ? file : folder)
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var version: Date?
        var reloads = 0
        var file: URL?
        var onLink: (URL) -> Void = { _ in }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let url = action.request.url else { return .cancel }
            // Frames inside the page, and moves within it, are the page's own business.
            guard action.targetFrame?.isMainFrame != false else { return .allow }
            if url.isFileURL, let file, ProjectKey.realPath(url).path == file.path { return .allow }
            if url.scheme == "about" { return .allow }
            if ["http", "https"].contains(url.scheme), action.navigationType == .linkActivated { onLink(url) }
            return .cancel
        }

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction,
                     windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let url = action.request.url, ["http", "https"].contains(url.scheme), action.navigationType == .linkActivated { onLink(url) }
            return nil
        }
    }
}
