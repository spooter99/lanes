import SwiftUI
import AppKit
import LanesCore

/// An agent's mark in a ring that says how it's doing: it turns while the agent works, closes when it's
/// done, and shows a sign of its own when something else is the matter.
struct SeatMark: View {
    let maker: Maker
    let state: SeatState
    var size: CGFloat = 22
    @Environment(\.self) private var environment
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let line = max(1.25, size / 15)
        ZStack {
            Circle().fill(maker.tint.opacity(0.1))
            Circle().strokeBorder(Theme.line, lineWidth: 1)
            switch state {
            case .working, .starting:
                if reduceMotion { Circle().trim(from: 0, to: 0.7).stroke(maker.tint, style: StrokeStyle(lineWidth: line, lineCap: .round)).padding(line / 2) } else {
                    TurningArc(color: NSColor(maker.tint.resolve(in: environment)), line: line).opacity(state == .starting ? 0.45 : 1)
                }
            case .done: Circle().strokeBorder(maker.tint, lineWidth: line)
            case .asks, .signedOut: Circle().strokeBorder(Theme.caution, lineWidth: line)
            case .stopped, .failed, .cut, .unsent: EmptyView()
            }
            MakerMark(maker: maker, size: (size * 0.5).rounded()).opacity([.stopped, .cut, .unsent].contains(state) ? 0.55 : 1)
        }
        .frame(width: size, height: size)
        .overlay(alignment: .bottomTrailing) {
            if let (symbol, tint) = sign {
                Image(systemName: symbol).font(.system(size: size * 0.42, weight: .bold)).symbolRenderingMode(.palette)
                    .foregroundStyle(AnyShapeStyle(Theme.canvasSolid), AnyShapeStyle(tint)).background(Circle().fill(Theme.canvasSolid).padding(-1))
                    .offset(x: size * 0.14, y: size * 0.12).transition(.scale(scale: 0.4).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .spring(duration: 0.4, bounce: 0.4), value: state)
        .accessibilityElement(children: .ignore).accessibilityLabel("\(maker.name): \(state.words)")
    }

    private var sign: (String, Theme.Adaptive)? {
        switch state {
        case .done: ("checkmark.circle.fill", Theme.good)
        case .asks("Has a question"): ("questionmark.circle.fill", Theme.caution)
        case .asks, .signedOut: ("exclamationmark.circle.fill", Theme.caution)
        case .failed: ("xmark.circle.fill", Theme.danger)
        case .stopped, .cut: ("pause.circle.fill", Theme.inkTertiary)
        case .working, .starting, .unsent: nil
        }
    }
}

/// Over a task's conversations: what the task is, who's at it, how each is doing, and the way to their results.
struct TogetherBar: View {
    @Environment(AppModel.self) private var model
    @Environment(\.barInset) private var inset
    let run: TogetherRun
    @State private var showsTask = false

    var body: some View {
        let seats = model.shown(seats: run), settled = model.isSettled(run), comparing = model.together.comparing == run.id
        HStack(spacing: 10) {
            // The task keeps some room of its own; what goes with each agent's mark is what gives way.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { title.frame(idealWidth: 220); chips(seats, times: true, names: true) }
                HStack(spacing: 10) { title.frame(idealWidth: 170); chips(seats, times: false, names: true) }
                HStack(spacing: 10) { title; chips(seats, times: false, names: false) }
            }
            .layoutPriority(1)
            Spacer(minLength: 4)
            if !comparing, model.open(seats: run).contains(where: { !model.selectedSessions.contains($0.id) }) {
                Button { model.showTogether(run.id) } label: { Image(systemName: "square.split.2x1") }.buttonStyle(BarButtonStyle())
                    .help("Show all of them side by side").accessibilityLabel("Show all of them side by side")
            }
            if settled, !comparing {
                Button { model.compare(run.id) } label: { Text(results(seats)) }.buttonStyle(PrimaryButtonStyle()).fixedSize()
                    .help(seats.count > 1 ? "What each of them did, side by side (⌃⌘C)" : "What it changed (⌃⌘C)")
                    .transition(.opacity.combined(with: .scale(scale: 0.94)))
            } else {
                QuietSwitch(choices: [(false, seats.count > 1 ? "Chats" : "Chat"), (true, results(seats))], selection: Binding(get: { comparing }, set: { $0 ? model.compare(run.id) : model.showTogether(run.id) })).fixedSize()
            }
            Menu { TogetherMenu(run: run) } label: { Image(systemName: "ellipsis") }
                .menuStyle(.button).buttonStyle(BarButtonStyle()).menuIndicator(.hidden).fixedSize().help("More").accessibilityLabel("More for this task")
        }
        .padding(.leading, inset > 0 ? inset : 16).padding(.trailing, 8)
        .frame(height: Theme.barHeight)
        .background { WindowDragArea() }
        .animation(.easeOut(duration: 0.2), value: settled)
        .accessibilityElement(children: .contain).accessibilityLabel("The task: \(run.task)")
    }

