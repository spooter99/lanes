import SwiftUI
import LanesCore

/// Every conversation the agents have saved on this Mac, whoever started it, by day. A click opens one
/// as a chat; writing to it continues it.
struct HistoryPage: View {
    @Environment(AppModel.self) private var model
    /// Whose: a Claude account's, or another agent's lane. nil: everyone's.
    @State var accountId: UUID?
    @State private var text = ""
    @State private var said: [AppModel.FoundConversation] = []
    @State private var shown = 120

    private struct Item: Identifiable {
        let entry: ConversationHistory.Entry
        let whose: Whose
        /// The account Claude Code keeps it for.
        var account: UUID?
        /// The one in Lanes' own list, when another agent has or had a part in it.
        var record: UUID?
        /// One its agent's program has, that wasn't begun in Lanes.
        var theirs: MakerConversation?
        var excerpt: String?
        var id: String { (account?.uuidString ?? "") + entry.id }
    }

    var body: some View {
        let items = found
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                header(items.count).padding(.bottom, 12)
                ForEach(Array(items.prefix(shown).enumerated()), id: \.element.id) { index, item in
                    let day = ConversationDate.heading(for: item.entry.lastUsed)
                    if index == 0 || ConversationDate.heading(for: items[index - 1].entry.lastUsed) != day {
                        Text(day).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.inkTertiary)
                            .padding(.top, index == 0 ? 4 : 18).padding(.bottom, 5).accessibilityAddTraits(.isHeader)
                    }
                    Row(title: item.entry.title, folder: model.placeName(item.entry.folder), excerpt: item.excerpt, whose: accountId == nil ? item.whose : nil, sign: model.makersShown.isEmpty ? 7 : 12,
                        time: Self.time(item.entry.lastUsed)) { open(item) }
                        .contextMenu {
                            Button("Open") { open(item) }
                            if item.theirs == nil { Button("Save as Markdown…") { if let record = item.record { model.saveAsMarkdown(record) } else if let account = item.account { model.saveAsMarkdown(item.entry, accountId: account) } } }
                        }
                        // Its words line up with the page's; the fill under the pointer reaches past them.
                        .padding(.horizontal, -10)
                }
                if items.count > shown {
                    Button("Show more") { shown += 200 }.buttonStyle(QuietButtonStyle(compact: true)).padding(.vertical, 10)
                }
                asking
                if items.isEmpty, !isAsking {
                    Text(text.isEmpty ? "No conversations yet." : "Nothing matches “\(text)”.").font(.system(size: 13)).foregroundStyle(Theme.inkSecondary).padding(.vertical, 10)
                }
            }
            .modifier(PageColumn())
        }
        .background(Theme.canvas)
        .onAppear {
            model.readHistory()
            model.readEarlier(accountId.flatMap(Maker.init(lane:)))
        }
        .onChange(of: accountId) { _, id in model.readEarlier(id.flatMap(Maker.init(lane:))) }
        .task(id: text) {
            // Once typing pauses.
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard !Task.isCancelled else { return }
            said = text.count > 1 ? await model.search(text) : []
        }
    }

    private func header(_ count: Int) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("All conversations").font(Theme.pageTitle).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader).padding(.bottom, 2)
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(Theme.inkTertiary).accessibilityHidden(true)
                    TextField("", text: $text)
                        .prompt(model.preferences.searchInside ? "Search names, folders and what was said" : "Search names and folders", shown: text.isEmpty)
                        .textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(Theme.ink).accessibilityLabel("Search conversations")
                }
                .padding(.horizontal, 11).frame(height: 32).background(Theme.bubble, in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
                let agents = model.makersShown
                if model.accounts.count + agents.count > 1 {
                    let all = agents.isEmpty ? "Every account" : "Everyone's"
                    QuietPicker(name: agents.isEmpty ? "Account" : "Whose", chosen: accountId.map { model.displayName($0) } ?? all, selection: $accountId) {
                        Text(all).tag(UUID?.none)
                        ForEach(model.accounts) { Text(model.displayName($0)).tag(UUID?.some($0.id)) }
                        if !agents.isEmpty { Divider() }
                        ForEach(agents) { Text($0.name).tag($0.lane) }
                    }
                    .fixedSize()
                }
            }
            if !model.preferences.searchInside {
                HStack(spacing: 6) {
                    Text("Lanes can also find what was said. It keeps an index on this Mac.").foregroundStyle(Theme.inkTertiary)
                    Button("Turn it on") { model.setSearchInside(true) }.buttonStyle(.plain).foregroundStyle(Theme.ink).underline()
                }
                .font(.system(size: 12))
            } else if model.indexing {
                HStack(spacing: 7) { Spinner(size: 9, quiet: true); Text("Reading older conversations. Results grow as it goes.") }.font(.system(size: 12)).foregroundStyle(Theme.inkTertiary)
            }
        }
    }

    private func open(_ item: Item) {
        if let theirs = item.theirs, case .agent(let maker) = item.whose { model.openEarlier(theirs, with: maker) } else if let record = item.record { model.show(record) } else if let account = item.account { model.openEarlier(item.entry, accountId: account) }
    }

    /// Everything there is, each once: one that Claude and others had a part in is in Lanes' own list.
    private var everything: [Item] {
        let shared = model.records.filter(\.isShared), theirs = Set(shared.map(\.conversationId)), agent = accountId.flatMap(Maker.init(lane:))
        let accounts = model.accounts.filter { accountId == nil || $0.id == accountId }
        return accounts.flatMap { account in
            (model.history[account.id]?.entries.values).map { $0.filter { !theirs.contains($0.id) }.map { Item(entry: $0, whose: .account(account), account: account.id) } } ?? []
        } + shared.compactMap { record in
            guard accountId == nil || record.accountId == accountId || agent.map({ record.maker == $0 || record.threads[$0.rawValue] != nil }) == true else { return nil }
            return model.whose(record).map { Item(entry: model.entry(record), whose: $0, record: record.id) }
        } + asked.flatMap { maker in
            model.earlier(of: maker).map { Item(entry: .init(id: $0.id, title: Redaction.text($0.title), folder: $0.folder, lastUsed: $0.lastActive, size: 0), whose: .agent(maker), theirs: $0) }
        }
    }

    /// The agents whose conversations belong on this page.
    private var asked: [Maker] {
        guard let accountId else { return model.makersShown }
        return Maker(lane: accountId).map { [$0] } ?? []
    }

    private var isAsking: Bool { asked.contains { model.crew.earlier[$0]?.reading == true } }

    /// Whose list isn't here yet, or didn't come.
    @ViewBuilder private var asking: some View {
        let still = asked.filter { model.crew.earlier[$0]?.reading == true && model.crew.earlier[$0]?.readAt == nil }, silent = asked.filter { model.crew.earlier[$0]?.silent == true && model.crew.earlier[$0]?.reading != true }
        if !still.isEmpty {
            HStack(spacing: 7) { Spinner(size: 9, quiet: true); Text("Asking \(ListFormatter.localizedString(byJoining: still.map(\.name))) for earlier conversations") }
                .font(.system(size: 12)).foregroundStyle(Theme.inkTertiary).padding(.vertical, 10)
        }
        ForEach(silent) { maker in
            HStack(spacing: 6) {
                Text("\(maker.name) didn't say what conversations it has.").foregroundStyle(Theme.inkTertiary)
                Button("Ask again") { model.readEarlier(maker, olderThan: 0) }.buttonStyle(.plain).foregroundStyle(Theme.ink).underline()
            }
            .font(.system(size: 12)).padding(.vertical, 6)
        }
    }

    private var found: [Item] {
        let all = everything
        let query = text.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return all.sorted { $0.entry.lastUsed > $1.entry.lastUsed } }
        let excerpts = Dictionary(said.map { ($0.id, $0.excerpt) }, uniquingKeysWith: { a, _ in a })
        return all.compactMap { item in
            let named = (FuzzyMatch.score(query, in: item.entry.title + " " + model.placeName(item.entry.folder)) ?? 0) >= 60
            guard named || excerpts[item.entry.id] != nil else { return nil }
            var item = item
            item.excerpt = excerpts[item.entry.id]
            return item
        }
        .sorted { $0.entry.lastUsed > $1.entry.lastUsed }
    }

    /// Under "Yesterday", only the hour: the heading says the day.
    private static func time(_ date: Date) -> String {
        Calendar.current.isDateInYesterday(date) ? date.formatted(date: .omitted, time: .shortened) : ConversationDate.label(for: date)
    }

    private struct Row: View {
        let title: String
        let folder: String
        let excerpt: String?
        let whose: Whose?
        /// The signs' column: marks need a little more room than dots.
        let sign: CGFloat
        let time: String
        let open: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: open) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 10) {
                        if let whose { WhoseSign(whose: whose).frame(width: sign) }
                        Text(title).font(.system(size: 13)).foregroundStyle(Theme.ink).lineLimit(1)
                        // A project's own conversation has the project's name already.
                        if folder != title { Text(StartCopyMenu.short(folder)).font(.system(size: 12)).foregroundStyle(Theme.inkTertiary).fixedSize() }
                        Spacer(minLength: 12)
                        Text(time).font(.system(size: 12)).monospacedDigit().foregroundStyle(Theme.inkTertiary).fixedSize()
                    }
                    if let excerpt { Text(Self.marked(excerpt)).font(.system(size: 12)).foregroundStyle(Theme.inkSecondary).lineLimit(2).padding(.leading, whose == nil ? 0 : sign + 10) }
                }
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(hovering ? AnyShapeStyle(Theme.hover) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).onHover { hovering = $0 }
        }

        /// The words that matched, stronger.
        static func marked(_ text: String) -> AttributedString {
            var out = AttributedString()
            for (index, part) in text.split(whereSeparator: { "«»".contains($0) }).enumerated() {
                var piece = AttributedString(Redaction.text(String(part)))
                if index % 2 == (text.hasPrefix("«") ? 0 : 1) { piece.font = .system(size: 12, weight: .semibold) }
                out.append(piece)
            }
            return out
        }
    }
}
