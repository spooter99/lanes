import SwiftUI
import LanesCore

/// Whose a conversation is, as a small sign in front of its name: the Claude account's dot, or the mark
/// of the agent that has it.
struct WhoseSign: View {
    let whose: Whose
    var size: CGFloat = 7

    var body: some View {
        switch whose {
        case .account(let account): AccountDot(color: account.color, size: size)
        // A mark has more in it than a dot, so it needs more room to be told from the others.
        case .agent(let maker): MakerMark(maker: maker, size: size + 5)
        }
    }
}

/// Another maker's agent over its conversations, beside the Claude accounts' headings: its mark, its name,
/// and what's left of its limit once that runs low. A click folds them away; under the pointer, a new
/// conversation, and everything else in a menu.
struct AgentHeader: View {
    @Environment(AppModel.self) private var model
    @Environment(\.lanesGlass) private var glass
    let maker: Maker
    let folded: Bool
    let onFold: () -> Void
    @State private var hovering = false

    var body: some View {
        let status = model.crew.status(maker), signedOut = status.program != nil && status.check.signedIn == false, missing = status.looked && status.program == nil
        HStack(spacing: SidebarMetrics.gap) {
            MakerMark(maker: maker, size: 12).frame(width: SidebarMetrics.icon)
            Text(maker.name).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.inkSecondary).lineLimit(1)
            Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.inkTertiary)
                .rotationEffect(.degrees(folded ? 0 : 90)).opacity(hovering || folded ? 1 : 0).accessibilityHidden(true)
            Spacer(minLength: 2)
            if signedOut || missing {
                Button(missing ? "Get it" : "Sign in") { if missing { model.openSettings(maker: maker) } else { model.runMaker(maker, .signIn) } }
                    .buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.caution).padding(.trailing, 6)
                    .help(missing ? "\(maker.program) isn't on this Mac any more. Settings shows how to get it." : "Not signed in. Click to sign in.")
            } else if hovering {
                HStack(spacing: 0) {
                    Menu { menu(status) } label: { Image(systemName: "ellipsis").font(.system(size: 12)) }
                        .menuStyle(.button).menuIndicator(.hidden).fixedSize().accessibilityLabel("More for \(maker.name)")
                    Button { model.quickStart(maker: maker) } label: { Image(systemName: "plus").font(.system(size: 12)) }
                        .help("New session with \(maker.name) in \(maker.lane.flatMap(model.lastFolder(of:)).map { model.paths.displayPath($0) } ?? "a folder")")
                        .accessibilityLabel("New session with \(maker.name)")
                }
                .buttonStyle(BarButtonStyle(size: CGSize(width: 24, height: 22)))
            } else {
                if folded { FoldedMark(ids: maker.lane.map { model.ordered($0).filter { !$0.pinned }.map(\.id) } ?? []) }
                if let low = status.check.lowest, low.left <= 30 { LeftWords(left: low.left, name: low.name, resetsAt: low.resetsAt, note: "As \(maker.name) says.") }
            }
        }
        .padding(.leading, SidebarMetrics.iconStart).padding(.trailing, 2)
        .frame(height: SidebarMetrics.row)
        .contentShape(Rectangle())
        .onTapGesture(perform: onFold)
        .padding(.horizontal, 8)
        .background { if !glass { Rectangle().fill(Theme.chrome) } }
        .onHoverHoldingMenus($hovering)
        .contextMenu { menu(status) }
        .accessibilityElement(children: .contain).accessibilityLabel("Agent: \(maker.name)").accessibilityAddTraits(.isHeader)
        .accessibilityAction(named: folded ? "Show conversations" : "Hide conversations", onFold)
    }

    @ViewBuilder private func menu(_ status: MakerStatus) -> some View {
        if !status.check.limits.isEmpty || status.check.plan != nil {
            Section(status.check.plan ?? maker.name) {
                ForEach(status.check.limits) { Text("\($0.name): \($0.leftWords.lowercased())") }
            }
        }
        Button("New Session…") { model.openNewSession(accountId: maker.lane) }.disabled(!status.isReady)
        Button("Resume Earlier Conversation…") { model.openNewSession(accountId: maker.lane, earlier: true) }.disabled(!status.isReady)
        Divider()
        if status.program != nil, status.check.signedIn == false { Button("Sign In…") { model.runMaker(maker, .signIn) } }
        Button("\(maker.name) Settings") { model.openSettings(maker: maker) }
    }
}
