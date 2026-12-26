import SwiftUI
import AppKit
import LanesCore

/// One maker's models, for one of its accounts, and whether they can be used now.
struct MakerSection: Identifiable, Equatable {
    enum State: Equatable { case ready, signedOut, missing }
    let maker: Maker
    /// Claude's; the others have one sign-in each.
    var account: Account?
    var state = State.ready
    /// The plan or the account, beside the name.
    var note: String?
    var models: [MakerModel] = []

    var id: String { maker.rawValue + (account?.id.uuidString ?? "") }
}

extension AppModel {
    /// Claude's models the way Lanes offers them everywhere: Claude Code's names for its newest.
    static let claudeModels: [MakerModel] = {
        let efforts = StartChoices.Effort.allCases.map { MakerModel.Effort(id: $0.rawValue, name: $0.title) }
        return ClaudeFamily.all.map { MakerModel(id: $0.id, name: $0.name, what: $0.what, efforts: efforts) }
    }()

    /// Everyone who could take a conversation, or start one. Claude's conversations stay with their account.
    func makerSections(for record: SessionRecord?) -> [MakerSection] {
        let accounts = record.flatMap(claudeHome).map { home in self.accounts.filter { $0.id == home } } ?? signedInAccounts
        let several = accounts.count > 1 || self.accounts.count > 1
        var out = accounts.map { account in MakerSection(maker: .claude, account: account, note: several ? displayName(account) : status(account.id).auth?.planName, models: Self.claudeModels) }
        let others = Maker.others.filter { preferences[$0].on }.map { maker in
            let status = crew.status(maker)
            return MakerSection(maker: maker, state: status.program == nil ? .missing : status.check.signedIn == false ? .signedOut : .ready, note: status.check.plan, models: status.check.models)
        }
        // The ones that can be used first; whoever has the conversation, at the top.
        let has = record?.maker ?? .claude
        out += others.filter { $0.state == .ready } + others.filter { $0.state == .signedOut } + others.filter { $0.state == .missing && crew.status($0.maker).looked }
        return out.filter { $0.maker == has } + out.filter { $0.maker != has }
    }

    var signedInAccounts: [Account] { accounts.filter { status($0.id).auth?.loggedIn == true } }
}

/// Every model of every agent, in one list. The arrow keys and Return work, and so does typing a name.
struct ModelList: View {
    @Environment(AppModel.self) private var model
    let sections: [MakerSection]
    /// What's used now: a tick beside it.
    let isChosen: (MakerSection, MakerModel) -> Bool
    let choose: (MakerSection, MakerModel) -> Void
    /// There's a conversation going on: whoever isn't the first here would take it over, which is said once, over them.
    var takesOver = false
    /// At the foot of Claude's part.
    var more: (() -> Void)?
    var close: () -> Void = {}
    /// Where a task can go to several at once: then a row is ticked or not, and the list stays open.
    var several: SeveralAgents?
    @State private var query = ""
    @State private var at: String?
    @FocusState private var typing: Bool

    private struct Row: Identifiable { let section: MakerSection, model: MakerModel; var id: String { section.id + "/" + model.id } }

    private var found: [MakerSection] {
        let wanted = query.trimmingCharacters(in: .whitespaces)
        guard !wanted.isEmpty else { return sections }
        return sections.compactMap { section in
            var section = section
            // "codex" finds all of Codex's.
            if FuzzyMatch.score(wanted, in: section.maker.name) == nil, FuzzyMatch.score(wanted, in: section.maker.company) == nil {
                section.models = section.models.filter { FuzzyMatch.score(wanted, in: $0.name) != nil }
                if section.models.isEmpty { return nil }
            }
            return section
        }
    }

