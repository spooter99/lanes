import SwiftUI
import AppKit
import LanesCore

/// The menu bar's window: what needs you, and what's running for each account, at a glance.
struct MenuBarView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Lanes").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.ink)
                Spacer()
                Text(runningSummary).font(.system(size: 12)).foregroundStyle(Theme.inkTertiary)
            }
            .padding(.leading, 14).padding(.trailing, 16).frame(height: 38)

            if model.accounts.isEmpty, agents.isEmpty {
                Text("No accounts yet. Open Lanes to add one.").font(.system(size: 13)).foregroundStyle(Theme.inkSecondary)
                    .padding(.horizontal, 14).padding(.bottom, 12)
            }
            if !model.waiting.isEmpty { NeedsYouList(waiting: model.waiting) { showMain() }.padding(.horizontal, 8).padding(.bottom, 8) }

            // As tall as what's in it, up to a point; then it scrolls.
            ViewThatFits(in: .vertical) {
                accounts
                ScrollView { accounts }.scrollIndicators(.never)
            }
            .frame(maxHeight: 420)

            Rectangle().fill(Theme.line).frame(height: 1).padding(.top, 6)
            HStack(spacing: 2) {
                Button { showMain() } label: { Text("Open Lanes") }
                Button {
                    showMain()
                    model.pendingNewSession = true
                } label: { Text("New session") }
                .disabled(!model.hasAnyone)
                Spacer()
                Button { NSApp.terminate(nil) } label: { Text("Quit") }
            }
            .buttonStyle(FootButtonStyle())
            .padding(6)
        }
        .frame(width: 320)
        .background(Theme.chrome)
    }

    private var accounts: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(model.accounts) { account in
                let summary = signInSummary(model.status(account.id))
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: SidebarMetrics.gap) {
                        AccountDot(color: account.color, size: 7).frame(width: SidebarMetrics.icon)
                        Text(model.displayName(account)).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.inkSecondary)
                            .lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 8)
                        // Only when something's wrong ("Not signed in"); all's well needs no words.
                        if !summary.ok {
                            Text(summary.text).font(.system(size: 11.5)).foregroundStyle(Theme.caution).lineLimit(1)
                        } else if let usage = model.status(account.id).usage, usage.hasLimits {
                            HStack(spacing: 10) {
                                if let five = usage.fiveHour { limit("5h", "5-hour limit", five, usage.updatedAt) }
                                if let week = usage.sevenDay { limit("Week", "Weekly limit", week, usage.updatedAt) }
                                Text("left").font(.system(size: 11)).foregroundStyle(Theme.inkTertiary).padding(.leading, -6).accessibilityHidden(true)
                            }
                        }
                    }
                    .padding(.leading, 14).padding(.trailing, 16).frame(height: 26)
                    ForEach(running(account.id), id: \.self) { id in MenuBarRow(id: id, lane: account.id) { showMain(); model.show(id) } }
                }
            }
            ForEach(agents) { maker in
                let status = model.crew.status(maker)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: SidebarMetrics.gap) {
                        MakerMark(maker: maker, size: 12).frame(width: SidebarMetrics.icon)
                        Text(maker.name).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.inkSecondary).lineLimit(1)
                        Spacer(minLength: 8)
                        if status.check.signedIn == false {
                            Text("Not signed in").font(.system(size: 11.5)).foregroundStyle(Theme.caution).lineLimit(1)
                        } else if !status.check.limits.isEmpty {
                            HStack(spacing: 10) {
                                ForEach(status.check.limits.prefix(2)) { limit(Self.short($0.name), $0.name, left: $0.left, resetsAt: $0.resetsAt, note: "As \(maker.name) says.") }
                                Text("left").font(.system(size: 11)).foregroundStyle(Theme.inkTertiary).padding(.leading, -6).accessibilityHidden(true)
                            }
                            .lineLimit(1)
                        }
                    }
                    .padding(.leading, 14).padding(.trailing, 16).frame(height: 26)
                    if let lane = maker.lane { ForEach(running(lane), id: \.self) { id in MenuBarRow(id: id, lane: lane) { showMain(); model.show(id) } } }
                }
            }
        }
    }

    /// The other agents there's something to say about: what runs, or what's left.
    private var agents: [Maker] { model.makersShown.filter { maker in !model.crew.status(maker).check.limits.isEmpty || maker.lane.map { !running($0).isEmpty } == true } }

    /// As short as an account's: "5h", "Week".
    private static func short(_ name: String) -> String { ["Last 5 hours": "5h", "This week": "Week"][name] ?? name }

    /// "5h 62%": what's left, amber when it's nearly gone.
    private func limit(_ label: String, _ name: String, _ window: UsageReport.Window, _ reported: Date) -> some View {
        limit(label, name, left: max(0, min(100, 100 - window.usedPercent)), resetsAt: window.resetsAt, note: UsageLeftPill.reported(reported))
            .opacity(UsageLeftPill.isOld(reported) ? 0.6 : 1)
    }

    private func limit(_ label: String, _ name: String, left: Double, resetsAt: Date?, note: String) -> some View {
        HStack(spacing: 4) {
            Text(label).foregroundStyle(Theme.inkTertiary)
            Text("\(Int(left.rounded()))%").foregroundStyle(left <= 10 ? AnyShapeStyle(Theme.caution) : AnyShapeStyle(Theme.inkSecondary))
        }
        .font(.system(size: 11)).monospacedDigit()
        .help("\(name): \(Int(left.rounded()))% left\(resetsAt.map { ", resets \(UsageLeftPill.when($0))" } ?? ""). \(note)")
        .accessibilityElement(children: .ignore).accessibilityLabel("\(name), \(Int(left.rounded())) percent left")
    }

    private var runningSummary: String {
        let count = model.runningClaudeSessions.count + model.crew.open.count, terminals = model.runningTerminals.count
        let sessions = count == 1 ? "1 session" : "\(count) sessions"
        guard count + terminals > 0 else { return "Nothing running" }
        guard terminals > 0 else { return "\(sessions) running" }
        let terminalText = terminals == 1 ? "1 terminal" : "\(terminals) terminals"
        return count == 0 ? "\(terminalText) running" : "\(sessions), \(terminalText)"
    }

    /// Conversations and terminals, most recent first; those that need you are above already.
    private func running(_ lane: UUID) -> [UUID] {
        model.records.filter { $0.accountId == lane && model.isRunning($0.id) && !model.activity(of: $0.id).needsYou }.sorted { $0.lastStartedAt > $1.lastStartedAt }.map(\.id)
    }

    private func showMain() {
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }
}

