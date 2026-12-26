import SwiftUI
import AppKit
import LanesCore

/// Giving the task to several at once, in the list of models.
struct SeveralAgents {
    var isOn: Bool
    var count: Int
    var isFull: Bool { count >= AppModel.mostTogether }
    /// What it means where they'd work.
    var about: String
    let turn: (Bool) -> Void
    /// Those who had a task together here last time, to have them all again.
    var again: (makers: [Maker], names: String, take: () -> Void)?
}

/// Under the list of models: whether the task goes to one of them or to several. As tall either way: a
/// popover that's open doesn't grow with what's in it.
struct SeveralFoot: View {
    let several: SeveralAgents
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(Theme.line).frame(height: 1)
            Toggle(isOn: Binding(get: { several.isOn }, set: several.turn)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Several at once").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.ink)
                    Text(several.isOn && several.count < 2 ? "Tick up to \(AppModel.mostTogether). They all get the task at the same moment." : several.about)
                        .font(.system(size: 11.5)).foregroundStyle(Theme.inkSecondary).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).frame(minHeight: 28, alignment: .topLeading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(QuietToggleStyle()).accessibilityLabel("Several at once")
            .padding(.horizontal, 16).padding(.vertical, 10)
            if let again = several.again {
                Button(action: again.take) {
                    HStack(spacing: 8) {
                        MarkStack(makers: again.makers, size: 11)
                        Text(again.makers.count == 2 ? "Both again" : "All \(again.makers.count) again").font(.system(size: 12)).foregroundStyle(Theme.inkSecondary).lineLimit(1).truncationMode(.tail)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10).frame(height: 28).contentShape(Rectangle())
                }
                .buttonStyle(RowButtonStyle()).padding(.horizontal, 6).padding(.bottom, 6)
                .help("\(again.names) had a task together here last time").accessibilityLabel("Again with \(again.names)")
            }
        }
    }
}

/// A row that's filled under the pointer.
struct RowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Styled(configuration: configuration) }
    private struct Styled: View {
        let configuration: Configuration
        @State private var hovering = false
        var body: some View {
            configuration.label.background(hovering ? AnyShapeStyle(Theme.hover) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
                .opacity(configuration.isPressed ? 0.8 : 1).onHover { hovering = $0 }
        }
    }
}

/// Several agents' marks, a little over each other like cards in a hand.
struct MarkStack: View {
    let makers: [Maker]
    var size: CGFloat = 12
    var ground = Theme.surface

    var body: some View {
        HStack(spacing: -size * 0.28) {
            ForEach(Array(makers.enumerated()), id: \.offset) { index, maker in
                MakerMark(maker: maker, size: size).frame(width: size * 1.75, height: size * 1.75)
                    .background(maker.tint.opacity(0.14), in: Circle()).background(ground, in: Circle())
                    .overlay(Circle().strokeBorder(Theme.line, lineWidth: 1)).zIndex(Double(makers.count - index))
            }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(makers.map(\.name).formatted(.list(type: .and)))
    }
}

/// Who does it, under the start page's box, in the place where a chat has it: one agent with its model and
/// effort, or several, each with its own.
struct StartAgents: View {
    @Environment(AppModel.self) private var model
    @Bindable var start: StartDraft
    /// Who it is now: what was picked, or what's usual in the folder.
    let picks: [AgentPick]
    let folder: URL?
    let canCopy: Bool
    @State private var open = false

    var body: some View {
        let shown = open || start.choosing
        Group {
            if start.isSeveral, !picks.isEmpty {
                ViewThatFits(in: .horizontal) {
                    chips(.whole)
                    chips(.names)
                    chips(.marks)
                }
            } else {
                HStack(spacing: 0) {
                    if let pick = picks.first {
                        let name = model.model(for: pick)?.name
                        Button { open.toggle() } label: {
                            HStack(spacing: 6) {
                                if pick.maker != .claude || !model.makersShown.isEmpty { MakerMark(maker: pick.maker, size: 13) }
                                Text(name ?? (pick.maker == .claude && model.makersShown.isEmpty ? "Model" : pick.maker.name)).lineLimit(1)
                            }
                        }
                        .buttonStyle(ComposerButtonStyle(on: pick.model != nil || shown)).fixedSize()
                        .help("The agent and its model. Choose another, or several at once.").accessibilityLabel("Agent and model: \(pick.maker.name)\(name.map { ", " + $0 } ?? "")")
                        EffortMenu(pick: pick) { start.pick($0, at: 0, from: picks) }
                    }
                }
            }
        }
        .popover(isPresented: Binding(get: { open || start.choosing }, set: { open = $0; if !$0 { shut() } }), arrowEdge: .top) { list.environment(model) }
        .animation(.easeOut(duration: 0.16), value: start.isSeveral)
        .animation(.easeOut(duration: 0.16), value: picks)
    }

