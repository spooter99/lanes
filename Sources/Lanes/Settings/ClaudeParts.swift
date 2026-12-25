import SwiftUI
import AppKit
import LanesCore

// What Claude Code's parts of Settings share: whose settings they are, and rows that say where a
// value comes from.

/// Whose settings these are: every account's, or one's.
struct ClaudeScopePicker: View {
    @Environment(AppModel.self) private var model
    /// Files belong to one account, so parts that show them have no "All accounts".
    var everyAccount = true

    var body: some View {
        // With one account there's nothing to choose.
        if model.accounts.count > 1 {
            @Bindable var model = model
            HStack(spacing: 8) {
                Text("For").font(.system(size: 13)).foregroundStyle(Theme.inkSecondary)
                if let account = shown { AccountDot(color: account.color, size: 9) }
                QuietPicker(name: "For", chosen: shown.map { Redaction.text(model.displayName($0)) } ?? "All accounts",
                            selection: Binding(get: { shown?.id }, set: { model.claudeScope = $0 })) {
                    if everyAccount { Text("All accounts").tag(UUID?.none) }
                    ForEach(model.accounts) { Text(Redaction.text(model.displayName($0))).tag(UUID?.some($0.id)) }
                }
                .fixedSize()
                .help(everyAccount ? "What you choose for one account wins over what's for all" : "Whose files these are")
                Spacer(minLength: 0)
            }
        }
    }

    private var shown: Account? { model.claudeAccount ?? (everyAccount ? nil : model.accounts.first) }
}

/// The one line about when a choice counts, and a way to bring quiet conversations along.
struct ClaudeChangesNote: View {
    @Environment(AppModel.self) private var model
    @State private var done: String?

    var body: some View {
        let behind = model.behindOnChoices(model.claudeAccount?.id).count
        VStack(alignment: .leading, spacing: 10) {
            Text("These are for the sessions Lanes starts, and your accounts' own settings files don't change. A conversation gets them when it starts, or when you pick it up again.")
                .font(.system(size: 12)).foregroundStyle(Theme.inkSecondary).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            if behind > 0 || done != nil {
                HStack(spacing: 10) {
                    Text(done ?? (behind == 1 ? "One conversation started before your last change." : "\(behind) conversations started before your last change."))
                        .font(.system(size: 12.5)).foregroundStyle(Theme.ink)
                    Spacer(minLength: 0)
                    if done == nil {
                        Button("Restart the quiet ones") { restart() }.buttonStyle(QuietButtonStyle(compact: true))
                            .help("They end and carry on where they were. Working ones, and any waiting for you, are left alone.")
                    }
                }
                .padding(.leading, 12).padding(.trailing, 8).padding(.vertical, 7)
                .background(Theme.bubble, in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
            }
        }
        .onChange(of: model.claudeAccount?.id) { done = nil }
        .onChange(of: model.preferences.claude) { done = nil }
        .onChange(of: model.accounts.map(\.claude)) { done = nil }
    }

    private func restart() {
        let (restarted, left) = model.restartBehind(model.claudeAccount?.id)
        let first = restarted == 0 ? "None of them is quiet right now" : restarted == 1 ? "Restarted one" : "Restarted \(restarted)"
        done = first + (left == 0 || restarted == 0 ? "." : ". \(left == 1 ? "One is" : "\(left) are") still busy and will get it next time.")
    }
}

/// What's chosen where the person is looking, and under it what holds without that choice.
@MainActor
struct ClaudeStanding {
    let model: AppModel
    let scope: UUID?
    /// What each account's own file says: the one's, or everyone's.
    let files: [(account: Account, says: ClaudeChoices)]