    var body: some View {
        let all = found, shown = all.filter { $0.state != .missing }, missing = all.filter { $0.state == .missing }.map(\.maker)
        let rows = shown.flatMap { section in section.state == .ready ? section.models.map { Row(section: section, model: $0) } : [] }
        let others = takesOver ? shown.first { $0.maker != sections.first?.maker }?.id : nil
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").font(.system(size: 11.5)).foregroundStyle(Theme.inkTertiary)
                TextField("", text: $query).prompt("Find a model", shown: query.isEmpty).textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(Theme.ink).focused($typing)
                    .onSubmit { if let row = rows.first(where: { $0.id == at }) ?? (query.isEmpty ? nil : rows.first) { choose(row.section, row.model) } }
                if let several, several.isOn, several.count > 1 {
                    Button("Done", action: close).buttonStyle(QuietButtonStyle(compact: true)).keyboardShortcut(.defaultAction).padding(.trailing, -4).transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.15), value: several?.count)
            .padding(.horizontal, 14).frame(height: 38)
            Rectangle().fill(Theme.line).frame(height: 1)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(shown) { section in
                            if section.id == others { Text("Another agent takes over with your next message").font(.system(size: 11.5)).foregroundStyle(Theme.inkSecondary).padding(.horizontal, 10).padding(.top, 12) }
                            heading(section, first: section.id == shown.first?.id)
                            switch section.state {
                            case .ready:
                                ForEach(section.models) { one in
                                    let id = section.id + "/" + one.id
                                    let chosen = isChosen(section, one)
                                    ModelRow(model: one, chosen: chosen, at: at == id, ticks: several?.isOn == true, isFull: several?.isFull == true && !chosen) { choose(section, one) }.id(id)
                                        .onHover { if $0 { at = id } else if at == id { at = nil } }
                                }
                                if section.models.isEmpty { Text("Its models show here once it has said which there are.").font(.system(size: 12)).foregroundStyle(Theme.inkTertiary).padding(.horizontal, 10).padding(.bottom, 6) }
                                if section.maker == .claude, let more, query.isEmpty { Button("More of Claude's models…", action: more).buttonStyle(QuietLinkStyle()).padding(.horizontal, 10).padding(.vertical, 5) }
                            case .signedOut, .missing: EmptyView()
                            }
                        }
                        if !missing.isEmpty { notHere(missing).padding(.top, shown.isEmpty ? 0 : 8) }
                        if all.isEmpty { Text("No model by that name").font(.system(size: 13)).foregroundStyle(Theme.inkTertiary).frame(maxWidth: .infinity).padding(.vertical, 24) }
                    }
                    .padding(.horizontal, 6).padding(.vertical, 8)
                }
                .frame(maxHeight: 560)
                .fixedSize(horizontal: false, vertical: true)
                .onChange(of: at) { _, id in if let id, moved { proxy.scrollTo(id); moved = false } }
            }
            if let several { SeveralFoot(several: several, close: close) }
        }
        .frame(width: 340)
        .background(Rectangle().fill(Theme.surface).padding(-40))
        .onAppear { typing = true }
        .task { for maker in Maker.others { await model.checkMaker(maker, olderThan: 300) } }
        .onChange(of: query) { at = nil }
        .onKeyPress(.downArrow) { step(1, rows); return .handled }
        .onKeyPress(.upArrow) { step(-1, rows); return .handled }
        .onKeyPress(.escape) { close(); return .handled }
    }

    @State private var moved = false

    private func step(_ by: Int, _ rows: [Row]) {
        guard !rows.isEmpty else { return }
        let now = rows.firstIndex { $0.id == at } ?? rows.firstIndex { isChosen($0.section, $0.model) }.map { at == nil ? $0 - by : $0 }
        moved = true
        at = rows[((now ?? (by > 0 ? -1 : 0)) + by + rows.count) % rows.count].id
    }

    private func heading(_ section: MakerSection, first: Bool) -> some View {
        HStack(spacing: 7) {
            MakerMark(maker: section.maker, size: 13)
            Text(section.maker.name).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.ink)
            Text(section.note ?? section.maker.company).font(.system(size: 12)).foregroundStyle(Theme.inkTertiary).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 6)
            if section.state == .signedOut { Button("Sign in…") { close(); model.runMaker(section.maker, .signIn) }.buttonStyle(QuietButtonStyle(compact: true)).help("Opens \(section.maker.program)'s own sign-in in your browser") }
        }
        .frame(minHeight: 26).padding(.horizontal, 10).padding(.top, first ? 0 : 8)
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
    }

    /// The agents that aren't on this Mac: one quiet row for all of them.
    private func notHere(_ makers: [Maker]) -> some View {
        Button { close(); if makers.count == 1 { model.openSettings(maker: makers[0]) } else { model.openSettings(.agents) } } label: {
            HStack(spacing: 7) {
                ForEach(makers) { MakerMark(maker: $0, size: 13) }
                Text(makers.count == 1 ? "Add \(makers[0].name)…" : "Add another agent…").font(.system(size: 12.5)).foregroundStyle(Theme.inkSecondary).padding(.leading, 1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).frame(height: 28).contentShape(Rectangle())
        }
        .buttonStyle(RowButtonStyle()).help("Settings shows how to get \(makers.map(\.name).formatted(.list(type: .or)))")
        .accessibilityLabel("Add another agent: \(makers.map(\.name).joined(separator: ", "))")
    }
}