    private enum Room { case whole, names, marks }

    private func chips(_ room: Room) -> some View {
        HStack(spacing: 5) {
            ForEach(Array(picks.enumerated()), id: \.offset) { index, pick in
                AgentChip(pick: pick, name: room == .marks ? nil : room == .names ? model.name(of: pick, among: picks) : [pick.maker == .claude || model.model(for: pick) == nil ? pick.maker.name : nil, model.model(for: pick)?.name].compactMap { $0 }.joined(separator: " "), inCopy: canCopy && !start.onlyAnswers) {
                    start.pick($0, at: index, from: picks)
                } remove: {
                    start.picks = picks.enumerated().filter { $0.offset != index }.map(\.element)
                    if start.picks.count < 2 { start.isSeveral = false }
                }
                .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
            Button { open.toggle() } label: { Image(systemName: picks.count < AppModel.mostTogether ? "plus" : "slider.horizontal.3").font(.system(size: 11, weight: .medium)) }
                .buttonStyle(ComposerButtonStyle(on: open)).help("Choose who gets the task").accessibilityLabel("Choose who gets the task")
        }
        .fixedSize()
    }

    private func shut() { (open, start.choosing) = (false, false); if start.isSeveral, start.picks.count < 2 { start.isSeveral = false } }

    // MARK: The list

    private var list: some View {
        let several = start.isSeveral, claude = picks.first { $0.maker == .claude }?.account
        // Whose Claude it is is chosen beside the folder. Several at one task are several agents, never several of the person's accounts.
        let account = claude ?? folder.flatMap(model.lastAccount) ?? model.signedInAccounts.first?.id, sections = model.makerSections(for: nil).filter { $0.maker != .claude || $0.account?.id == account }.map { section in
            // Which one Claude Code uses by itself isn't always known here, and it can be chosen all the same.
            guard section.maker == .claude, model.model(for: AgentPick(account: account)) == nil else { return section }
            var section = section
            section.models.insert(MakerModel(id: "", name: "Usual", what: "The model your settings say"), at: 0)
            return section
        }
        return ModelList(sections: sections, isChosen: { section, one in picks.contains { isIt($0, section, one) } }, choose: { choose($0, $1) }, close: shut,
                         several: SeveralAgents(isOn: several, count: start.picks.count, about: about, turn: turn, again: again))
    }

    private var about: String {
        guard canCopy else { return "The same task for all of them, side by side." }
        return model.makersShown.isEmpty ? "Two or more of its models, each in its own copy. Compare, then keep one." : "Each in its own copy, on its own plan. Compare, then keep one."
    }

    private var again: (makers: [Maker], names: String, take: () -> Void)? {
        model.lastSeveral(in: folder).map { last in
            (last.map(\.maker), last.map { model.name(of: $0, among: last) }.formatted(.list(type: .and)), { start.picks = last; start.isSeveral = true; shut() })
        }
    }

    private func isIt(_ pick: AgentPick, _ section: MakerSection, _ one: MakerModel) -> Bool {
        guard pick.maker == section.maker, pick.maker != .claude || section.account?.id == pick.account else { return false }
        return (model.model(for: pick)?.id ?? "") == one.id
    }

    private func turn(_ on: Bool) {
        start.isSeveral = on
        // Whoever was chosen is the first of them; going back, the first of them stays.
        start.picks = on ? Array(picks.prefix(1)) : Array(picks.prefix(1))
        if on, let pick = start.picks.first, pick.model == nil { start.picks[0].model = model.model(for: pick)?.id }
    }

    private func choose(_ section: MakerSection, _ one: MakerModel) {
        // ⌘-click adds it, as in any list.
        if !start.isSeveral, NSApp.currentEvent?.modifierFlags.contains(.command) == true { turn(true) }
        let old = picks.first { $0.maker == section.maker }
        let pick = AgentPick(maker: section.maker, account: section.account?.id, model: one.id.isEmpty ? nil : one.id, mode: old?.mode)
        guard start.isSeveral else {
            start.picks = [pick]
            shut()
            return
        }
        if let index = start.picks.firstIndex(where: { isIt($0, section, one) }) { start.picks.remove(at: index) } else if start.picks.count < AppModel.mostTogether { start.picks.append(pick) }
    }
}

extension StartDraft {
    /// Changes how one of them is set. What was only usual is chosen from then on.
    func pick(_ pick: AgentPick, at index: Int, from shown: [AgentPick]) {
        var picks = shown
        guard picks.indices.contains(index) else { return }
        picks[index] = pick
        self.picks = picks
    }
}

/// One of several who get the task: whose it is and its model; a click opens how it's set.
private struct AgentChip: View {
    @Environment(AppModel.self) private var model
    let pick: AgentPick
    let name: String?
    let inCopy: Bool
    let change: (AgentPick) -> Void
    let remove: () -> Void
    @State private var hovering = false

