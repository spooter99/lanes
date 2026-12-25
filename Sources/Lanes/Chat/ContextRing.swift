import SwiftUI
import LanesCore

/// How full the conversation is, as a ring. A click says it in words, with what the account has
/// used of its limits and when they start over.
struct ContextRing: View {
    @Environment(AppModel.self) private var model
    let used: Double?
    let accountId: UUID?
    /// Sums the conversation up to make room; nil when it can't be done now.
    var makeRoom: (() -> Void)?
    /// Open from the start (pictures).
    @Binding var open: Bool

    var body: some View {
        let share = max(0, min(100, used ?? 0))
        Button { open.toggle() } label: {
            ZStack {
                Circle().stroke(Theme.line, lineWidth: 2.25)
                Circle().trim(from: 0, to: share / 100)
                    .stroke(UseBar.colour(share), style: StrokeStyle(lineWidth: 2.25, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 14, height: 14)
        }
        .buttonStyle(ComposerButtonStyle())
        .help(used.map { "\(Int($0.rounded()))% of this conversation's room is used. Click for this account's limits." } ?? "This account's limits")
        .accessibilityLabel(used.map { "Context \(Int($0.rounded())) percent used" } ?? "Usage")
        .popover(isPresented: $open, arrowEdge: .top) {
            UsagePopover(used: used, accountId: accountId, makeRoom: makeRoom.map { act in { open = false; act() } })
                .environment(model)
        }
    }
}

/// One figure as a thin bar, all of them counting up as they're used.
struct UseBar: View {
    let title: String
    let percent: Double
    var note: String?

    static func colour(_ percent: Double) -> AnyShapeStyle {
        percent >= 90 ? AnyShapeStyle(Theme.danger) : percent >= 75 ? AnyShapeStyle(Theme.caution) : AnyShapeStyle(Theme.remote)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(title).foregroundStyle(Theme.ink)
                Spacer(minLength: 12)
                Text(percent >= 99.5 ? "Used up" : "\(Int(percent.rounded()))% used").monospacedDigit().foregroundStyle(Theme.ink)
            }
            .font(.system(size: 13))
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.selected)
                    if percent > 0 { Capsule().fill(Self.colour(percent)).frame(width: max(4, geo.size.width * percent / 100)) }
                }
            }
            .frame(height: 4)
            if let note { Text(note).font(.system(size: 11.5)).foregroundStyle(Theme.inkSecondary) }
        }
        .accessibilityElement(children: .combine)
    }
}

/// What the ring opens: this conversation's room, then the account's limits.
struct UsagePopover: View {
    @Environment(AppModel.self) private var model
    let used: Double?
    let accountId: UUID?
    var makeRoom: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let used {
                room(used)
                Rectangle().fill(Theme.line).frame(height: 1)
            }
            if let account = accountId.flatMap({ model.account($0) }) { limits(account) }
        }
        .padding(16)
        .frame(width: 280)
        // Past its edges, so the arrow matches.
        .background(Rectangle().fill(Theme.surface).padding(-40))
    }

    private func room(_ used: Double) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            UseBar(title: "This conversation", percent: used, note: "When it's full, Claude sums up the earlier part and carries on.")
            if let makeRoom {
                Button("Sum it up now", action: makeRoom).buttonStyle(QuietButtonStyle(compact: true)).help("Runs /compact, which makes room")
            }
        }
    }

    @ViewBuilder private func limits(_ account: Account) -> some View {
        let status = model.status(account.id)
        HStack(spacing: 6) {
            AccountDot(color: account.color, size: 7)
            Text(model.displayName(account)).lineLimit(1).truncationMode(.middle)
            if let plan = status.auth?.planName { Text(plan).foregroundStyle(Theme.inkTertiary).lineLimit(1) }
        }
        .font(.system(size: 12)).foregroundStyle(Theme.inkSecondary)
        if let five = status.usage?.fiveHour { UsageBar(title: "5-hour limit", window: five) }
        if let week = status.usage?.sevenDay { UsageBar(title: "Weekly limit", window: week) }
        if status.usage?.hasLimits != true {
            Text("Claude Code says what's used of the limits after the first reply.").font(.system(size: 12)).foregroundStyle(Theme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        HStack(spacing: 6) {
            if let usage = status.usage, usage.hasLimits {
                Text("As of " + ConversationDate.label(for: usage.updatedAt)).help(UsageLeftPill.reported(usage.updatedAt))
            }
            Spacer(minLength: 0)
            Button { model.openUsageSettings(account.id) } label: { Text("Billing on claude.ai").underline() }.buttonStyle(.plain)
        }
        .font(.system(size: 11.5)).foregroundStyle(Theme.inkTertiary)
    }
}
