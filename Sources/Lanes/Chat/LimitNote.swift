import SwiftUI
import LanesCore

/// Over the box of a project's conversation: whoever leads it is close to a limit of its plan. What limit, and
/// when it starts over. Closed, it stays closed until then, or until the limit is used up.
struct LimitNote: View {
    @Environment(AppModel.self) private var model
    let chat: ChatStore
    @AppStorage("limitNotesClosed") private var closed = ""
    @State private var showsUsage = false

    var body: some View {
        let maker = model.maker(of: chat.id), account = maker == .claude ? model.record(chat.id)?.accountId : nil
        let limits = maker == .claude ? [] : model.crew.status(maker).check.limits
        let notice = maker == .claude ? LimitNotice(account.flatMap { model.status($0).usage }) : LimitNotice(limits)
        if let notice, !closed.contains(notice.key(account?.uuidString ?? maker.rawValue) + "\n") {
            HStack(spacing: 11) {
                Image(systemName: notice.isReached ? "hourglass" : "gauge.with.dots.needle.67percent").font(.system(size: 14)).foregroundStyle(notice.isReached ? AnyShapeStyle(Theme.caution) : AnyShapeStyle(Theme.inkSecondary)).frame(width: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.title(notice, maker)).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.ink).lineLimit(1)
                    Text(Self.detail(notice, maker)).font(.system(size: 12)).monospacedDigit().foregroundStyle(Theme.inkSecondary).lineLimit(2)
                }
                Spacer(minLength: 8)
                Button("See usage") { showsUsage.toggle() }.buttonStyle(QuietButtonStyle(compact: true)).fixedSize().help("What's used of each limit")
                    .popover(isPresented: $showsUsage, arrowEdge: .top) { usage(maker, account, limits).environment(model) }
                Button { withAnimation(.easeOut(duration: 0.15)) { close(notice.key(account?.uuidString ?? maker.rawValue)) } } label: { Image(systemName: "xmark") }
                    .buttonStyle(PaneButtonStyle()).help("Close").accessibilityLabel("Close")
            }
            .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 9)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
            .accessibilityElement(children: .contain)
        }
    }

    @ViewBuilder private func usage(_ maker: Maker, _ account: UUID?, _ limits: [MakerLimit]) -> some View {
        if maker == .claude { UsagePopover(used: nil, accountId: account) } else {
            VStack(alignment: .leading, spacing: 14) { ForEach(limits) { UseBar(title: $0.name, percent: $0.usedPercent, note: $0.resetsAt.map { "Starts again " + UsageLeftPill.when($0) }) } }
                .padding(16).frame(width: 280).background(Rectangle().fill(Theme.surface).padding(-40))
        }
    }

    private func close(_ key: String) {
        // The last few are enough: older limits have started over long since.
        closed = (closed.split(separator: "\n").suffix(11).map(String.init) + [key]).joined(separator: "\n") + "\n"
    }

    /// What it says, never what to use instead.
    static func title(_ notice: LimitNotice, _ maker: Maker) -> String {
        maker == .claude ? (notice.isReached ? "The \(notice.name) is used up" : "Close to the \(notice.name)") : notice.isReached ? "\(maker.name)'s limit is used up" : "\(maker.name) is close to its limit"
    }

    static func detail(_ notice: LimitNotice, _ maker: Maker) -> String {
        let left = notice.isReached ? nil : "\(Int((100 - notice.usedPercent).rounded()))% left", starts = notice.resetsAt.map { "Starts again \(when($0))" }
        return [maker == .claude ? nil : notice.name, left, starts].compactMap { $0 }.joined(separator: " · ")
    }

    /// "4:00 AM" today, "Fri, Jan 1 at 4:00 AM" on another day: a weekly limit can be a whole week off.
    private static func when(_ date: Date) -> String {
        Calendar.current.isDateInToday(date) ? "at " + date.formatted(date: .omitted, time: .shortened)
            : date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) + " at " + date.formatted(date: .omitted, time: .shortened)
    }
}