    var body: some View {
        let efforts = model.model(for: pick)?.efforts ?? [], modes = model.modes(of: pick.maker), effort = pick.effort ?? model.usualEffort(for: pick), mode = inCopy ? model.modeInCopy(for: pick) : pick.mode ?? model.usualMode(for: pick)
        Menu {
            Section([pick.maker.name, model.model(for: pick)?.name].compactMap { $0 }.joined(separator: ", ")) {
                if !efforts.isEmpty {
                    Picker("Effort", selection: Binding(get: { effort }, set: { new in var pick = pick; pick.effort = new; change(pick) })) {
                        ForEach(efforts) { Text($0.name).tag(String?.some($0.id)) }
                    }
                    .pickerStyle(.menu)
                }
                if !modes.isEmpty {
                    Picker("How it acts", selection: Binding(get: { mode }, set: { new in var pick = pick; pick.mode = new; change(pick) })) {
                        ForEach(modes) { Text($0.name).tag(String?.some($0.id)) }
                    }
                    .pickerStyle(.menu)
                }
            }
            Divider()
            Button("Leave It Out", action: remove)
        } label: {
            HStack(spacing: 5) {
                MakerMark(maker: pick.maker, size: 12)
                if let name { Text(name).font(.system(size: 12)).foregroundStyle(Theme.ink).lineLimit(1) }
            }
            .padding(.horizontal, name == nil ? 6 : 8).frame(height: 24)
            .background(pick.maker.tint.opacity(hovering ? 0.2 : 0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().onHover { hovering = $0 }
        .help("\(name ?? pick.maker.name)\(effort.map { id in ", " + (efforts.first { $0.id == id }?.name.lowercased() ?? id) + " effort" } ?? ""). Click to change how it works, or leave it out.")
        .accessibilityLabel("\(pick.maker.name)\(model.model(for: pick).map { ", " + $0.name } ?? "")")
    }
}

/// How hard it thinks, in the program's own words. Nothing for a model without a choice.
private struct EffortMenu: View {
    @Environment(AppModel.self) private var model
    let pick: AgentPick
    let change: (AgentPick) -> Void

    var body: some View {
        // Claude's are the same for every model, so also when which one is usual isn't known.
        let efforts = model.model(for: pick)?.efforts ?? (pick.maker == .claude ? AppModel.claudeModels[0].efforts : []), usual = model.usualEffort(for: pick), now = pick.effort ?? usual
        if !efforts.isEmpty {
            Menu {
                Toggle(isOn: Binding(get: { pick.effort == nil }, set: { _ in set(nil) })) {
                    Text(efforts.first { $0.id == usual }.map { "Usual (\($0.name))" } ?? "Usual")
                    Text(pick.maker == .claude ? "What your settings say" : "What \(pick.maker.name) uses by itself")
                }
                Divider()
                ForEach(efforts) { effort in
                    Toggle(isOn: Binding(get: { pick.effort == effort.id }, set: { _ in set(effort.id) })) {
                        Text(effort.name)
                        if let what = effort.what ?? StartChoices.Effort(rawValue: effort.id)?.what { Text(what) }
                    }
                }
                Divider()
                Text("For this session only")
            } label: {
                let label = Text(efforts.first { $0.id == now }?.name ?? "Effort").lineLimit(1)
                if pick.effort == nil { label } else { label.foregroundStyle(Theme.ink) }
            }
            .modifier(QuietMenu()).help("How hard \(pick.maker.name) thinks in this session. More takes longer and uses more.").accessibilityLabel("Effort: \(efforts.first { $0.id == now }?.name ?? "usual")")
        }
    }

    private func set(_ effort: String?) { var pick = pick; pick.effort = effort; change(pick) }
}

/// How freely one agent acts in the new session: its own program's modes.
struct StartAgentMode: View {
    @Environment(AppModel.self) private var model
    let pick: AgentPick
    let change: (AgentPick) -> Void

    var body: some View {
        // The first of an agent's modes is the one it begins in by itself. Claude's own settings can say another, so there it's only said when it's known.
        let modes = model.modes(of: pick.maker), usual = model.usualMode(for: pick) ?? (pick.maker == .claude ? nil : modes.first?.id), now = modes.first { $0.id == pick.mode ?? usual }
        if !modes.isEmpty {
            Menu {
                Toggle(isOn: Binding(get: { pick.mode == nil }, set: { _ in set(nil) })) {
                    Text(modes.first { $0.id == usual }.map { "Usual (\($0.name))" } ?? "Usual")
                    Text(pick.maker == .claude ? "What your settings say" : "What \(pick.maker.name) starts with by itself")
                }
                Divider()
                ForEach(modes) { mode in
                    Toggle(isOn: Binding(get: { pick.mode == mode.id }, set: { _ in set(mode.id) })) {
                        Text(mode.name)
                        Text(mode.what)
                    }
                }
                Divider()
                Text("For this session only")
            } label: {
                let label = HStack(spacing: 5) {
                    Image(systemName: now?.kind.symbol ?? "hand.raised").font(.system(size: 11))
                    Text(now?.name ?? "Mode").lineLimit(1)
                }
                if now?.kind == .never { label.foregroundStyle(Theme.caution) } else if pick.mode != nil { label.foregroundStyle(Theme.ink) } else { label }
            }
            .modifier(QuietMenu()).help("How freely \(pick.maker.name) acts\(now.map { ". \($0.name): \($0.what)" } ?? "")").accessibilityLabel("Mode: \(now?.name ?? "usual")")
        }
    }

    private func set(_ mode: String?) { var pick = pick; pick.mode = mode; change(pick) }
}

/// Where several work: each in a copy of its own, or in the folder, to work or only to answer.
struct SeveralPlaceMenu: View {
    @Bindable var start: StartDraft
    let canCopy: Bool
    let branch: String?

    var body: some View {
        let copies = canCopy && !start.onlyAnswers
        Menu {
            if canCopy {
                Toggle(isOn: Binding(get: { copies && start.copy != .fresh }, set: { _ in (start.copy, start.onlyAnswers) = (.head, false) })) {
                    Text("Each in its own copy, from \(branch ?? "what's here")")
                    Text("With what's committed here now")
                }
                Toggle(isOn: Binding(get: { copies && start.copy == .fresh }, set: { _ in (start.copy, start.onlyAnswers) = (.fresh, false) })) {
                    Text("Each in its own copy, from the main branch")
                    Text("As it is online")
                }
                Divider()
            } else {
                Toggle(isOn: Binding(get: { !start.onlyAnswers }, set: { _ in start.onlyAnswers = false })) {
                    Text("All in this folder")
                    Text("They can overwrite each other's changes")
                }
            }
            Toggle(isOn: Binding(get: { start.onlyAnswers }, set: { _ in start.onlyAnswers = true })) {
                Text("Only answers")
                Text("They look around and answer. Nothing is changed")
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: start.onlyAnswers ? "text.bubble" : copies ? "square.on.square" : "folder").font(.system(size: 11))
                Text(start.onlyAnswers ? "Only answers" : copies ? "Own copies" : "Same folder").lineLimit(1)
            }
            .foregroundStyle(Theme.ink)
        }
        .modifier(QuietMenu())
        .help(start.onlyAnswers ? "They look around and answer, and change nothing" : copies ? "Each works in a separate copy of the project (a git worktree) on a new branch" : "They all work in the same folder")
        .accessibilityLabel(start.onlyAnswers ? "They only answer" : copies ? "Each in its own copy of the project" : "All in the same folder")
    }
}

/// While the copies are made: whose is ready. It's quick, except in a very large project.
struct GettingReady: View {
    let preparing: Together.Preparing
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 10) {
            ForEach(Array(preparing.picks.enumerated()), id: \.offset) { index, pick in
                let ready = preparing.ready.contains(index)
                MakerMark(maker: pick.maker, size: 15).opacity(ready ? 1 : 0.35).scaleEffect(ready || reduceMotion ? 1 : 0.86)
                    .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.35, bounce: 0.35), value: ready)
            }
            Text(preparing.picks.count == 1 ? "Making its copy of \((preparing.folder as NSString).lastPathComponent)…" : "Making each a copy of \((preparing.folder as NSString).lastPathComponent)…")
                .font(.system(size: 12.5)).foregroundStyle(Theme.inkSecondary)
        }
        .frame(maxWidth: .infinity).padding(.top, 14)
        .accessibilityElement(children: .combine)
    }
}