private struct ModelRow: View {
    let model: MakerModel
    let chosen: Bool
    let at: Bool
    /// One of several that can be ticked, and no more of them can be.
    var ticks = false
    var isFull = false
    let pick: () -> Void

    var body: some View {
        Button(action: pick) {
            HStack(spacing: 8) {
                if ticks {
                    Image(systemName: chosen ? "checkmark.square.fill" : "square").font(.system(size: 14)).foregroundStyle(chosen ? AnyShapeStyle(Theme.ink) : AnyShapeStyle(Theme.inkTertiary))
                        .contentTransition(.symbolEffect(.replace)).transition(.opacity)
                }
                // On one line, so that every agent's models are in view at once. The whole of it is in the tooltip.
                Text(model.name).font(.system(size: 13)).foregroundStyle(Theme.ink).lineLimit(1).layoutPriority(1)
                if let what = model.what, !what.isEmpty { Text(what.hasSuffix(".") ? String(what.dropLast()) : what).font(.system(size: 11.5)).foregroundStyle(Theme.inkTertiary).lineLimit(1).truncationMode(.tail) }
                Spacer(minLength: 4)
                if chosen, !ticks { Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.ink) }
            }
            .padding(.horizontal, 10).frame(height: 27)
            .background(at ? AnyShapeStyle(Theme.hover) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
            .opacity(isFull ? 0.45 : 1).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(isFull).help(isFull ? "Up to \(AppModel.mostTogether) can have it at once" : model.what ?? model.name)
        .accessibilityLabel(model.name).accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// Who has the conversation and with which model, under the writing box. A click lists every agent's
/// models: another agent's takes over with the next message.
struct ModelButton: View {
    @Environment(AppModel.self) private var model
    let chat: ChatStore
    let compact: Bool
    /// Claude Code can be told now.
    let ready: Bool
    @State private var open = false

    var body: some View {
        let id = chat.id, record = model.record(id), maker = record?.maker ?? .claude
        let shown = model.holder(of: id), name = name(record, maker)
        Button { open.toggle() } label: {
            HStack(spacing: 6) {
                if shown != .claude || !model.makersShown.isEmpty { MakerMark(maker: shown, size: 13) }
                Text(name ?? shown.name).lineLimit(1)
            }
        }
        .buttonStyle(ComposerButtonStyle(on: chat.next != nil)).fixedSize()
        .help("The agent and its model. Choose another.").accessibilityLabel("Agent and model: \(shown.name)\(name.map { ", " + $0 } ?? "")")
        .popover(isPresented: Binding(get: { open || chat.choosing }, set: { open = $0; if !$0 { chat.choosing = false } }), arrowEdge: .top) {
            ModelList(sections: model.makerSections(for: record), isChosen: { chosen($0, $1, record, maker) }, choose: { pick($0, $1, maker) },
                      takesOver: !chat.isEmpty, more: maker == .claude && ready ? { shut(); model.sendCommand("/model", to: id) } : nil, close: shut)
                .environment(model)
        }
    }

    private func shut() { open = false; chat.choosing = false }

    /// The one that takes over, chosen or on its way.
    private var coming: MakerChoice? { chat.next ?? (model.crew.handing.contains(chat.id) ? chat.passing.last { $0.to != nil }?.to : nil) }

    private func name(_ record: SessionRecord?, _ maker: Maker) -> String? {
        if let next = coming {
            if next.maker == .claude { return next.model.map(ClaudeFamily.name) }
            return model.crew.status(next.maker).check.models.first { $0.id == next.model }?.name ?? next.model
        }
        if maker == .claude { return model.reports[chat.id]?.model }
        let session = model.crew.sessions[chat.id], id = session?.model ?? record?.model
        let list = session?.models.isEmpty == false ? session!.models : model.crew.status(maker).check.models
        return (id == nil ? list.first(where: \.isDefault) : list.first { $0.id == id })?.name ?? id
    }

    private func chosen(_ section: MakerSection, _ one: MakerModel, _ record: SessionRecord?, _ maker: Maker) -> Bool {
        if let next = coming { return next.maker == section.maker && next.model == one.id && (next.account == nil || next.account == section.account?.id) }
        guard section.maker == maker else { return false }
        if maker == .claude { return model.reports[chat.id]?.model?.localizedCaseInsensitiveContains(one.name) == true }
        return (model.crew.sessions[chat.id]?.model ?? record?.model).map { $0 == one.id } ?? one.isDefault
    }

    private func pick(_ section: MakerSection, _ one: MakerModel, _ maker: Maker) {
        shut()
        if section.maker == .claude, maker == .claude, !model.crew.handing.contains(chat.id) {
            chat.next = nil
            if ready { model.sendCommand("/model \(one.id)", to: chat.id) } else { model.passingNote("Claude Code takes another model once it's running and has finished.") }
            return
        }
        model.choose(MakerChoice(maker: section.maker, model: one.id, effort: section.maker == .claude ? nil : one.usualEffort, account: section.account?.id), for: chat.id)
    }
}

/// How hard another maker's model thinks, in its own words.
struct MakerEffortMenu: View {
    @Environment(AppModel.self) private var model
    let chat: ChatStore

    var body: some View {
        let id = chat.id, record = model.record(id), next = chat.next, maker = next?.maker ?? record?.maker ?? .claude
        let session = next == nil ? model.crew.sessions[id] : nil
        let list = session?.models.isEmpty == false ? session!.models : model.crew.status(maker).check.models
        let wanted = next?.model ?? session?.model ?? record?.model
        if maker != .claude, let one = wanted == nil ? list.first(where: \.isDefault) : list.first(where: { $0.id == wanted }), !one.efforts.isEmpty {
            let now = next?.effort ?? session?.effort ?? (next == nil ? record?.effort : nil) ?? one.usualEffort
            Menu {
                ForEach(one.efforts) { effort in
                    Toggle(isOn: Binding(get: { effort.id == now }, set: { _ in set(effort.id, one.id, maker) })) {
                        Text(effort.name)
                        if let what = effort.what { Text(what) }
                    }
                }
            } label: { Text(one.efforts.first { $0.id == now }?.name ?? "Effort").lineLimit(1) }
            .modifier(QuietMenu()).help("How hard \(maker.name) thinks. More takes longer and uses more.").accessibilityLabel("Effort: \(now ?? "usual")")
        }
    }

    private func set(_ effort: String, _ name: String, _ maker: Maker) {
        if chat.next != nil { chat.next?.effort = effort } else { model.choose(MakerChoice(maker: maker, model: name, effort: effort), for: chat.id) }
    }
}

extension MakerMode.Kind {
    var symbol: String {
        switch self {
        case .ask: PermissionMode.manual.symbol
        case .edits: PermissionMode.acceptEdits.symbol
        case .plan: PermissionMode.plan.symbol
        case .auto: PermissionMode.auto.symbol
        case .never: PermissionMode.bypass.symbol
        case .other: "slider.horizontal.3"
        }
    }
}

/// How freely another maker's agent acts: the modes its own program has.
struct MakerModeMenu: View {
    @Environment(AppModel.self) private var model
    let id: UUID
    let compact: Bool

    var body: some View {
        let session = model.crew.sessions[id], maker = model.maker(of: id)
        // One of several who were only to answer. Going on with it, it may work after all.
        if model.record(id)?.onlyLooks == true {
            Menu {
                Section("\(maker.name) looks around and answers here, and changes nothing") { Button("Let It Make Changes") { model.letWork(id) }.disabled(session?.state == .working) }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "eye").font(.system(size: 11))
                    if !compact { Text("Only looks").lineLimit(1) }
                }
            }
            .modifier(QuietMenu()).help("\(maker.name) looks around and answers here, and changes nothing. Click to let it work.").accessibilityLabel("Mode: Only looks")
        } else { menu(session, maker) }
    }

    @ViewBuilder private func menu(_ session: MakerSession?, _ maker: Maker) -> some View {
        let modes = session?.isOpen == true && session?.modes.isEmpty == false ? session!.modes : model.crew.status(maker).check.modes
        if let mode = modes.first(where: { $0.id == session?.mode ?? model.record(id)?.mode }) ?? modes.first {
            Menu {
                ForEach(modes) { one in
                    Toggle(isOn: Binding(get: { one.id == mode.id }, set: { _ in model.setMakerMode(one.id, of: id) })) {
                        Text(one.name)
                        Text(one.what)
                    }
                }
            } label: {
                let label = HStack(spacing: 5) {
                    Image(systemName: mode.kind.symbol).font(.system(size: 11))
                    if !compact { Text(mode.name).lineLimit(1) }
                }
                if mode.kind == .never { label.foregroundStyle(Theme.caution) } else { label }
            }
            .modifier(QuietMenu()).help("\(mode.name): \(mode.what). Shift-Tab changes it.").accessibilityLabel("Mode: \(mode.name)")
        }
    }
}

extension AppModel {
    /// Shift-Tab: the next of the program's modes, round and round. Never into one that asks for nothing.
    func nextMakerMode(_ id: UUID) {
        guard let session = crew.sessions[id] else { return }
        let modes = session.modes.filter { $0.kind != .never }
        guard !modes.isEmpty else { return }
        setMakerMode(modes[((modes.firstIndex { $0.id == session.mode } ?? -1) + 1) % modes.count].id, of: id)
    }
}

/// Over the writing box while another agent is chosen: what happens with the next message, before it happens.
struct TakeoverNote: View {
    @Environment(AppModel.self) private var model
    let chat: ChatStore
    let next: MakerChoice

