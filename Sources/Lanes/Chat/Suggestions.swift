import SwiftUI
import AppKit
import LanesCore

/// Claude Code's commands worth a hint when a message starts with "/". Any other still works.
struct CommandHint: Identifiable, Equatable {
    let name: String
    let what: String
    /// Says nothing without words after it, so choosing it waits for them.
    var needsWords = false
    var id: String { name }

    static let all = [
        CommandHint(name: "/compact", what: "Sum up the conversation to make room"),
        CommandHint(name: "/clear", what: "Start over with an empty conversation"),
        CommandHint(name: "/plan", what: "Have Claude plan before it changes anything"),
        CommandHint(name: "/rewind", what: "Go back to an earlier point"),
        CommandHint(name: "/model", what: "Choose the model"),
        CommandHint(name: "/effort", what: "How hard Claude thinks"),
        CommandHint(name: "/code-review", what: "Look over the changes for bugs"),
        CommandHint(name: "/simplify", what: "Tidy the code that changed"),
        CommandHint(name: "/security-review", what: "Look for security problems in this branch"),
        CommandHint(name: "/goal", what: "Keep working until something is true", needsWords: true),
        CommandHint(name: "/loop", what: "Do something again and again", needsWords: true),
        CommandHint(name: "/btw", what: "Ask something on the side", needsWords: true),
        CommandHint(name: "/init", what: "Write a guide to this project for Claude"),
        CommandHint(name: "/tasks", what: "What's running in the background"),
        CommandHint(name: "/usage", what: "What this account has used"),
        CommandHint(name: "/mcp", what: "Connections and tools"),
        CommandHint(name: "/permissions", what: "What Claude may do without asking"),
        CommandHint(name: "/memory", what: "What Claude remembers here"),
        CommandHint(name: "/skills", what: "Skills Claude can use"),
        CommandHint(name: "/export", what: "Save the conversation as text"),
        CommandHint(name: "/voice", what: "Talk instead of typing"),
        CommandHint(name: "/help", what: "Everything Claude Code can do"),
    ]

    /// The ones that make sense before anything's been said, and as a session's first message.
    static let forNothingYet = all.filter { !["/compact", "/clear", "/rewind", "/btw", "/export"].contains($0.name) }
    static let starters = forNothingYet.filter { !opensScreen.contains($0.name) }

    /// Commands that open a screen of Claude Code's own: its terminal comes up for them.
    static let opensScreen: Set<String> = ["/model", "/effort", "/rewind", "/usage", "/mcp", "/permissions", "/memory", "/help", "/config", "/plugin",
                                           "/resume", "/agents", "/hooks", "/status", "/diff", "/voice", "/login", "/skills", "/theme", "/remote-control", "/workflows",
                                           "/tasks", "/export", "/context", "/btw", "/send-to-project"]

    /// Whether running it shows something only the terminal can. With words after the name most
    /// just do it ("/model opus"); a question on the side is answered on a screen either way.
    static func needsTerminal(_ command: String) -> Bool {
        let words = command.split(separator: " ")
        guard let name = words.first.map(String.init), opensScreen.contains(name) else { return false }
        return words.count == 1 || name == "/btw"
    }

    static func matching(_ query: String, in list: [CommandHint]) -> [CommandHint] {
        guard !query.isEmpty else { return list }
        let wanted = query.lowercased()
        let first = list.filter { $0.name.dropFirst().lowercased().hasPrefix(wanted) }.sorted { $0.name.count < $1.name.count }
        // Then a match inside the name or in what it does: "review" finds /code-review.
        var rest: [(score: Int, hint: CommandHint)] = []
        for hint in list where !first.contains(hint) {
            if let score = FuzzyMatch.score(wanted, in: hint.name) {
                rest.append((score, hint))
            } else if wanted.count > 2, hint.what.lowercased().contains(wanted) {
                rest.append((0, hint))
            }
        }
        rest.sort { $0.score > $1.score }
        return first + rest.map(\.hint)
    }
}

/// What the list above the writing box shows, and which row is chosen. The text keeps the cursor
/// the whole time; the arrow keys, Return, Tab and Escape come here first while it's open.
@MainActor
@Observable
final class Suggestions {
    enum Item: Identifiable, Equatable {
        case command(CommandHint)
        case file(ProjectFiles.Entry)
        case agent(Maker)

        var id: String {
            switch self {
            case .command(let hint): return hint.name
            case .file(let entry): return "@" + entry.path
            case .agent(let maker): return "agent " + maker.rawValue
            }
        }
    }