/// A running conversation in the menu bar's window.
private struct MenuBarRow: View {
    @Environment(AppModel.self) private var model
    let id: UUID
    /// The account's or agent's part of the list it's in.
    let lane: UUID
    let onOpen: () -> Void
    @State private var hovering = false

    var body: some View {
        let activity = model.activity(of: id), mark = model.mark(id)
        Button(action: onOpen) {
            HStack(spacing: SidebarMetrics.gap) {
                Group {
                    if model.isTerminal(id) { Image(systemName: "apple.terminal").font(.system(size: 11)).foregroundStyle(Theme.inkTertiary) }
                    else if case .agent(let maker)? = model.whose(id), maker.lane != lane { MakerMark(maker: maker, size: 12, speaks: true) } else { Color.clear }
                }
                    .frame(width: SidebarMetrics.icon)
                Text(model.title(of: id)).font(.system(size: 13)).foregroundStyle(Theme.ink).lineLimit(1)
                Spacer(minLength: 6)
                if mark != .none { MarkIcon(mark: mark, maker: model.maker(of: id)) }
            }
            .padding(.leading, SidebarMetrics.iconStart).padding(.trailing, 8).frame(height: 26)
            .background(hovering ? AnyShapeStyle(Theme.selected) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
            .padding(.horizontal, 8)
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
        .help(activity.label).accessibilityValue(activity.label)
    }
}

/// The plain words along the bottom of the menu bar's window.
private struct FootButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Styled(configuration: configuration) }

    private struct Styled: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        var body: some View {
            configuration.label.font(.system(size: 13)).foregroundStyle(hovering ? AnyShapeStyle(Theme.ink) : AnyShapeStyle(Theme.inkSecondary))
                .padding(.horizontal, 8).frame(height: 28)
                .background(hovering && isEnabled ? AnyShapeStyle(Theme.hover) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .opacity(isEnabled ? 1 : 0.4).contentShape(Rectangle()).onHover { hovering = $0 }
        }
    }
}
