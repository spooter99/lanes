import SwiftUI
import LanesCore

/// Every conversation Claude Code has saved, whoever started it, by day. A click opens one as a
/// chat; writing to it continues it.
struct HistoryPage: View {
    @Environment(AppModel.self) private var model
    @State var accountId: UUID?
    @State private var text = ""
    @State private var said: [AppModel.FoundConversation] = []
    @State private var shown = 120

    private struct Item: Identifiable {
        let entry: ConversationHistory.Entry
        let account: Account
        var excerpt: String?
        var id: String { account.id.uuidString + entry.id }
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
                    Row(title: item.entry.title, folder: URL(fileURLWithPath: item.entry.folder).folderName, excerpt: item.excerpt, account: item.account, showsAccount: accountId == nil,
                        time: Self.time(item.entry.lastUsed)) { model.openEarlier(item.entry, accountId: item.account.id) }
                        .contextMenu {
                            Button("Open") { model.openEarlier(item.entry, accountId: item.account.id) }
                            Button("Save as Markdown…") { model.saveAsMarkdown(item.entry, accountId: item.account.id) }
                        }
                        // Its words line up with the page's; the fill under the pointer reaches past them.
                        .padding(.horizontal, -10)
                }
                if items.count > shown {
                    Button("Show more") { shown += 200 }.buttonStyle(QuietButtonStyle(compact: true)).padding(.vertical, 10)
                }
                if items.isEmpty {
                    Text(text.isEmpty ? "No conversations yet." : "Nothing matches “\(text)”.").font(.system(size: 13)).foregroundStyle(Theme.inkSecondary).padding(.vertical, 10)
                }
            }
            .modifier(PageColumn())
        }
        .background(Theme.canvas)
        .onAppear { model.readHistory() }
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
                if model.accounts.count > 1 {
                    QuietPicker(name: "Account", chosen: accountId.map { model.displayName($0) } ?? "Every account", selection: $accountId) {
                        Text("Every account").tag(UUID?.none)
                        ForEach(model.accounts) { Text(model.displayName($0)).tag(UUID?.some($0.id)) }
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

    private var found: [Item] {
        let accounts = model.accounts.filter { accountId == nil || $0.id == accountId }
        let all = accounts.flatMap { account in (model.history[account.id]?.entries.values).map { $0.map { Item(entry: $0, account: account) } } ?? [] }
        let query = text.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return all.sorted { $0.entry.lastUsed > $1.entry.lastUsed } }
        let excerpts = Dictionary(said.map { ($0.id, $0.excerpt) }, uniquingKeysWith: { a, _ in a })
        return all.compactMap { item in
            let named = (FuzzyMatch.score(query, in: item.entry.title + " " + URL(fileURLWithPath: item.entry.folder).folderName) ?? 0) >= 60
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
        let account: Account
        let showsAccount: Bool
        let time: String
        let open: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: open) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 10) {
                        if showsAccount { AccountDot(color: account.color, size: 7) }
                        Text(title).font(.system(size: 13)).foregroundStyle(Theme.ink).lineLimit(1)
                        Text(StartCopyMenu.short(folder)).font(.system(size: 12)).foregroundStyle(Theme.inkTertiary).fixedSize()
                        Spacer(minLength: 12)
                        Text(time).font(.system(size: 12)).monospacedDigit().foregroundStyle(Theme.inkTertiary).fixedSize()
                    }
                    if let excerpt { Text(Self.marked(excerpt)).font(.system(size: 12)).foregroundStyle(Theme.inkSecondary).lineLimit(2).padding(.leading, showsAccount ? 17 : 0) }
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
