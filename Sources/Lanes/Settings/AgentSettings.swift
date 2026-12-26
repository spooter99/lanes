import SwiftUI
import AppKit
import LanesCore

/// Settings: the other makers' agents. Each is its maker's own program, with its own sign-in.
struct AgentSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            ForEach(Maker.others) { AgentCard(maker: $0) }
        }
        Text("Lanes never sees your passwords or sign-ins, and isn't made by any of these companies.")
            .font(.system(size: 12)).foregroundStyle(Theme.inkTertiary)
            .task { await model.findMakers() }
    }
}

/// How one maker's program is doing, as far as the person has something to do about it.
enum AgentState: Equatable {
    case looking, missing, tooOld, silent(String), signedOut, ready

    init(_ status: MakerStatus) {
        self = if status.program == nil { status.looked ? .missing : .looking }
        else if status.check.isTooOld { .tooOld }
        else if status.check.signedIn == false { .signedOut }
        else if let problem = status.check.problem { .silent(problem) }
        else if status.checkedAt == nil, status.checking { .looking }
        else { .ready }
    }
}

/// One maker's agent: on or off, and when it's on, its sign-in, its limits, what new conversations start
/// with, and its program.
private struct AgentCard: View {
    @Environment(AppModel.self) private var model
    let maker: Maker
    /// The command that installs it shows before it runs.
    @State private var installing = false
    @Environment(\.narrowRows) private var narrow
    @State private var choosingModel = false
    /// It's at work, and turning it off would stop that.
    @State private var askingOff = false

    var body: some View {
        let use = Setting.use(maker)?.title ?? maker.name, working = model.agentsWorking.filter { $0.maker == maker }.count
        let status = model.crew.status(maker), settings = model.preferences[maker], state = AgentState(status)
        RowGroup {
            Toggle(isOn: Binding(get: { settings.on }, set: { on in
                askingOff = !on && working > 0
                if !askingOff { model.setMaker(maker, on: on) }
            })) {
                HStack(spacing: 12) {
                    MakerBadge(maker: maker, size: 32).opacity(settings.on ? 1 : 0.6).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(maker.name).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.ink)
                        Text("\(maker.company)'s own program. What you say there goes to \(maker.company), under its terms.")
                            .font(.system(size: 12)).foregroundStyle(Theme.inkSecondary).lineSpacing(1.5).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .toggleStyle(QuietToggleStyle()).padding(.horizontal, 14).padding(.vertical, 12)
            .accessibilityLabel(use).modifier(Findable(title: use))
            if askingOff, settings.on, working > 0 { stopsWork(working) }
            if !settings.on, let kept = maker.lane.map({ model.ordered($0).count }), kept > 0 {
                RowLine()
                Text(kept == 1 ? "Your conversation with it is kept, and shows again when it's on." : "Your \(kept) conversations with it are kept, and show again when it's on.")
                    .font(.system(size: 12)).foregroundStyle(Theme.inkSecondary).padding(.horizontal, 14).padding(.vertical, 11)
            }
            if settings.on {
                RowLine()
                switch state {
                case .looking: SettingRow(title: "Looking for \(maker.program) on this Mac…") { Spinner(quiet: true) }
                case .missing: missing
                case .tooOld:
                    SettingRow(title: "It needs an update", detail: "Version \(status.program?.version ?? "unknown") doesn't know how to work inside an app like Lanes yet.") {
                        Button("Update…") { model.runMaker(maker, .update) }.buttonStyle(QuietButtonStyle(compact: true)).help("Runs \(maker.updateCommand) in a terminal here")
                    }
                    RowLine()
                    program(status, updates: false)
                case .silent(let problem):
                    SettingRow(title: "\(maker.program) didn't answer", detail: Redaction.text(problem)) {
                        Button(status.checking ? "Asking…" : "Try again") { Task { await model.findMaker(maker) } }.buttonStyle(QuietButtonStyle(compact: true)).disabled(status.checking)
                    }
                    RowLine()
                    program(status)
                case .signedOut:
                    SettingRow(title: "Sign-in", detail: "\(maker.program) signs you in itself, in your browser.") {
                        Button("Sign in…") { model.runMaker(maker, .signIn) }.buttonStyle(QuietButtonStyle(compact: true)).help("Runs \(maker.signInCommand) in a terminal here")
                    }
                    RowLine()
                    program(status)
                case .ready:
                    // Some say it only once there's a conversation.
                    SettingRow(title: "Sign-in", detail: status.check.signedIn == nil ? "It hasn't said. It asks when a conversation needs it." : status.check.plan.map { "Signed in · \($0)" } ?? "Signed in") {
                        if status.check.signedIn == nil { Button("Sign in…") { model.runMaker(maker, .signIn) }.buttonStyle(QuietButtonStyle(compact: true)) }
                        else { Button("Sign out") { model.runMaker(maker, .signOut) }.buttonStyle(QuietButtonStyle(compact: true)).help("Runs \(maker.signOutCommand) in a terminal here") }
                    }
                    if !status.check.limits.isEmpty {
                        RowLine()
                        limits(status.check.limits)
                    }
                    RowLine()
                    program(status)
                }
            }
        }
        // Each agent has the same rows: VoiceOver says whose these are.
        .accessibilityElement(children: .contain).accessibilityLabel(maker.name)
        if settings.on, state == .ready, !status.check.models.isEmpty || !status.check.modes.isEmpty { starting(settings, status.check).accessibilityElement(children: .contain).accessibilityLabel("New conversations with \(maker.name)") }
    }

    private func stopsWork(_ working: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Notice(kind: .warning, text: "\(maker.name) is working in \(working == 1 ? "a conversation" : "\(working) conversations"). Turning it off stops that in the middle. What was said stays.")
            HStack(spacing: 6) {
                Spacer(minLength: 0)
                Button("Keep it on") { askingOff = false }
                Button("Turn it off", role: .destructive) { askingOff = false; model.setMaker(maker, on: false) }
            }
            .buttonStyle(QuietButtonStyle(compact: true))
        }
        .padding(.horizontal, 14).padding(.bottom, 12)
    }

