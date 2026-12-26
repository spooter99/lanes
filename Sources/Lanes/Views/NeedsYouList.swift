import SwiftUI
import LanesCore

/// Everything that's waiting for you, across accounts, with what it's asking. ⌘J goes to the next.
/// Shown in the sidebar and in the menu bar window, only while something waits.
struct NeedsYouList: View {
    @Environment(AppModel.self) private var model
    let waiting: [SessionRecord]
    var onOpen: () -> Void = {}
    private let most = 5

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                Text("Needs you").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.caution)
                if waiting.count > 1 { Text("\(waiting.count)").font(.system(size: 12)).monospacedDigit().foregroundStyle(Theme.caution.opacity(0.7)) }
                Spacer(minLength: 0)
                Text("⌘J").font(.system(size: 11)).foregroundStyle(Theme.inkTertiary).help("Opens the next one that needs you")
            }
            .padding(.leading, 6).padding(.trailing, 8).frame(height: 26)
            .accessibilityElement(children: .ignore).accessibilityLabel("\(waiting.count) need you").accessibilityAddTraits(.isHeader)
            ForEach(waiting.prefix(most)) { Row(record: $0, onOpen: onOpen) }
            if waiting.count > most {
                Text("and \(waiting.count - most) more").font(.system(size: 11.5)).foregroundStyle(Theme.inkTertiary)
                    .padding(.leading, 8 + SidebarMetrics.icon + SidebarMetrics.gap).frame(height: 22)
            }
        }
        .padding(4)
        .background(Theme.caution.opacity(0.09), in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
    }

    private struct Row: View {
        @Environment(AppModel.self) private var model
        let record: SessionRecord
        let onOpen: () -> Void
        @State private var hovering = false

        var body: some View {
            let activity = model.activity(of: record.id)
            Button { onOpen(); model.openInPlace(record.id) } label: {
                HStack(alignment: .firstTextBaseline, spacing: SidebarMetrics.gap) {
                    ActivityIndicator(activity: activity, size: 11).frame(width: SidebarMetrics.icon)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.title(of: record.id)).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.ink).lineLimit(1)
                        if let asks = model.waitingFor(record.id) {
                            Text(asks).font(.system(size: 12)).foregroundStyle(Theme.inkSecondary).lineLimit(2)
                            whose(nil)
                        } else {
                            whose(activity.label)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.leading, 2).padding(.trailing, 4).padding(.vertical, 5)
                .background(hovering ? AnyShapeStyle(Theme.hover) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).onHover { hovering = $0 }
            .contextMenu { SessionMenu(sessionId: record.id, place: .sidebar) }
            .accessibilityElement(children: .combine)
        }

        /// The account or the agent, and what it needs when there's nothing more to say about it.
        private func whose(_ what: String?) -> some View {
            HStack(spacing: 5) {
                let whose = model.whose(record)
                if let whose { WhoseSign(whose: whose, size: 6) }
                Text(model.name(whose)).foregroundStyle(Theme.inkTertiary).truncationMode(.middle)
                if let what { Text("·").foregroundStyle(Theme.inkTertiary); Text(what).foregroundStyle(Theme.inkSecondary).layoutPriority(1) }
            }
            .font(.system(size: 12)).lineLimit(1)
        }
    }
}