    struct Value<T: Equatable> {
        /// What holds now; nil: Claude Code decides, or accounts differ.
        var now: T?
        var chosenHere = false
        /// What holds without the choice made here.
        var otherwise: T?
        var source = ClaudeChoiceSource.usual
        /// For all accounts: without a choice for all of them, they don't agree.
        var mixed = false
        /// For all accounts: those where something else holds, by name.
        var elsewhere: [(name: String, value: T?)] = []
        /// They don't agree now.
        var differ: Bool { mixed && !chosenHere }
    }

    func value<T: Equatable>(_ key: KeyPath<ClaudeChoices, T?>) -> Value<T> {
        let here = model.claudeChoices(for: scope)[keyPath: key]
        guard scope == nil else {
            let (otherwise, source) = ClaudeChoiceSource.of(T?.none, everyAccount: model.preferences.claude[keyPath: key], account: files.first?.says[keyPath: key])
            return Value(now: here ?? otherwise, chosenHere: here != nil, otherwise: otherwise, source: source)
        }
        // An account's own choice in Lanes stays over the one for all.
        let own = files.map { (name: Redaction.text(model.displayName($0.account)), value: $0.account.claude[keyPath: key]) }
        let held = zip(files, own).map { (name: $0.1.name, value: $0.1.value ?? $0.0.says[keyPath: key]) }
        let mixed = held.dropFirst().contains { $0.value != held[0].value }, otherwise = mixed ? nil : held.first?.value
        return Value(now: here ?? otherwise, chosenHere: here != nil, otherwise: otherwise, source: otherwise == nil ? .usual : .account, mixed: mixed,
                     elsewhere: here == nil ? (mixed ? held : []) : own.filter { $0.value != nil && $0.value != here })
    }

    /// Where a value comes from, when it isn't chosen here, or where it doesn't reach.
    func words<T>(_ value: Value<T>, _ called: (T?) -> String) -> String? {
        if !value.elsewhere.isEmpty {
            let some = value.elsewhere.filter { $0.value != nil }
            let list = some.prefix(3).map { "\($0.name): \(called($0.value))" }.joined(separator: ", ") + (some.count > 3 ? "…" : "")
            return value.chosenHere ? "Chosen apart for \(list)" : list
        }
        switch value.source {
        case .here, .usual: return nil
        case _ where value.chosenHere: return nil
        case .everyAccount: return "As for all accounts"
        case .account: return scope == nil && files.count > 1 ? "As in your accounts' settings" : "As in this account's settings"
        }
    }

    func set<T>(_ key: WritableKeyPath<ClaudeChoices, T?>, _ value: T?) {
        model.changeClaude(for: scope) { $0[keyPath: key] = value }
    }
}

/// A setting that's on or off, showing what holds now. Turned back to what the settings say anyway,
/// it's no longer a choice of Lanes'.
struct ClaudeSwitchRow: View {
    let standing: ClaudeStanding
    let title: String
    var detail: String?
    let item: ClaudeChoices.Switch

    var body: some View {
        let value = standing.value(\.switches[item])
        let otherwise = value.otherwise ?? item.usual
        // Nothing Lanes says could change it.
        let held = item.holds != nil && value.source == .account && value.otherwise == item.holds
        let from = held ? "Turned off in the account's own settings, and only there can it be turned on" : standing.words(value) { $0 ?? item.usual ? "on" : "off" }
        HStack(spacing: 0) {
            SwitchRow(title: title, detail: lines(detail, from), isOn: Binding(get: { held ? otherwise : value.now ?? item.usual }, set: { on in
                standing.set(\.switches[item], !value.mixed && on == otherwise ? nil : on)
            }))
            .disabled(held)
            if value.chosenHere, value.mixed {
                Button { standing.set(\.switches[item], nil) } label: { Image(systemName: "arrow.uturn.backward") }
                    .buttonStyle(PaneButtonStyle()).padding(.trailing, 8)
                    .help("Back to what each account's own settings say").accessibilityLabel("Back to each account's own settings")
            }
        }
    }
}

/// A line about a setting, and under it where its value comes from.
private func lines(_ detail: String?, _ from: String?) -> String? {
    let all = [detail, from].compactMap { $0 }
    return all.isEmpty ? nil : all.joined(separator: "\n")
}

/// A setting with a few values: what holds now on a quiet button, and the first in its list hands it
/// back to the account's settings.
struct ClaudeChoiceRow<Value: Hashable>: View {
    struct Option {
        let value: Value
        let name: String
        var what: String?
    }