    var body: some View {
        let now = model.maker(of: chat.id), working = model.activity(of: chat.id) == .working
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            // Its middle level with the middle of the words' first line.
            MakerMark(maker: next.maker, size: 14).alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4.5 }
            Text(words(now, working)).font(.system(size: 12.5)).foregroundStyle(Theme.inkSecondary).lineLimit(3)
            Spacer(minLength: 8)
            Button("Keep \(now.name)") { chat.next = nil }.buttonStyle(QuietButtonStyle(compact: true)).fixedSize()
        }
        .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 8)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
        .accessibilityElement(children: .contain)
    }

    private func words(_ now: Maker, _ working: Bool) -> String {
        let first = working ? "\(now.name) stops, and \(next.maker.name) takes over with your next message." : "\(next.maker.name) takes over with your next message."
        // Said before anything is sent, every time: it's another company.
        // One that doesn't ask first by itself: the mode menu only shows it once it's at work.
        let usual = model.usualMode(for: AgentPick(maker: next.maker, account: next.account)), mode = model.modes(of: next.maker).first { $0.id == usual }
        let freely = mode.flatMap { $0.kind.freedom > MakerMode.Kind.ask.freedom ? " It starts in “\($0.name)”, as you set for it." : nil } ?? ""
        return (chat.isEmpty ? first : first + " What was said here goes along, to \(next.maker.company).") + freely
    }
}