    private(set) var items: [Item] = []
    var selected = 0
    @ObservationIgnored private(set) var token: FieldToken?
    /// Closed with Escape: it stays closed until another word starts.
    @ObservationIgnored private var closedAt: Int?
    @ObservationIgnored private var search: Task<Void, Never>?
    /// Where the pointer was when the list came up: a list that opens under it doesn't choose that row.
    @ObservationIgnored private var pointer = NSPoint.zero

    var isOpen: Bool { !items.isEmpty }
    var current: Item? { items.indices.contains(selected) ? items[selected] : nil }

    /// - Parameter agents: who can be asked beside this conversation; only at the start of a message.
    func update(_ now: FieldToken?, commands: [CommandHint], agents: [Maker] = [], folder: URL?, home: URL) {
        token = now
        search?.cancel()
        guard let now else { closedAt = nil; show([]); return }
        guard closedAt != now.range.location else { return }
        switch now.kind {
        case .command:
            show(CommandHint.matching(now.query, in: commands).map(Item.command))
        case .file:
            let named = now.range.location == 0 ? Mention.matching(now.query, in: agents).map(Item.agent) : []
            guard let folder else { show(named); return }
            if !named.isEmpty { show(named + items.filter { if case .file = $0 { true } else { false } }) }
            search = Task { [weak self] in
                let found = await ProjectFilesCache.shared.matching(now.query, in: folder, home: home, limit: 40)
                guard !Task.isCancelled, let self, self.token == now else { return }
                self.show(named + found.map(Item.file))
            }
        }
    }

    private func show(_ new: [Item]) {
        guard new != items else { return }
        if items.isEmpty { pointer = NSEvent.mouseLocation }
        selected = 0
        items = new
    }

    func move(_ step: Int) {
        guard !items.isEmpty else { return }
        selected = (selected + step + items.count) % items.count
    }

    func hover(_ index: Int) {
        guard NSEvent.mouseLocation != pointer else { return }
        selected = index
    }

    func close() {
        closedAt = token?.range.location
        search?.cancel()
        show([])
    }
}

/// The list itself: it floats over the conversation, just above the writing box.
struct SuggestionList: View {
    let suggestions: Suggestions
    /// Rows before it scrolls.
    var most = 8
    let choose: (Suggestions.Item) -> Void
    private static let row: CGFloat = 30

    var body: some View {
        let items = suggestions.items
        let names = nameWidth(items)
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        row(item, on: index == suggestions.selected, names: names)
                            .id(item.id)
                            .onHover { if $0 { suggestions.hover(index) } }
                            .onTapGesture { choose(item) }
                    }
                }
                .padding(5)
            }
            .scrollIndicators(items.count > most ? .automatic : .never)
            .frame(height: CGFloat(min(items.count, most)) * Self.row + 10 + (items.count > most ? Self.row / 2 : 0))
            .onChange(of: suggestions.selected) { _, _ in if let now = suggestions.current { proxy.scrollTo(now.id) } }
        }
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .shadow(color: .black.opacity(0.22), radius: 18, y: 6)
        .accessibilityElement(children: .contain).accessibilityLabel("Suggestions")
    }

    private func row(_ item: Suggestions.Item, on: Bool, names: CGFloat) -> some View {
        HStack(spacing: 10) {
            switch item {
            case .command(let hint):
                Text(hint.name).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle).frame(width: names, alignment: .leading)
                Text(hint.what).font(.system(size: 12)).foregroundStyle(Theme.inkSecondary).lineLimit(1)
            case .file(let entry):
                Image(systemName: entry.isFolder ? "folder" : "doc").font(.system(size: 12)).foregroundStyle(Theme.inkTertiary).frame(width: 16)
                Text(entry.name).foregroundStyle(Theme.ink).lineLimit(1).layoutPriority(1)
                Text(entry.parent).font(.system(size: 12)).foregroundStyle(Theme.inkTertiary).lineLimit(1).truncationMode(.head)
            case .agent(let maker):
                MakerMark(maker: maker, size: 13).frame(width: 16)
                Text(maker.name).foregroundStyle(Theme.ink).lineLimit(1).layoutPriority(1)
                Text("Ask it something, beside this conversation").font(.system(size: 12)).foregroundStyle(Theme.inkSecondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 13))
        .padding(.horizontal, 10).frame(height: Self.row)
        .background(on ? AnyShapeStyle(Theme.selected) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    /// Wide enough for the longest name, so what they do lines up.
    private func nameWidth(_ items: [Suggestions.Item]) -> CGFloat {
        let font = NSFont.systemFont(ofSize: 13)
        let widest = items.map { item -> CGFloat in
            if case .command(let hint) = item { return (hint.name as NSString).size(withAttributes: [.font: font]).width } else { return 0 }
        }.max() ?? 0
        return min(230, widest.rounded(.up) + 6)
    }
}
