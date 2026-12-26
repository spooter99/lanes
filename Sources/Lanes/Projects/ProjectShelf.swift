import SwiftUI
import AppKit
import LanesCore

/// What each project's chats made, and what of it the person has opened.
@MainActor
@Observable
final class ShelfDesk {
    static let shared = ShelfDesk()

    struct Thing: Identifiable, Equatable, Sendable {
        let link: ArtifactLink
        let date: Date
        let chat: UUID
        let maker: Maker
        var isNew = false
        var id: String { link.path ?? link.url?.absoluteString ?? link.title }
        /// As people say it: without the file's ending.
        var name: String { link.path == nil || link.url != nil ? link.title : (link.title as NSString).deletingPathExtension }
    }

    /// By project, the newest first, each thing once.
    private(set) var things: [UUID: [Thing]] = [:]
    /// By chat: the last thing it made.
    private(set) var latest: [UUID: Thing] = [:]
    @ObservationIgnored private var opened: [UUID: OpenedThings] = [:]
    private static let most = 40

    /// Looks at a project's chats and at what they made, now and again until the view is gone.
    func follow(_ project: UUID, _ model: AppModel) async {
        while !Task.isCancelled {
            if NSApp.isSeen { await look(project, model) }
            try? await Task.sleep(nanoseconds: 1_600_000_000)
        }
    }

    func look(_ id: UUID, _ model: AppModel) async {
        guard let project = model.project(id) else { (things[id], opened[id]) = (nil, nil); return }
        // The project's own conversation makes things too.
        let chats = model.chats(in: project) + (model.conversation(of: project).flatMap(model.record).map { [$0] } ?? [])
        await ProjectDesk.shared.glances.look(chats, model)
        let made = chats.flatMap { chat in (ProjectDesk.shared.glances[chat.id]?.made ?? []).map { (made: $0, chat: chat.id, maker: chat.maker, usual: model.lastActive(chat)) } }
        let file = model.place(of: id).opened, before = opened[id]
        let (found, book) = await Task.detached(priority: .utility) { () -> ([Thing], OpenedThings) in
            let book = before ?? OpenedThings.load(file)
            return (made.compactMap { one -> Thing? in
                guard let path = one.made.link.path else { return one.made.link.url == nil ? nil : Thing(link: one.made.link, date: one.made.date ?? one.usual, chat: one.chat, maker: one.maker) }
                let real = EntryLinker.canonicalPath(URL(fileURLWithPath: CopyFolder.found(path)))
                var info = stat()
                guard stat(real, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
                // Changed since, by whoever: it's as new as the file is.
                let changed = Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec))
                return Thing(link: ArtifactLink(title: one.made.link.title, path: real, url: one.made.link.url), date: max(changed, one.made.date ?? .distantPast), chat: one.chat, maker: one.maker)
            }.sorted { $0.date > $1.date }, book)
        }.value
        guard !Task.isCancelled else { return }
        let now = opened[id] ?? book
        opened[id] = now
        var seen = Set<String>(), last: [UUID: Thing] = [:]
        for thing in found where last[thing.chat] == nil { last[thing.chat] = thing }
        let shelf = found.filter { seen.insert($0.id).inserted }.prefix(Self.most).map { thing in
            var thing = thing
            thing.isNew = now.isNew(thing.id, made: thing.date)
            return thing
        }
        if things[id] != shelf { things[id] = shelf }
        for chat in chats where latest[chat.id] != last[chat.id] { latest[chat.id] = last[chat.id] }
    }

    /// The person has it open: it's no news any more.
    func open(_ link: ArtifactLink, in project: UUID, _ model: AppModel) {
        guard let id = link.path.map({ EntryLinker.canonicalPath(URL(fileURLWithPath: $0)) }) ?? link.url?.absoluteString else { return }
        let file = model.place(of: project).opened
        var book = opened[project] ?? OpenedThings.load(file)
        book.open(id)
        opened[project] = book
        if let index = things[project]?.firstIndex(where: { $0.id == id && $0.isNew }) { things[project]?[index].isNew = false }
        // Written a moment later: opening doesn't wait for the disk.
        Task.detached(priority: .utility) { try? book.save(file) }
    }
}