    // MARK: Its program

    private var missing: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingRow(title: "\(maker.program) isn't on this Mac", detail: installing ? nil : (maker == .google ? "It's the program Gemini works in. " : "") + "You sign in with your own \(maker.company) account.") {
                if !installing { Button("Get it…") { withAnimation(.easeOut(duration: 0.15)) { installing = true } }.buttonStyle(QuietButtonStyle(compact: true)) }
            }
            if installing {
                VStack(alignment: .leading, spacing: 10) {
                    Text("This is \(maker.company)'s own command for it. Lanes runs it in a terminal here, where you can watch.")
                        .font(.system(size: 12)).foregroundStyle(Theme.inkSecondary).lineSpacing(1.5).fixedSize(horizontal: false, vertical: true)
                    CommandBox(command: maker.installCommand)
                    HStack(spacing: 6) {
                        Button("Run it") { installing = false; model.runMaker(maker, .install) }.buttonStyle(PrimaryButtonStyle())
                        Button("Not now") { withAnimation(.easeOut(duration: 0.15)) { installing = false } }.buttonStyle(QuietButtonStyle())
                    }
                }
                .padding(.horizontal, 14).padding(.bottom, 14)
            }
            RowLine()
            SettingRow(title: "Have it already?", detail: "Lanes looks where your own terminal does.") { places }
        }
    }

    private func program(_ status: MakerStatus, updates: Bool = true) -> some View {
        let picked = model.preferences[maker].path, name = maker.program + (status.program?.version.map { " \($0)" } ?? "")
        let other = picked != nil && status.program.map { $0.path != (picked! as NSString).expandingTildeInPath } == true
        return SettingRow(title: "Its program", detail: other ? "The file you chose didn't run, so Lanes uses \(model.paths.displayPath(status.program!.path))."
                                                              : name + (status.program.map { ", at " + model.paths.displayPath($0.path) } ?? "")) {
            HStack(spacing: 6) {
                if updates { Button("Update…") { model.runMaker(maker, .update) }.buttonStyle(QuietButtonStyle(compact: true)).help("Runs \(maker.updateCommand) in a terminal here") }
                Menu {
                    Button("Look Again") { Task { await model.findMaker(maker) } }
                    Button("Choose Another File…", action: choose)
                    if picked != nil { Button("Find It for Me") { model.setProgram(nil, of: maker) } }
                } label: { Image(systemName: "ellipsis") }
                .menuStyle(.button).buttonStyle(PaneButtonStyle()).menuIndicator(.hidden).fixedSize().help("Which file Lanes runs").accessibilityLabel("Which file Lanes runs")
            }
        }
    }

    private var places: some View {
        HStack(spacing: 6) {
            Button("Look again") { Task { await model.findMaker(maker) } }
            Button("Choose…", action: choose)
        }
        .buttonStyle(QuietButtonStyle(compact: true))
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.showsHiddenFiles = true
        panel.message = "Choose the \(maker.command) program"
        if panel.runModal() == .OK, let url = panel.url { model.setProgram(url.path, of: maker) }
    }

    // MARK: Its limits

    private func limits(_ limits: [MakerLimit]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 28, alignment: .top), count: narrow || limits.count == 1 ? 1 : 2), alignment: .leading, spacing: 14) {
            ForEach(limits) { UseBar(title: $0.name, percent: $0.usedPercent, note: $0.resetsAt.map { "Starts again " + UsageLeftPill.when($0) }) }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
    }

    // MARK: New conversations

    private func starting(_ settings: MakerSettings, _ check: MakerCheck) -> some View {
        let one = settings.model == nil ? check.models.first(where: \.isDefault) : check.models.first { $0.id == settings.model }
        return VStack(alignment: .leading, spacing: 8) {
            Text("New conversations with \(maker.name) start with").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.inkSecondary)
            RowGroup {
                if !check.models.isEmpty {
                    SettingRow(title: "Model", detail: one?.what?.asSentence) {
                        // Where the program doesn't say which is its usual one, the list has no way back to that.
                        if settings.model != nil, !check.models.contains(where: \.isDefault) { Button("Its usual") { model.updatePreferences { $0[maker].model = nil; $0[maker].effort = nil } }.buttonStyle(QuietButtonStyle()) }
                        Button { choosingModel.toggle() } label: { chosen(one?.name ?? settings.model, usual: settings.model == nil) }
                            .buttonStyle(QuietButtonStyle()).fixedSize().help("Choose the model").accessibilityLabel("Model: \(one?.name ?? "its usual")")
                            .popover(isPresented: $choosingModel, arrowEdge: .bottom) {
                                ModelList(sections: model.makerSections(for: nil).filter { $0.maker == maker }, isChosen: { $1.id == one?.id }, choose: { choose($1) }, close: { choosingModel = false })
                                    .environment(model)
                            }
                    }
                }
                if let one, !one.efforts.isEmpty {
                    if !check.models.isEmpty { RowLine() }
                    let usual = one.efforts.first { $0.id == one.usualEffort }, now = one.efforts.first { $0.id == settings.effort }
                    SettingRow(title: "How hard it thinks", detail: (now ?? usual)?.what?.asSentence ?? "More takes longer and uses more of your limits.") {
                        choices(one.efforts.map { ($0.id, $0.name, $0.what) }, now: settings.effort, usual: usual?.name) { id in model.updatePreferences { $0[maker].effort = id } }
                            .accessibilityLabel("How hard it thinks: \((now ?? usual)?.name ?? "its usual")")
                    }
                }
                if !check.modes.isEmpty {
                    if !check.models.isEmpty { RowLine() }
                    let now = check.modes.first { $0.id == settings.mode }
                    SettingRow(title: "Begin in", detail: now?.what.asSentence ?? "How much it does without asking. Shift-Tab changes it as you go.") {
                        choices(check.modes.map { ($0.id, $0.name, $0.what) }, now: settings.mode, usual: nil) { id in model.updatePreferences { $0[maker].mode = id } }
                            .accessibilityLabel("Begin in: \(now?.name ?? "its usual")")
                    }
                    if now?.kind == .never {
                        Notice(kind: .warning, text: "\(maker.name) will change files and run commands without asking you first, on this Mac and with what you're signed in to.")
                            .padding(.horizontal, 14).padding(.bottom, 12)
                    }
                }
            }
        }
        .padding(.bottom, 8)
    }

    private func choose(_ one: MakerModel) {
        choosingModel = false
        model.updatePreferences {
            // Its usual one stays its usual one, also when the maker brings out the next.
            $0[maker].model = one.isDefault ? nil : one.id
            if !one.efforts.contains(where: { [now = $0[maker].effort] in $0.id == now }) { $0[maker].effort = nil }
        }
    }

    private func choices(_ all: [(id: String, name: String, what: String?)], now: String?, usual: String?, set: @escaping (String?) -> Void) -> some View {
        Menu {
            Toggle(isOn: Binding(get: { now == nil }, set: { _ in set(nil) })) { Text(usual.map { "Its usual (\($0))" } ?? "Its usual") }
            Divider()
            ForEach(all, id: \.id) { one in
                Toggle(isOn: Binding(get: { one.id == now }, set: { _ in set(one.id) })) {
                    Text(one.name)
                    if let what = one.what { Text(what) }
                }
            }
        } label: { chosen(all.first { $0.id == now }?.name ?? usual, usual: now == nil) }
        .menuStyle(.button).buttonStyle(QuietButtonStyle()).menuIndicator(.hidden).fixedSize()
    }

    /// What's chosen; quieter while it's only what the program does by itself.
    private func chosen(_ name: String?, usual: Bool) -> some View {
        HStack(spacing: 6) {
            Text(name ?? "Its usual").lineLimit(1).foregroundStyle(usual ? AnyShapeStyle(Theme.inkSecondary) : AnyShapeStyle(Theme.ink))
            Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .medium)).foregroundStyle(Theme.inkTertiary)
        }
    }
}