    private var title: some View {
        Button { showsTask.toggle() } label: {
            Text(Redaction.text(run.task.split(whereSeparator: \.isNewline).first.map(String.init) ?? run.task)).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.tail)
        }
        .buttonStyle(.plain).help("Read the whole task").layoutPriority(-1)
        .popover(isPresented: $showsTask, arrowEdge: .bottom) { TaskCard(run: run).environment(model) }
    }

    private func results(_ seats: [TogetherRun.Seat]) -> String { seats.count > 1 ? "Compare" : "Result" }

    private func chips(_ seats: [TogetherRun.Seat], times: Bool, names: Bool) -> some View {
        HStack(spacing: names ? 2 : 6) { ForEach(seats) { SeatChip(run: run, seat: $0, showsTime: times, showsName: names) } }.fixedSize()
    }
}

/// One agent on that bar. A click goes to its conversation, or to its card while results are compared.
private struct SeatChip: View {
    @Environment(AppModel.self) private var model
    let run: TogetherRun
    let seat: TogetherRun.Seat
    let showsTime: Bool
    let showsName: Bool
    @State private var hovering = false

    var body: some View {
        let state = model.state(seat), name = model.name(of: seat, in: run)
        // In a small window one of them shows at a time: this one.
        let isShown = model.together.oneAtATime && model.together.comparing == nil && model.focusedPane == seat.id
        Button {
            if model.together.comparing == run.id || seat.problem != nil {
                if model.together.comparing == nil { model.compare(run.id) }
                withAnimation(.easeOut(duration: 0.15)) { model.together.chosen[run.id] = seat.id }
            } else if model.selectedSessions.contains(seat.id) { model.goTo(seat.id) } else { model.showTogether(run.id); model.focus(seat.id) }
        } label: {
            HStack(spacing: 7) {
                SeatMark(maker: seat.pick.maker, state: state)
                if showsName {
                    Text(name).font(.system(size: 12.5)).foregroundStyle(Theme.ink)
                    if showsTime { SeatTime(seat: seat, state: state).font(.system(size: 12)) }
                }
            }
            .lineLimit(1)
            .padding(.leading, showsName ? 5 : isShown ? 4 : 0).padding(.trailing, showsName ? 8 : isShown ? 4 : 0).frame(height: 30)
            .background(isShown ? AnyShapeStyle(Theme.selected) : hovering && showsName ? AnyShapeStyle(Theme.hover) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
        .help(help(state, name)).accessibilityLabel("\(name): \(state.words)").accessibilityAddTraits(isShown ? .isSelected : [])
    }

    private func help(_ state: SeatState, _ name: String) -> String {
        if case .failed(let words) = state { return "\(name) couldn't finish. \(words)" }
        return "\(name). \(state.words)" + (seat.hasBegun ? ", \(ShortDuration.words(model.took(seat)))" : "")
    }
}

/// How long it has been at it, or what's the matter.
struct SeatTime: View {
    @Environment(AppModel.self) private var model
    let seat: TogetherRun.Seat
    let state: SeatState

    var body: some View {
        switch state {
        case .working:
            TimelineView(.periodic(from: seat.since ?? .now, by: 1)) { moment in time(moment.date) }
        case .done: time(.now)
        case .asks, .signedOut: Text(state.words).foregroundStyle(Theme.caution)
        case .failed: Text("Failed").foregroundStyle(Theme.danger)
        case .cut: Text("Interrupted").foregroundStyle(Theme.inkSecondary)
        case .starting, .stopped, .unsent: Text(state.words).foregroundStyle(Theme.inkTertiary)
        }
    }

    private func time(_ now: Date) -> some View { Text(ShortDuration.words(model.took(seat, at: now))).monospacedDigit().foregroundStyle(Theme.inkTertiary) }
}

/// The whole task, where they work, and what's worth knowing about their copies.
private struct TaskCard: View {
    @Environment(AppModel.self) private var model
    let run: TogetherRun

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView { Text(Redaction.text(run.task)).font(.system(size: 13.5)).lineSpacing(3).foregroundStyle(Theme.ink).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                .frame(maxHeight: 260).fixedSize(horizontal: false, vertical: true)
            Rectangle().fill(Theme.line).frame(height: 1)
            VStack(alignment: .leading, spacing: 5) {
                Text(TogetherText.place(run)).foregroundStyle(Theme.inkSecondary)
                ForEach(TogetherText.notes(run), id: \.self) { Text($0).foregroundStyle(Theme.inkSecondary) }
            }
            .font(.system(size: 12)).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
        }
        .padding(16).frame(width: 380, alignment: .leading)
        .background(Rectangle().fill(Theme.surface).padding(-40))
    }
}

/// What can be done with the whole task.
struct TogetherMenu: View {
    @Environment(AppModel.self) private var model
    let run: TogetherRun