extension AppModel {
    /// The project a panel belongs to: its own conversation's, a chat's of it, or its page's.
    func projectAround(_ id: UUID) -> UUID? { project(id)?.id ?? record(id)?.project }

    /// Opens something a project's chat made, beside its conversation; a page that's only on claude.ai opens there.
    func open(_ thing: ShelfDesk.Thing, in host: ChatStore, of project: UUID) {
        if thing.link.path == nil, let url = thing.link.url {
            ShelfDesk.shared.open(thing.link, in: project, self)
            openChatLink(url, from: thing.chat)
        } else { host.panel = .file(thing.link) }
    }
}

// MARK: The strip

/// What the project's chats made, the newest first, as small cards that scroll sideways.
struct ProjectShelf: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let project: LanesProject
    let host: ChatStore
    @AppStorage("shelfFolded") private var folded = false
    @State private var scroll: NSScrollView?
    @State private var more = ScrollEnds()
    @State private var width: CGFloat = 0

    var body: some View {
        let things = ShelfDesk.shared.things[project.id] ?? []
        if !things.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                GroupTitle(title: "Made by chats", count: things.count, folded: folded) { withAnimation(.easeOut(duration: 0.15)) { folded.toggle() } }
                if !folded {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(things) { thing in
                                ThingCard(thing: thing, color: project.color, by: model.record(thing.chat).map { _ in model.title(of: thing.chat) }, isOpen: host.panel == .file(thing.link)) { model.open(thing, in: host, of: project.id) }
                            }
                        }
                        .padding(.horizontal, 8).padding(.vertical, 2)
                        .background { ScrollFinder { scroll = $0 }.frame(width: 0, height: 0) }
                        .onGeometryChange(for: ScrollEnds.self) { [width] in ScrollEnds($0.frame(in: .named("shelf")), in: width) } action: { more = $0 }
                    }
                    .coordinateSpace(.named("shelf"))
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                    .fading(more)
                    .overlay(alignment: .leading) { if more.before { arrow("chevron.left", "Newer") { go(-1) } } }
                    .overlay(alignment: .trailing) { if more.after { arrow("chevron.right", "Earlier") { go(1) } } }
                    .animation(.easeOut(duration: 0.12), value: more)
                }
            }
            .accessibilityElement(children: .contain).accessibilityLabel("Made by chats")
        }
    }

    private func arrow(_ symbol: String, _ name: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Image(systemName: symbol) }.buttonStyle(ShelfArrowStyle()).help(name).accessibilityLabel(name)
    }

    /// AppKit moves it: nothing is laid out again on the way.
    private func go(_ way: CGFloat) {
        guard let scroll, let whole = scroll.documentView?.frame.width else { return }
        let clip = scroll.contentView, step = max(ThingCard.width + 8, clip.bounds.width - ThingCard.width)
        let to = NSPoint(x: min(max(0, clip.bounds.minX + way * step), max(0, whole - clip.bounds.width)), y: clip.bounds.minY)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = reduceMotion ? 0 : 0.28
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            clip.animator().setBoundsOrigin(to)
        } completionHandler: { scroll.reflectScrolledClipView(clip) }
    }
}

private struct ShelfArrowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Styled(configuration: configuration) }
    private struct Styled: View {
        let configuration: Configuration
        @State private var hovering = false
        var body: some View {
            configuration.label.font(.system(size: 11, weight: .semibold)).foregroundStyle(hovering ? AnyShapeStyle(Theme.ink) : AnyShapeStyle(Theme.inkSecondary))
                .frame(width: 24, height: 24).background(Theme.canvasSolid, in: Circle()).overlay(Circle().strokeBorder(Theme.line, lineWidth: 1))
                .opacity(configuration.isPressed ? 0.7 : 1)
                .padding(.horizontal, 2).frame(maxHeight: .infinity).contentShape(Rectangle()).onHover { hovering = $0 }
        }
    }
}

