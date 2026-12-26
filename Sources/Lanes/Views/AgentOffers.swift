import SwiftUI
import LanesCore

/// Codex, Grok and Gemini, for whoever wants them: one quiet line with their marks, and a row for each
/// once it's opened. Where accounts are added, and on the first page.
struct AgentOffers: View {
    @Environment(AppModel.self) private var model
    /// On the first page: over it, so that nothing there moves, and one that's ready can begin there.
    var first = false
    /// On the first page: the one its main button starts already.
    var leads: Maker?
    @State private var open = false

    var body: some View {
        // On the first page, the ones that are ready are a click from starting.
        let ready = first ? Maker.others.filter { model.preferences[$0].on && model.crew.status($0).isReady } : []
        let offered = Maker.others.filter { first ? !ready.contains($0) : !model.makersShown.contains($0) }
        HStack(spacing: 4) {
            ForEach(ready.filter { $0 != leads }) { maker in
                Button { model.openNewSession(accountId: maker.lane) } label: { HStack(spacing: 7) { MakerMark(maker: maker, size: 13); Text("Start with \(maker.name)") } }
                    .buttonStyle(ComposerButtonStyle()).help("A new session with \(maker.name)")
            }
            if !offered.isEmpty { adding(offered) }
        }
    }

    private func adding(_ offered: [Maker]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { withAnimation(.easeOut(duration: 0.15)) { open.toggle() } } label: {
                HStack(spacing: 9) {
                    HStack(spacing: 5) { ForEach(offered) { MakerMark(maker: $0, size: 13) } }
                    Text("Add another agent")
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).rotationEffect(.degrees(open ? 90 : 0)).accessibilityHidden(true)
                }
            }
            .buttonStyle(ComposerButtonStyle()).padding(.leading, first ? 0 : -7)
            .help(offered.map(\.name).joined(separator: ", ")).accessibilityLabel("Add another agent: \(offered.map(\.name).joined(separator: ", "))")
            .popover(isPresented: Binding(get: { first && open }, set: { if first { open = $0 } }), arrowEdge: .top) {
                rows(offered) { open = false }.frame(width: 360).background(Rectangle().fill(Theme.surface).padding(-40)).environment(model)
            }
            if open, !first { RowGroup { rows(offered) {} }.transition(.opacity) }
        }
    }

    private func rows(_ offered: [Maker], done: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(offered) { maker in
                if maker != offered.first { RowLine() }
                AgentOffer(maker: maker, first: first, done: done)
            }
        }
    }
}

/// One of them: how far it is from being used here, and the one thing to do about that.
private struct AgentOffer: View {
    @Environment(AppModel.self) private var model
    let maker: Maker
    let first: Bool
    /// It leads somewhere else in the window.
    let done: () -> Void

    var body: some View {
        let status = model.crew.status(maker), state = AgentState(status), on = model.preferences[maker].on
        HStack(spacing: 12) {
            MakerBadge(maker: maker, size: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(maker.name).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.ink)
                Text(on ? words(state, status) : "Turned off").font(.system(size: 12)).foregroundStyle(Theme.inkSecondary).lineLimit(1).truncationMode(.tail)
            }
            Spacer(minLength: 8)
            if !on {
                Button("Turn on") { model.setMaker(maker, on: true) }.buttonStyle(QuietButtonStyle(compact: true))
            } else {
                switch state {
                case .looking: Spinner(quiet: true)
                case .signedOut: Button("Sign in…") { done(); model.runMaker(maker, .signIn) }.buttonStyle(QuietButtonStyle(compact: true)).help("Its own sign-in, in your browser")
                case .ready where first: Button("Start") { done(); model.openNewSession(accountId: maker.lane) }.buttonStyle(QuietButtonStyle(compact: true)).help("A new session with \(maker.name)")
                case .missing, .tooOld, .silent, .ready:
                    Button(state == .missing ? "Get it…" : "See…") { done(); model.openSettings(maker: maker) }.buttonStyle(QuietButtonStyle(compact: true)).help("Opens \(maker.name) in Settings")
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .accessibilityElement(children: .contain).accessibilityLabel(maker.name)
    }

    private func words(_ state: AgentState, _ status: MakerStatus) -> String {
        switch state {
        case .looking: "Looking for it on this Mac"
        case .missing: "By \(maker.company). Not on this Mac yet"
        case .tooOld: "On this Mac, but needs an update"
        case .silent: "On this Mac, but it didn't answer"
        case .signedOut: "On this Mac, not signed in"
        case .ready: "Signed in" + (status.check.plan.map { " · \($0)" } ?? "")
        }
    }
}

/// An agent the person uses, among their accounts: its mark and name, its plan and what's running,
/// what's left of its limit. Signed out, it offers that right there.
struct AgentSummaryRow: View {
    @Environment(AppModel.self) private var model
    let maker: Maker
    @State private var hovering = false

    var body: some View {
        let status = model.crew.status(maker), state = AgentState(status), running = model.crew.open.filter { $0.maker == maker }.count
        HStack(spacing: 12) {
            Button { model.openSettings(maker: maker) } label: {
                HStack(spacing: 12) {
                    // Its mark stands where an account's dot does.
                    MakerMark(maker: maker, size: 13).frame(width: 8)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(maker.name).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.ink).lineLimit(1)
                        Text(state.words(status) + (running == 0 ? "" : " · \(running) running")).font(.system(size: 12))
                            .foregroundStyle(state == .ready || state == .looking ? AnyShapeStyle(Theme.inkSecondary) : AnyShapeStyle(Theme.caution)).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    if state == .ready, let low = status.check.lowest {
                        Text(low.leftWords).font(.system(size: 12)).monospacedDigit()
                            .foregroundStyle(low.left <= 10 ? AnyShapeStyle(Theme.danger) : AnyShapeStyle(Theme.inkTertiary)).help(low.name)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("\(maker.name)'s settings")
            if state == .signedOut { Button("Sign in…") { model.runMaker(maker, .signIn) }.buttonStyle(QuietButtonStyle(compact: true)) }
            Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.inkTertiary)
        }
        .padding(.horizontal, 12).frame(height: 52)
        .background(hovering ? AnyShapeStyle(Theme.hover) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
        .onHover { hovering = $0 }
    }
}

extension AgentState {
    /// How it is, beside its name in a list.
    func words(_ status: MakerStatus) -> String {
        switch self {
        case .looking: "Looking for it"
        case .missing: "Not on this Mac any more"
        case .tooOld: "Needs an update"
        case .silent: "Didn't answer"
        case .signedOut: "Not signed in"
        case .ready: "Signed in" + (status.check.plan.map { " · \($0)" } ?? "")
        }
    }
}