/// The same while the message is for another agent ("@codex …"): what goes with it, before it goes.
struct BesideNote: View {
    @Environment(AppModel.self) private var model
    let chat: ChatStore
    let asked: Maker

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            MakerMark(maker: asked, size: 14)
            Text("\(asked.name) answers beside this conversation, which stays with \(model.maker(of: chat.id).name)." + (chat.isEmpty ? "" : " What was said here goes along, to \(asked.company)."))
                .font(.system(size: 12.5)).foregroundStyle(Theme.inkSecondary).lineLimit(3)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }
}

/// How full a conversation with another maker's agent is, and what its plan has left.
struct MakerRing: View {
    @Environment(AppModel.self) private var model
    @Bindable var chat: ChatStore

    var body: some View {
        let maker = model.maker(of: chat.id), session = model.crew.sessions[chat.id], limits = model.crew.status(maker).check.limits
        let share = session.flatMap { s in s.used.flatMap { used in s.room.flatMap { $0 > 0 ? min(100, Double(used) / Double($0) * 100) : nil } } }
        if share != nil || !limits.isEmpty {
            Button { chat.usageShown.toggle() } label: {
                ZStack {
                    Circle().stroke(Theme.line, lineWidth: 2.25)
                    Circle().trim(from: 0, to: (share ?? 0) / 100).stroke(UseBar.colour(share ?? 0), style: StrokeStyle(lineWidth: 2.25, lineCap: .round)).rotationEffect(.degrees(-90))
                }
                .frame(width: 14, height: 14)
            }
            .buttonStyle(ComposerButtonStyle()).help(share.map { "\(Int($0.rounded()))% of this conversation's room is used. Click for \(maker.name)'s limits." } ?? "\(maker.name)'s limits")
            .accessibilityLabel(share.map { "Context \(Int($0.rounded())) percent used" } ?? "Usage")
            .popover(isPresented: $chat.usageShown, arrowEdge: .top) {
                VStack(alignment: .leading, spacing: 14) {
                    if let share { UseBar(title: "This conversation", percent: share, note: "When it's full, \(maker.name) sums up the earlier part and carries on.") }
                    if share != nil, !limits.isEmpty { Rectangle().fill(Theme.line).frame(height: 1) }
                    if !limits.isEmpty {
                        HStack(spacing: 6) {
                            MakerMark(maker: maker, size: 12)
                            Text(model.crew.status(maker).check.plan ?? maker.name).lineLimit(1)
                        }
                        .font(.system(size: 12)).foregroundStyle(Theme.inkSecondary)
                        ForEach(limits) { UseBar(title: $0.name, percent: $0.usedPercent, note: $0.resetsAt.map { "Starts again " + UsageLeftPill.when($0) }) }
                    }
                }
                .padding(16).frame(width: 280)
                .background(Rectangle().fill(Theme.surface).padding(-40))
            }
        }
    }
}