/// One thing on the shelf: what it looks like, its name and its age.
private struct ThingCard: View {
    @Environment(AppModel.self) private var model
    static let width: CGFloat = 148
    let thing: ShelfDesk.Thing
    let color: AccountColor
    /// The chat that made it.
    let by: String?
    let isOpen: Bool
    let open: () -> Void
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous), kind = FileKind(thing.link)
        VStack(spacing: 0) {
            ThingPreview(thing: thing, color: color, size: CGSize(width: Self.width, height: 82))
                .overlay(alignment: .topLeading) { if thing.isNew { NewTag(color: color).padding(6) } }
            HStack(spacing: 6) {
                Text(Redaction.text(thing.name)).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
                Text(ShortAge.words(thing.date)).foregroundStyle(Theme.inkTertiary).monospacedDigit().fixedSize()
            }
            .font(.system(size: 12)).padding(.horizontal, 9).frame(height: 30)
        }
        .frame(width: Self.width)
        .background(hovering || isOpen ? AnyShapeStyle(Theme.selected) : AnyShapeStyle(Theme.hover))
        .clipShape(shape)
        .overlay(shape.strokeBorder(isOpen ? AnyShapeStyle(ProjectInk(color)) : AnyShapeStyle(Theme.line), lineWidth: 1))
        .contentShape(shape).onHover { hovering = $0 }
        .opensOnClick(open)
        .onDrag { thing.link.path.flatMap { NSItemProvider(contentsOf: URL(fileURLWithPath: $0)) } ?? NSItemProvider() }
        .contextMenu { ThingMenu(thing: thing, open: open) }
        .help([Redaction.text(thing.link.title), by.map { "By “\($0)”, with \(thing.maker.name)" }, ConversationDate.full(for: thing.date)].compactMap { $0 }.joined(separator: "\n"))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(thing.isNew ? "New: " : "")\(thing.name)").accessibilityValue("\(thing.link.path == nil ? "On claude.ai" : kind.name), \(ConversationDate.label(for: thing.date))").accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, open)
    }
}

private struct ThingMenu: View {
    @Environment(AppModel.self) private var model
    let thing: ShelfDesk.Thing
    let open: () -> Void

    var body: some View {
        if thing.link.path != nil { Button("Open Here", action: open) }
        if let page = thing.link.url { Button("Open on claude.ai") { model.openChatLink(page, from: thing.chat) } }
        if model.record(thing.chat) != nil { Button("Show the Chat That Made It") { model.openInPlace(thing.chat) } }
        if let path = thing.link.path { Divider(); FileActions(url: URL(fileURLWithPath: path)) }
    }
}

/// "New", in the project's colour.
private struct NewTag: View {
    let color: AccountColor
    var body: some View {
        Text("New").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.canvasSolid)
            .padding(.horizontal, 6).padding(.vertical, 2).background(ProjectFill(color), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}

/// A chat's latest thing, small, under its row.
struct LatestThing: View {
    @Environment(AppModel.self) private var model
    static let size = CGSize(width: 88, height: 62)
    let thing: ShelfDesk.Thing
    let project: LanesProject
    let host: ChatStore
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous), isOpen = host.panel == .file(thing.link)
        Button { model.open(thing, in: host, of: project.id) } label: {
            ThingPreview(thing: thing, color: project.color, size: Self.size, plain: true)
                .clipShape(shape).overlay(shape.strokeBorder(isOpen ? AnyShapeStyle(ProjectInk(project.color)) : hovering ? AnyShapeStyle(Theme.inkTertiary) : AnyShapeStyle(Theme.line), lineWidth: 1))
                .contentShape(shape)
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
        .contextMenu { ThingMenu(thing: thing) { model.open(thing, in: host, of: project.id) } }
        .help(Redaction.text(thing.link.title)).accessibilityLabel("Open \(thing.name)")
    }
}

// MARK: How a thing looks