    let standing: ClaudeStanding
    let title: String
    var detail: String?
    let key: WritableKeyPath<ClaudeChoices, Value?>
    let options: [Option]
    /// Said when nothing says otherwise.
    var usual = "Claude Code decides"
    /// A value that isn't in the list.
    var name: (Value) -> String = { "\($0)" }
    /// "Another…", for one that isn't in the list.
    var another: (title: String, act: () -> Void)?
    /// Asked before a value is taken; false keeps it from being set.
    var allows: (Value) -> Bool = { _ in true }

    var body: some View {
        let value = standing.value(key)
        let from = standing.words(value) { $0.map(called) ?? usual }
        SettingRow(title: title, detail: lines(detail, from)) {
            Menu {
                Toggle(isOn: Binding(get: { !value.chosenHere }, set: { _ in standing.set(key, nil) })) { Text(reset(value)) }
                Divider()
                ForEach(shown(value), id: \.value) { option in
                    Toggle(isOn: Binding(get: { value.chosenHere && value.now == option.value }, set: { _ in if allows(option.value) { standing.set(key, option.value) } })) {
                        Text(option.name)
                        if let what = option.what { Text(what) }
                    }
                }
                if let another { Divider(); Button(another.title, action: another.act) }
            } label: {
                HStack(spacing: 6) {
                    Text(label(value)).lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(value.now == nil ? AnyShapeStyle(Theme.inkSecondary) : AnyShapeStyle(Theme.ink))
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .medium)).foregroundStyle(Theme.inkTertiary)
                }
            }
            .menuStyle(.button).buttonStyle(QuietButtonStyle()).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("\(title): \(label(value))")
        }
    }

    private func called(_ value: Value) -> String { options.first { $0.value == value }?.name ?? name(value) }
    private func label(_ value: ClaudeStanding.Value<Value>) -> String { value.now.map(called) ?? (value.differ ? "Different" : usual) }

    private func reset(_ value: ClaudeStanding.Value<Value>) -> String {
        if value.mixed { return "As each account's settings say" }
        guard let otherwise = value.otherwise else { return usual }
        return "\(value.source == .everyAccount ? "As for all accounts" : standing.scope == nil ? "As in your accounts' settings" : "As in this account's settings"): \(called(otherwise))"
    }

    private func shown(_ value: ClaudeStanding.Value<Value>) -> [Option] {
        guard value.chosenHere, let now = value.now, !options.contains(where: { $0.value == now }) else { return options }
        return options + [Option(value: now, name: name(now))]
    }
}

