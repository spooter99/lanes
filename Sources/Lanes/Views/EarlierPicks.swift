import SwiftUI
import LanesCore

/// An agent's own conversations in a folder, on the New session page: one click opens one.
struct EarlierPicks: View {
    @Environment(AppModel.self) private var model
    let maker: Maker
    let folder: URL?
    private static let most = 8

    var body: some View {
        let known = model.crew.earlier[maker], all = model.earlier(of: maker), here = Self.found(all, in: folder)
        VStack(spacing: 0) {
            ForEach(here.prefix(Self.most)) { item in
                Row(title: Redaction.text(item.title), detail: ConversationDate.label(for: item.lastActive)) { model.openEarlier(item, with: maker) }
            }
            if known?.readAt == nil {
                line { Spinner(size: 10, quiet: true); Text("Asking \(maker.program) what it has") }
            } else if known?.silent == true, all.isEmpty {
                line { Text("\(maker.program) didn't say what it has.") }
                Row(title: "Ask again", isQuiet: true) { model.readEarlier(maker, olderThan: 0) }
            } else if here.isEmpty {
                line { Text(all.isEmpty ? "\(maker.name) has no conversations that aren't in Lanes already." : "None in \(folder?.folderName ?? "this folder").") }
            }
            if all.count > min(here.count, Self.most) { Row(title: "All of \(maker.name)'s conversations", detail: "\(all.count)", isQuiet: true) { model.openPage(.history(maker.lane)) } }
        }
        .task(id: maker) { model.readEarlier(maker) }
    }

    static func found(_ all: [MakerConversation], in folder: URL?) -> [MakerConversation] {
        guard let folder else { return [] }
        let names: Set = [folder.path, ProjectKey.realPath(folder).path]
        return all.filter { names.contains($0.folder) }
    }

    private func line(@ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 9) { content() }.font(.system(size: 13)).foregroundStyle(Theme.inkTertiary).lineLimit(1)
            .padding(.horizontal, 10).frame(height: 32).frame(maxWidth: .infinity, alignment: .leading)
    }

    private struct Row: View {
        let title: String
        var detail = ""
        var isQuiet = false
        let act: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: act) {
                HStack(spacing: 9) {
                    Text(title).foregroundStyle(isQuiet ? AnyShapeStyle(Theme.inkSecondary) : AnyShapeStyle(Theme.ink))
                    Spacer(minLength: 8)
                    Text(detail).font(.system(size: 12)).monospacedDigit().foregroundStyle(Theme.inkTertiary).fixedSize()
                    Image(systemName: "arrow.right").font(.system(size: 11)).foregroundStyle(Theme.ink).opacity(hovering ? 1 : 0).accessibilityHidden(true)
                }
                .font(.system(size: 13)).lineLimit(1).padding(.horizontal, 10).frame(height: 32)
                .background(hovering ? AnyShapeStyle(Theme.hover) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).onHover { hovering = $0 }
        }
    }
}

/// Claude's own projects are in Anthropic's cloud, where Claude Code can't reach them: a way to them, as each account.
struct ClaudeProjectsLink: View {
    @Environment(AppModel.self) private var model
    static let page = URL(string: "https://claude.ai/code/projects/browse")!

    var body: some View {
        let accounts = model.accounts
        if let first = accounts.first {
            Group {
                if accounts.count == 1 { Button { open(first) } label: { label } } else {
                    Menu {
                        Section("Open as") { ForEach(accounts) { account in Button(model.displayName(account)) { open(account) } } }
                    } label: { label }.menuStyle(.button).menuIndicator(.hidden)
                }
            }
            .buttonStyle(QuietLinkStyle()).fixedSize()
            .help("Projects you made on claude.ai are kept there, so they open in your browser")
        }
    }

    private var label: some View {
        HStack(spacing: 5) { Text("Your projects on claude.ai"); Image(systemName: "arrow.up.right").font(.system(size: 9, weight: .semibold)).accessibilityHidden(true) }
    }

    private func open(_ account: Account) { model.openOnClaude(Self.page, accountId: account.id) }
}