/// A page, picture or PDF as it looks; a document as a small page with its first lines.
struct ThingPreview: View {
    let thing: ShelfDesk.Thing
    let color: AccountColor
    let size: CGSize
    /// Without the desk it lies on.
    var plain = false
    @State private var picture: NSImage?
    @State private var words: MiniPage.Words?

    var body: some View {
        let kind = FileKind(thing.link)
        ZStack(alignment: .top) {
            Rectangle().fill(Theme.bubble)
            if thing.isNew, !plain { Rectangle().fill(ProjectInk(color).opacity(0.2)) }
            if kind == .picture, let picture {
                Image(nsImage: picture).resizable().interpolation(.high).scaledToFill().frame(width: size.width, height: size.height)
            } else if picture != nil || words != nil {
                let edge: CGFloat = plain ? 0 : 14
                page.frame(width: size.width - edge * 2, height: size.height - (plain ? 0 : 16), alignment: .top)
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: plain ? 0 : 5, topTrailingRadius: plain ? 0 : 5, style: .continuous))
                    .shadow(color: .black.opacity(plain ? 0 : 0.22), radius: 4, y: 1)
                    .padding(.top, plain ? 0 : 16)
            } else {
                Image(systemName: thing.link.path == nil ? "globe" : kind == .document ? "doc.text" : kind.symbol).font(.system(size: 17, weight: .light)).foregroundStyle(Theme.inkTertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: size.width, height: size.height).clipped().accessibilityHidden(true)
        .task(id: "\(thing.id)|\(thing.date.timeIntervalSince1970)") {
            guard let path = thing.link.path else { return }
            if kind == .document { words = await MiniPage.read(path) } else if [.page, .picture, .pdf].contains(kind) { picture = await Pictures.small(.file(path), width: ThingCard.width, height: 90) ?? picture }
        }
    }

    @ViewBuilder private var page: some View {
        if let picture { Image(nsImage: picture).resizable().interpolation(.high).scaledToFill() } else if let words { MiniPage(words: words, small: plain) }
    }
}

/// The beginning of a document on a page too small to read, but not to know again.
private struct MiniPage: View {
    struct Words: Equatable, Sendable { var title: String, lines: [String] }
    let words: Words
    let small: Bool

    var body: some View {
        let rtl = TextDirection.isRightToLeft(words.title)
        VStack(alignment: .leading, spacing: 3) {
            Text(Redaction.text(words.title)).font(.system(size: small ? 8 : 9.5, weight: .semibold, design: .serif)).foregroundStyle(Theme.ink).lineLimit(2)
            ForEach(words.lines.indices, id: \.self) { index in
                Text(Redaction.text(words.lines[index])).font(.system(size: small ? 5 : 5.5)).foregroundStyle(Theme.inkSecondary).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .multilineTextAlignment(.leading).padding(.horizontal, small ? 8 : 9).padding(.top, small ? 8 : 9)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
        .background(Theme.canvasSolid)
    }

    static func read(_ path: String) async -> Words? {
        await Task.detached(priority: .utility) { () -> Words? in
            guard let file = FileHandle(forReadingAtPath: path) else { return nil }
            defer { try? file.close() }
            guard let data = try? file.read(upToCount: 3_000), !data.isEmpty else { return nil }
            // Its last letter can be cut in two.
            let lines = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).lazy.compactMap { ChatGlance.line(String($0)) }.prefix(9)
            return lines.first.map { Words(title: $0, lines: Array(lines.dropFirst())) }
        }.value
    }
}

/// Something a project's chats made isn't new once it has been in view, wherever it was opened.
struct CountsAsOpened: ViewModifier {
    @Environment(AppModel.self) private var model
    let link: ArtifactLink
    let chat: UUID
    let shown: Bool

    func body(content: Content) -> some View {
        let project = model.projectAround(chat)
        // Written again while it's open, it has been seen too.
        let isNew = project.flatMap { ShelfDesk.shared.things[$0]?.first { $0.link.path == link.path && $0.link.path != nil }?.isNew } ?? false
        content.onChange(of: "\(shown) \(isNew)", initial: true) { if shown, let project { ShelfDesk.shared.open(link, in: project, model) } }
    }
}