/// A file of the person's: a click opens it to read here, with ways to change it in their own app.
struct ReadableRow<Trailing: View>: View {
    @Environment(AppModel.self) private var model
    let title: String
    var detail: String = ""
    var symbol = "doc.text"
    let file: URL
    /// The one that's open, by path: only one at a time.
    @Binding var open: String?
    @ViewBuilder var trailing: Trailing
    @State private var text: String?
    @State private var cut = false
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isOpen = open == file.path
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Button { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) { open = isOpen ? nil : file.path } } label: {
                    HStack(spacing: 10) {
                        Image(systemName: symbol).font(.system(size: 12)).foregroundStyle(Theme.inkTertiary).frame(width: 16)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title).font(.system(size: 13)).foregroundStyle(Theme.ink).lineLimit(1)
                            if !detail.isEmpty { Text(detail).font(.system(size: 12)).foregroundStyle(Theme.inkSecondary).lineLimit(isOpen ? 6 : 2).lineSpacing(1.5) }
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.inkTertiary)
                            .rotationEffect(.degrees(isOpen ? 90 : 0)).opacity(hovering || isOpen ? 1 : 0.5)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).help(model.paths.displayPath(file)).accessibilityLabel(title).accessibilityHint(isOpen ? "Closes it" : "Opens it to read here")
                trailing
            }
            .padding(.horizontal, 14).padding(.vertical, 9).frame(minHeight: 42)
            .onHover { hovering = $0 }
            if isOpen { words }
        }
        .contextMenu { actions }
        .task(id: open == file.path) {
            guard open == file.path else { return }
            let file = file
            let read = await Task.detached { ClaudeNote.read(file) }.value
            (text, cut) = (read?.text, read?.cut ?? false)
        }
    }

    @ViewBuilder private var actions: some View {
        Button("Open in \(OpenIn.defaultApp(for: file) ?? "Your Editor")") { model.openInEditor(file) }
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let text {
                if text.isEmpty { Text("Nothing in it yet.").font(.system(size: 13)).foregroundStyle(Theme.inkSecondary) } else { MarkdownView(text: text, size: 13) }
                if cut { Text("It goes on. Open it to read the rest.").font(.system(size: 12)).foregroundStyle(Theme.inkTertiary) }
            }
            HStack(spacing: 6) {
                actions
                Spacer(minLength: 0)
                Text(model.paths.displayPath(file)).font(.system(size: 11.5)).foregroundStyle(Theme.inkTertiary).lineLimit(1).truncationMode(.middle)
            }
            .buttonStyle(QuietButtonStyle(compact: true))
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.sunken, in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
        .padding(.horizontal, 10).padding(.bottom, 10)
    }
}

extension ReadableRow where Trailing == EmptyView {
    init(title: String, detail: String = "", symbol: String = "doc.text", file: URL, open: Binding<String?>) {
        self.init(title: title, detail: detail, symbol: symbol, file: file, open: open) { EmptyView() }
    }
}

/// The switch at the end of a row that has its own words: whether Lanes' sessions use what it's about.
struct ClaudeUseSwitch: View {
    let name: String
    let on: Bool
    let set: (Bool) -> Void

    var body: some View {
        Toggle(isOn: Binding(get: { on }, set: { set($0) })) { EmptyView() }
            .toggleStyle(QuietToggleStyle()).fixedSize().accessibilityLabel("Use \(name)")
    }
}

/// A line in place of rows there are none of.
struct NothingHere: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.system(size: 13)).foregroundStyle(Theme.inkSecondary).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14).background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
    }
}

/// Rows on one card with a line between them.
struct RowList<Item: Identifiable, Row: View>: View {
    let items: [Item]
    /// More than this wait behind "Show all".
    var most = 12
    @ViewBuilder let row: (Item) -> Row
    @State private var all = false

    var body: some View {
        let shown = all || items.count <= most + 2 ? items : Array(items.prefix(most))
        RowGroup {
            ForEach(Array(shown.enumerated()), id: \.element.id) { index, item in
                if index > 0 { RowLine() }
                row(item)
            }
            if shown.count < items.count {
                RowLine()
                Button("Show all \(items.count)") { all = true }.buttonStyle(QuietLinkStyle()).padding(.horizontal, 14).padding(.vertical, 10)
            }
        }
    }
}

extension View {
    /// Reads when it shows, when `id` changes, and when the person comes back to Lanes: they may have
    /// changed a file meanwhile.
    func reads<ID: Equatable>(_ id: ID, _ work: @escaping () async -> Void) -> some View { modifier(Reads(id: id, work: work)) }
}

private struct Reads<ID: Equatable>: ViewModifier {
    let id: ID
    let work: () async -> Void
    @State private var turn = 0

    private struct Key: Equatable { let id: ID, turn: Int }

    func body(content: Content) -> some View {
        content.task(id: Key(id: id, turn: turn)) { await work() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in turn += 1 }
    }
}
