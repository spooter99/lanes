import SwiftUI
import AppKit
import LanesCore

/// What belongs to a conversation, beside it: Remote Control, what was made here, the files that went back and
/// forth, and what changed. (A project's conversation has its Overview there instead.)
struct InsidePane: View {
    @Environment(AppModel.self) private var model
    let content: PanelContent
    let chat: ChatStore
    let shown: Bool
    @State private var inside: Inside?
    @State private var allMade = false

    /// Read off the main thread, whenever the conversation has gone on.
    struct Inside: Equatable, Sendable {
        var made: [ShelfDesk.Thing] = []
        var files: [PassedFile] = []
        /// How big each file is.
        var sizes: [String: Int] = [:]
    }
    private static let few = 6

    var body: some View {
        let id = chat.id, record = model.record(id), maker = record?.maker ?? .claude
        VStack(spacing: 0) {
            PaneBar(chat: chat, content: content) { EmptyView() } actions: { EmptyView() }
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    if record?.kind == .claude, maker == .claude { RemoteCard(id: id) }
                    made
                    files(maker)
                    if !chat.changes.isEmpty { changes }
                }
                .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 28).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .task(id: "\(shown)|\(chat.entries.count)|\(chat.entries.last?.id ?? "")") {
            guard shown else { return }
            let items = chat.entries.flatMap(\.items)
            let found = await Task.detached(priority: .utility) { Self.look(items, id, maker) }.value
            if !Task.isCancelled, inside != found { inside = found }
        }
    }

    nonisolated private static func look(_ items: [ChatItem], _ id: UUID, _ maker: Maker) -> Inside {
        func file(_ path: String) -> (size: Int, changed: Date)? {
            var info = stat()
            guard stat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
            return (Int(info.st_size), Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec)))
        }
        var out = Inside()
        for thing in MadeThing.all(in: items) {
            if let path = thing.link.path.map(CopyFolder.found) {
                // Gone since: a page that was published too is still on claude.ai.
                guard let now = file(path) else {
                    if thing.link.url != nil { out.made.append(.init(link: ArtifactLink(title: thing.link.title, url: thing.link.url), date: thing.date ?? .distantPast, chat: id, maker: maker)) }
                    continue
                }
                out.made.append(.init(link: ArtifactLink(title: thing.link.title, path: path, url: thing.link.url), date: max(now.changed, thing.date ?? .distantPast), chat: id, maker: maker))
            } else { out.made.append(.init(link: thing.link, date: thing.date ?? .distantPast, chat: id, maker: maker)) }
        }
        for one in PassedFile.all(in: items) { if let now = file(one.path) { out.files.append(one); out.sizes[one.path] = now.size } }
        return out
    }

    // MARK: Made here

    private var made: some View {
        let all = inside?.made ?? [], some = allMade ? all : Array(all.prefix(Self.few))
        return InsideSection(title: "Artifacts", count: all.count) {
            if all.isEmpty {
                InsideNothing(words: inside == nil ? " " : "Pages, documents and pictures made in this chat show here.")
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140, maximum: 220), spacing: 10)], alignment: .leading, spacing: 10) {
                    ForEach(some) { thing in MadeCard(thing: thing, isOpen: chat.panel == .file(thing.link)) { open(thing) } }
                }
                if all.count > some.count { Button("Show \(all.count - some.count) more") { allMade = true }.buttonStyle(QuietLinkStyle()).padding(.top, 2) }
            }
        }
    }

    private func open(_ thing: ShelfDesk.Thing) {
        if thing.link.path == nil, let url = thing.link.url { model.openChatLink(url, from: chat.id) } else { chat.panel = .file(thing.link) }
    }

    // MARK: Files

    @ViewBuilder private func files(_ maker: Maker) -> some View {
        let all = inside?.files ?? [], sent = all.filter { !$0.fromPerson }, given = all.filter(\.fromPerson)
        InsideSection(title: "Files", count: all.count) {
            if all.isEmpty {
                InsideNothing(words: inside == nil ? " " : "Files \(maker.name) sends you, and those you add to a message, show here.")
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    if !sent.isEmpty { rows("From \(maker.name)", sent) }
                    if !given.isEmpty { rows("From you", given) }
                }
            }
        }
    }

    private func rows(_ title: String, _ files: [PassedFile]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 12)).foregroundStyle(Theme.inkTertiary).padding(.bottom, 2)
            ForEach(files.prefix(40)) { file in
                InsideFile(file: file, size: inside?.sizes[file.path]) { chat.panel = .file(ArtifactLink(title: file.name, path: file.path)) }
            }
        }
    }

    // MARK: Changes

    private var changes: some View {
        let added = chat.changes.reduce(0) { $0 + $1.added }, removed = chat.changes.reduce(0) { $0 + $1.removed }
        return InsideSection(title: "Changes", count: chat.changes.count) {
            Button { chat.panel = .changes(nil) } label: {
                HStack(spacing: 8) {
                    Text(chat.changes.count == 1 ? "1 file changed" : "\(chat.changes.count) files changed").foregroundStyle(Theme.ink)
                    LineCounts(added: added, removed: removed)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .medium)).foregroundStyle(Theme.inkTertiary)
                }
                .font(.system(size: 13))
            }
            .buttonStyle(InsideRowStyle()).help("Open the changes, line by line")
        }
    }
}

