import SwiftUI
import AppKit
import LanesCore

/// Files Claude sent, where it sent them: a picture as itself, anything else on a card. A click opens
/// one beside the chat, and each can be dragged out to another app.
struct SentFiles: View {
    let call: ToolCall
    let chat: ChatStore

    var body: some View {
        let pictures = call.files.filter { ArtifactLink.isPicture($0.path) }, others = call.files.filter { !ArtifactLink.isPicture($0.path) }
        VStack(alignment: .leading, spacing: 8) {
            if pictures.count == 1 { SentPicture(file: pictures[0], most: CGSize(width: 460, height: 320), chat: chat) }
            else if !pictures.isEmpty {
                FlowRow(spacing: 8) { ForEach(pictures, id: \.path) { SentPicture(file: $0, most: CGSize(width: 226, height: 160), chat: chat) } }
            }
            ForEach(others, id: \.path) { file in
                ArtifactCard(link: ArtifactLink(title: (file.path as NSString).lastPathComponent, path: file.path), chat: chat, bytes: file.bytes)
            }
            if !call.detail.isEmpty {
                Text(Redaction.text(call.detail)).font(.system(size: 13)).foregroundStyle(Theme.inkSecondary).lineSpacing(3).textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A picture Claude sent, in its own shape.
private struct SentPicture: View {
    let file: SentFile
    let most: CGSize
    let chat: ChatStore
    @State private var picture: NSImage?
    @State private var missing = false

    var body: some View {
        let link = ArtifactLink(title: (file.path as NSString).lastPathComponent, path: file.path)
        if missing { ArtifactCard(link: link, chat: chat, bytes: file.bytes) } else {
            Shot(picture: picture, most: most, label: link.title, isOpen: chat.panel == .file(link)) { chat.panel = chat.panel == .file(link) ? nil : .file(link) }
                .fileActions(file.path)
                .task(id: file.path) {
                    picture = await Pictures.small(.file(file.path), width: most.width / 2, height: most.height / 2)
                    missing = picture == nil
                }
        }
    }
}

/// What Claude looked at, or took, small at the end of the step's line. A click opens one beside the chat.
struct SeenThumbs: View {
    let calls: [ToolCall]
    let chat: ChatStore
    private static let most = 5

    var body: some View {
        HStack(spacing: 5) {
            if calls.count > Self.most { Text("+\(calls.count - Self.most)").font(.system(size: 11.5)).monospacedDigit().foregroundStyle(Theme.inkTertiary).help("\(calls.count) pictures") }
            // The latest ones, in order.
            ForEach(calls.suffix(Self.most), id: \.toolId) { SeenThumb(call: $0, chat: chat) }
        }
        .fixedSize()
    }
}

private struct SeenThumb: View {
    let call: ToolCall
    let chat: ChatStore
    @State private var picture: NSImage?
    @State private var hovering = false

    var body: some View {
        let edge = RoundedRectangle(cornerRadius: 4, style: .continuous)
        ZStack {
            Rectangle().fill(Theme.bubble)
            if let picture { Image(nsImage: picture).resizable().interpolation(.high).scaledToFill() }
        }
        .frame(width: 44, height: 24).clipShape(edge)
        .overlay(edge.strokeBorder(hovering ? AnyShapeStyle(Theme.inkTertiary) : AnyShapeStyle(Theme.line), lineWidth: 1))
        .contentShape(Rectangle()).onHover { hovering = $0 }
        .opensOnClick { call.showSeen(in: chat) }
        .help(call.path.map { "\(($0 as NSString).lastPathComponent). Click to see it." } ?? "Click to see it.")
        .accessibilityLabel("Picture" + (call.path.map { ", " + ($0 as NSString).lastPathComponent } ?? ""))
        .task(id: call.toolId) { if let data = call.picture { picture = await Pictures.small(.data(data, key: "seen-" + call.toolId), width: 44, height: 24) } }
    }
}

struct SeenPictureTile: View {
    let call: ToolCall
    let most: CGSize
    let chat: ChatStore
    @State private var picture: NSImage?

    var body: some View {
        let name = call.path.map { ($0 as NSString).lastPathComponent } ?? "Picture"
        Shot(picture: picture, most: most, label: name, isOpen: false) { call.showSeen(in: chat) }
            .task(id: call.toolId) {
                if let data = call.picture { picture = await Pictures.small(.data(data, key: "seen-" + call.toolId), width: most.width / 2, height: most.height / 2) }
            }
    }
}

extension ToolCall {
    /// Opens what it saw beside the chat: the file itself while it's still the one Claude saw, else the picture as it was.
    @MainActor func showSeen(in chat: ChatStore) {
        if let path, let changed = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date, let began, changed <= began.addingTimeInterval(2) {
            chat.panel = .file(ArtifactLink(title: (path as NSString).lastPathComponent, path: path))
        } else if let picture, let file = MessagePicture.file(picture, name: "seen-" + toolId) {
            chat.panel = .file(ArtifactLink(title: path.map { ($0 as NSString).lastPathComponent } ?? "Picture", path: file.path))
        }
    }
}

/// A picture in the chat, in its own shape and no larger than it's given. Its room is there before it is.
private struct Shot: View {
    let picture: NSImage?
    let most: CGSize
    let label: String
    let isOpen: Bool
    let open: () -> Void
    @State private var hovering = false

    var body: some View {
        let size = shape
        let edge = RoundedRectangle(cornerRadius: 10, style: .continuous)
        ZStack {
            Rectangle().fill(Theme.bubble)
            if let picture { Image(nsImage: picture).resizable().interpolation(.high).scaledToFill() }
        }
        .frame(width: size.width, height: size.height).clipShape(edge)
        .overlay(edge.strokeBorder(hovering || isOpen ? AnyShapeStyle(Theme.inkTertiary) : AnyShapeStyle(Theme.line), lineWidth: 1))
        .overlay(alignment: .topTrailing) {
            Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.ink)
                .frame(width: 24, height: 24).background(Theme.surface.opacity(0.92), in: RoundedRectangle(cornerRadius: 6, style: .continuous)).padding(6).opacity(hovering ? 1 : 0)
        }
        .contentShape(Rectangle()).onHover { hovering = $0 }
        .opensOnClick(open)
        .help("\(label). Click to see it beside the chat.").accessibilityLabel("Picture, \(label)")
    }

    private var shape: CGSize {
        guard let picture, picture.size.width > 0, picture.size.height > 0 else { return CGSize(width: most.width * 0.7, height: most.height * 0.7) }
        let scale = min(most.width / picture.size.width, most.height / picture.size.height)
        // A very wide or tall one still leaves something to click.
        return CGSize(width: max(56, picture.size.width * scale), height: max(40, picture.size.height * scale))
    }
}

extension View {
    /// A click, Return or VoiceOver opens it. Not a `Button`: that keeps the mouse to itself, and what
    /// can also be dragged away wouldn't start to move.
    func opensOnClick(_ open: @escaping () -> Void) -> some View {
        onTapGesture(perform: open)
            .focusable(interactions: .activate).focusEffectDisabled(false)
            .onKeyPress(keys: [.return, .space]) { _ in open(); return .handled }
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton).accessibilityAction { open() }
    }

    /// A file in the chat is a real one: drag it into another app, copy it, or find it.
    func fileActions(_ path: String) -> some View {
        let url = URL(fileURLWithPath: path)
        return onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
            .contextMenu { FileActions(url: url) }
    }
}

struct FileActions: View {
    let url: URL

    var body: some View {
        if !OpenIn.starts(url) { Button("Open in \(OpenIn.defaultApp(for: url) ?? "Its Usual App")") { NSWorkspace.shared.open(url) } }
        Button("Copy File") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects([url as NSURL])
        }
        Button("Copy Path") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(url.path, forType: .string)
        }
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }
}