    var body: some View {
        let seats = model.open(seats: run), copies = seats.filter(\.hasCopy), cut = seats.filter { model.state($0) == .cut || model.state($0) == .unsent }
        if seats.contains(where: { model.state($0).isUnderWay }) { Button(seats.count > 1 ? "Stop All of Them" : "Stop") { model.stopAll(run) } }
        if !cut.isEmpty { Button("Carry On") { cut.forEach(model.carryOn) } }
        if seats.count > 1 { Menu("Mix Them") { MixChoices(run: run) } }
        if !copies.isEmpty {
            Menu("Show Its Copy in Finder") {
                ForEach(copies) { seat in Button(model.name(of: seat, in: run)) { if let folder = model.ownCopy(of: seat.id) { OpenIn.finder(folder) } } }
            }
            Divider()
            Button(copies.count == 1 ? "Remove Its Copy…" : "Remove All Their Copies…") { model.compare(run.id); Task { await model.leave(copies, of: run) } }
                .disabled(seats.contains { model.state($0).isUnderWay })
        }
    }
}

/// Who takes the best of each.
struct MixChoices: View {
    @Environment(AppModel.self) private var model
    let run: TogetherRun

    var body: some View {
        ForEach(model.open(seats: run)) { seat in
            Button { Task { await model.mix(run, into: seat.id) } } label: { Text("\(model.name(of: seat, in: run)) takes the best of each"); Text("You read the message over before it goes") }
                .disabled(model.state(seat).isUnderWay || run.place == .copies && !seat.hasCopy)
        }
    }
}

enum TogetherText {
    static func place(_ run: TogetherRun) -> String {
        let folder = (run.folder as NSString).lastPathComponent, one = run.seats.count == 1
        switch run.place {
        case .copies: return one ? "In its own copy of \(folder). The project itself isn't touched until you keep the result." : "Each in its own copy of \(folder). The project itself isn't touched until you keep one."
        case .folder: return "All in \(folder) itself, so they can overwrite each other's changes."
        case .answers: return "They look around \(folder) and answer. Nothing is changed."
        }
    }

    /// What's true of every copy is said once.
    static func notes(_ run: TogetherRun) -> [String] {
        run.seats.compactMap(\.copy).flatMap(\.notes).map(\.words).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }
}

/// In place of a pane's title when several share a task: whose pane it is, and with which model.
struct SeatName: View {
    @Environment(AppModel.self) private var model
    let seat: TogetherRun.Seat

    var body: some View {
        // How it's doing is on the bar over all of them.
        let maker = model.maker(of: seat.id)
        HStack(spacing: 7) {
            MakerMark(maker: maker, size: 13)
            Text(maker.name).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.ink)
            if let name = model.modelName(of: seat) { Text(name).font(.system(size: 12.5)).foregroundStyle(Theme.inkSecondary).truncationMode(.tail) }
        }
        .lineLimit(1).help(model.title(of: seat.id))
    }
}

extension AppModel {
    /// The model it really runs with, once its program says so; until then the one that was chosen.
    func modelName(of seat: TogetherRun.Seat) -> String? {
        let maker = maker(of: seat.id), chosen = seat.pick.maker == maker ? model(for: seat.pick)?.name : nil
        if maker == .claude { return reports[seat.id]?.model ?? chosen }
        let id = crew.sessions[seat.id]?.model ?? record(seat.id)?.model
        return models(of: maker).first { $0.id == id }?.name ?? chosen ?? id
    }
}

/// A pane comes in after the one before it: the task goes out to all of them.
struct Lands: ViewModifier {
    let index: Int
    /// Only when the task has just been given.
    let isNew: Bool
    @State private var landed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let waits = isNew && !landed && !reduceMotion
        content.opacity(waits ? 0 : 1).offset(y: waits ? 18 : 0)
            .onAppear { withAnimation(.spring(duration: 0.5, bounce: 0.18).delay(Double(index) * 0.08)) { landed = true } }
    }
}