private struct InsideSection<Content: View>: View {
    let title: String
    let count: Int
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.ink)
                if count > 0 { Text("\(count)").font(.system(size: 12)).monospacedDigit().foregroundStyle(Theme.inkTertiary) }
            }
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct InsideNothing: View {
    let words: String
    var body: some View { Text(words).font(.system(size: 12.5)).foregroundStyle(Theme.inkTertiary).lineLimit(3) }
}

/// Something made here: how it looks, its name and its age. It can be dragged into another app.
private struct MadeCard: View {
    let thing: ShelfDesk.Thing
    let isOpen: Bool
    let open: () -> Void
    @State private var hovering = false
    @State private var width: CGFloat = 150

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        VStack(spacing: 0) {
            ThingPreview(thing: thing, color: .graphite, size: CGSize(width: width, height: 86))
            HStack(spacing: 6) {
                Text(Redaction.text(thing.name)).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                Text(ShortAge.words(thing.date)).foregroundStyle(Theme.inkTertiary).monospacedDigit().fixedSize()
            }
            .font(.system(size: 12)).padding(.horizontal, 9).frame(height: 30)
        }
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width.rounded() } action: { if $0 > 0 { width = $0 } }
        .background(hovering || isOpen ? AnyShapeStyle(Theme.selected) : AnyShapeStyle(Theme.hover))
        .clipShape(shape).overlay(shape.strokeBorder(isOpen ? AnyShapeStyle(Theme.inkTertiary) : AnyShapeStyle(Theme.line), lineWidth: 1))
        .contentShape(shape).onHover { hovering = $0 }
        .opensOnClick(open)
        .onDrag { thing.link.path.flatMap { NSItemProvider(contentsOf: URL(fileURLWithPath: $0)) } ?? NSItemProvider() }
        .contextMenu { if let path = thing.link.path { Button("Open Here", action: open); Divider(); FileActions(url: URL(fileURLWithPath: path)) } }
        .help(thing.link.path == nil ? "\(Redaction.text(thing.link.title)), on claude.ai" : "\(Redaction.text(thing.link.title))\n\(ConversationDate.full(for: thing.date))")
        .accessibilityElement(children: .ignore).accessibilityLabel("Open \(thing.name)").accessibilityAddTraits(.isButton).accessibilityAction(.default, open)
    }
}

/// One file: a click opens it beside the chat, and it can be dragged out.
private struct InsideFile: View {
    let file: PassedFile
    let size: Int?
    let open: () -> Void

    var body: some View {
        let url = URL(fileURLWithPath: file.path)
        HStack(spacing: 9) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: file.path)).resizable().frame(width: 18, height: 18).accessibilityHidden(true)
            Text(Redaction.text(file.name)).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 8)
            if let size { Text(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)).foregroundStyle(Theme.inkTertiary) }
            if let date = file.date { Text(ShortAge.words(date)).foregroundStyle(Theme.inkTertiary).monospacedDigit().frame(minWidth: 26, alignment: .trailing) }
        }
        .font(.system(size: 12.5)).padding(.horizontal, 8).frame(height: 32)
        .modifier(HoverFill())
        .padding(.horizontal, -8)
        .opensOnClick(open)
        .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
        .contextMenu { Button("Open Here", action: open); Divider(); FileActions(url: url) }
        .help(file.path)
        .accessibilityElement(children: .ignore).accessibilityLabel("Open \(file.name)").accessibilityAddTraits(.isButton).accessibilityAction(.default, open)
    }
}

private struct HoverFill: ViewModifier {
    @State private var hovering = false
    func body(content: Content) -> some View {
        content.background(hovering ? AnyShapeStyle(Theme.hover) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
            .contentShape(Rectangle()).onHover { hovering = $0 }
    }
}

private struct InsideRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.padding(.horizontal, 12).frame(height: 38).frame(maxWidth: .infinity)
            .background(configuration.isPressed ? AnyShapeStyle(Theme.selected) : AnyShapeStyle(Theme.bubble), in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
            .contentShape(Rectangle())
    }
}

extension ChatStore {
    /// Opens or closes what's in this chat.
    func toggleInside() { if panel == .inside { closePanel() } else { panel = .inside } }
}

extension AppModel {
    /// For the menu and its shortcut: the conversation that's in front, when it shows as a chat. A project's shows its Overview.
    func toggleInside() {
        guard let id = focusedSession, showsChat(id), record(id)?.kind == .claude else { return }
        chat(id).toggleInside()
    }
}

extension ChatEntry {
    /// What it's made of.
    var items: [ChatItem] {
        switch self {
        case .message(let item): [item]
        case .steps(_, let items): items
        case .artifact: []
        }
    }
}
