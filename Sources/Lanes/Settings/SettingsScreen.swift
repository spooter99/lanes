import SwiftUI
import AppKit
import LanesCore

/// Settings, over the whole window as in Claude's app: a search and its parts on the left, the open
/// one on the right. In a narrow window the list comes out over the page instead. Escape, or Back,
/// returns to exactly what was open.
struct SettingsScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.barInset) private var barInset
    @Environment(\.lanesGlass) private var glass
    let part: SettingsPart
    @State private var query = ""
    /// The search result that's open.
    @State private var chosen: Setting?
    /// Counts the results opened, so the same one twice lights its row twice.
    @State private var opened = 0
    @State private var lit: String?
    @State private var listShown = false
    /// Came straight to the shortcuts (⌘/): their own search has the cursor.
    @State private var straightToKeys = false
    @FocusState private var searching: Bool

    static let railWidth: CGFloat = 232
    /// Narrower than this, the list and the page don't fit side by side.
    static let leastForBoth: CGFloat = 640

    /// What the list on the left leads to.
    private enum Place: Hashable { case part(SettingsPart), account(UUID) }

    private var place: Place {
        // From the model, which knows of a key pressed a moment ago before this view does.
        let part = model.settingsPart ?? part
        if part == .accounts, let id = model.settingsAccount, model.account(id) != nil { return .account(id) }
        return .part(part)
    }

    private var places: [Place] {
        (SettingsPart.lanes + SettingsPart.claudeCode + SettingsPart.others + [.accounts]).map(Place.part) + model.accounts.map { .account($0.id) }
    }

    private var results: [Setting] { Setting.find(query, accounts: model.accounts.map(\.id)) }
    private var hasQuery: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        GeometryReader { geo in
            let narrow = geo.size.width < Self.leastForBoth
            HStack(spacing: 0) {
                if !narrow {
                    VStack(spacing: 0) {
                        ZStack(alignment: .leading) { WindowDragArea(); back }.frame(height: Theme.barHeight)
                        list
                    }
                    .frame(width: Self.railWidth).background(Theme.chrome)
                    .overlay(alignment: .trailing) { Rectangle().fill(Theme.line).frame(width: 1) }
                }
                VStack(spacing: 0) {
                    ZStack(alignment: .leading) {
                        WindowDragArea()
                        if narrow { HStack(spacing: 4) { back; whereTo } }
                    }
                    .frame(height: Theme.barHeight)
                    page(narrow: narrow, width: geo.size.width - (narrow ? 0 : Self.railWidth))
                }
                .background(Theme.canvas)
            }
            .overlay(alignment: .topLeading) { if narrow, listShown { listOver } }
            .onChange(of: narrow) { listShown = false }
            .onChange(of: model.settingsGoTo, initial: true) { _, setting in
                guard let setting else { return }
                model.settingsGoTo = nil
                open(setting)
            }
            .onChange(of: model.settingsFinds) {
                listShown = narrow
                // The field may only now be coming out.
                DispatchQueue.main.async { searching = true }
            }
            .background(SettingsKeys(arrow: arrow, escape: { escape(narrow: narrow) }, searching: { searching }, asleep: { model.showPalette }))
        }
        .ignoresSafeArea(.container, edges: .top)
        .accessibilityElement(children: .contain).accessibilityLabel("Settings")
        .onAppear { if part == .keyboard { straightToKeys = true } else { searching = true } }
    }

    // MARK: Going around

    private func go(_ place: Place) {
        lit = nil
        listShown = false
        switch place {
        case .part(let part): model.settingsAccount = nil; model.settingsPart = part
        case .account(let id): model.settingsAccount = id; model.settingsPart = .accounts
        }
    }

    private func open(_ setting: Setting) {
        go(setting.account.map(Place.account) ?? .part(setting.part))
        chosen = setting
        opened += 1
    }

    /// Up and down go through the results, or the parts.
    private func arrow(_ step: Int) {
        func next<T: Equatable>(_ all: [T], after now: T?) -> T? {
            guard let at = now.flatMap(all.firstIndex) else { return step > 0 ? all.first : all.last }
            return all[min(all.count - 1, max(0, at + step))]
        }
        if hasQuery {
            if let setting = next(results, after: chosen), setting != chosen { open(setting) }
        } else if let other = next(places, after: place), other != place { go(other) }
    }

    /// Closes the topmost thing: the search, the list over the page, then Settings itself.
    private func escape(narrow: Bool) {
        if hasQuery { query = "" } else if narrow, listShown { listShown = false } else { model.settingsPart = nil }
    }

    // MARK: The list

    private var back: some View {
        Button { model.settingsPart = nil } label: {
            HStack(spacing: 5) {
                Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold))
                Text("Back")
            }
        }
        .buttonStyle(BarButtonStyle()).padding(.leading, barInset)
        .help("Back to where you were (Escape)")
    }

    /// In a narrow window: the open part's name, which brings out the list.
    private var whereTo: some View {
        Button {
            listShown.toggle()
            if listShown { DispatchQueue.main.async { searching = true } }
        } label: {
            HStack(spacing: 5) {
                Text(title).lineLimit(1).truncationMode(.middle)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }
        }
        .buttonStyle(BarButtonStyle(on: listShown)).padding(.trailing, 12)
        .help("All settings").accessibilityLabel("\(title). Show all settings")
    }

    private var listOver: some View {
        ZStack(alignment: .topLeading) {
            Color.black.opacity(0.001).onTapGesture { listShown = false }.accessibilityHidden(true)
            list.padding(.top, 8)
                .frame(width: 264).frame(maxHeight: 640)
                .modifier(Raised())
                .padding(.leading, 12).padding(.bottom, 12)
        }
        .padding(.top, Theme.barHeight)
        .transition(.opacity)
    }

    private var list: some View {
        VStack(spacing: 0) {
            search.padding(.horizontal, 8).padding(.top, 4).padding(.bottom, 8)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) { if hasQuery { found } else { parts } }.padding(.horizontal, 8).padding(.bottom, 12)
                }
                .scrollIndicators(.never)
                .onChange(of: place) { _, now in if !hasQuery { proxy.scrollTo(now) } }
                .onChange(of: chosen) { _, now in if hasQuery, let now { proxy.scrollTo(now.id) } }
            }
        }
    }

    private var search: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(Theme.inkTertiary)
            TextField("", text: $query).prompt("Search settings", shown: query.isEmpty)
                .textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(Theme.ink).focused($searching)
                .onSubmit { if let setting = chosen ?? results.first { open(setting) } }
                .onChange(of: query) { chosen = nil }
            if !query.isEmpty {
                Button { query = ""; searching = true } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 12)).foregroundStyle(Theme.inkTertiary) }
                    .buttonStyle(.plain).help("Clear the search (Escape)").accessibilityLabel("Clear the search")
            }
        }
        .padding(.horizontal, 8).frame(height: 30)
        .background(Theme.bubble, in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
    }

    @ViewBuilder private var parts: some View {
        group("Lanes", first: true)
        ForEach(SettingsPart.lanes) { row(for: $0) }
        group("Claude Code")
        ForEach(SettingsPart.claudeCode) { row(for: $0) }
        group("Other agents")
        ForEach(SettingsPart.others) { row(for: $0) }
        group("Accounts")
        row(for: .accounts)
        ForEach(model.accounts) { account in
            let here = Place.account(account.id)
            ListRow(title: model.displayName(account), on: place == here, action: { go(here) }) { AccountDot(color: account.color, size: 8) }.id(here)
        }
        ListRow(title: "Add an account…", on: false, action: { model.pendingAddAccount = true }) { Image(systemName: "plus") }
    }

    private func group(_ name: String, first: Bool = false) -> some View {
        Text(name).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Theme.inkTertiary)
            .padding(.leading, SidebarMetrics.iconStart).padding(.top, first ? 4 : 16).padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private func row(for part: SettingsPart) -> some View {
        ListRow(title: part.name, on: place == .part(part), action: { go(.part(part)) }) { Image(systemName: part.symbol) }.id(Place.part(part))
    }

    @ViewBuilder private var found: some View {
        let results = results
        if results.isEmpty {
            Text("Nothing matches “\(query)”").font(.system(size: 12)).foregroundStyle(Theme.inkSecondary).lineLimit(3)
                .padding(.horizontal, SidebarMetrics.iconStart).padding(.top, 6)
        }
        ForEach(results) { setting in
            let account = setting.account.flatMap(model.account)
            ListRow(title: setting.title, under: account.map(model.displayName) ?? setting.part.name, keys: setting.keys, on: setting == chosen, action: { open(setting) }) {
                if let account { AccountDot(color: account.color, size: 8) } else { Image(systemName: setting.part.symbol) }
            }
            .id(setting.id)
        }
    }

    // MARK: The page

    private var title: String {
        if case .account(let id) = place { return model.displayName(id) }
        return part.name
    }

    private func page(narrow: Bool, width: CGFloat) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    header
                    content
                }
                .frame(maxWidth: 680, alignment: .leading)
                .padding(.horizontal, width < 480 ? 20 : 32).padding(.top, 24).padding(.bottom, 56)
                .frame(maxWidth: .infinity)
            }
            // Each part starts at its top.
            .id(place)
            .overlay(alignment: .top) { if !glass { Fade(color: Theme.canvas, height: 14) } }
            .environment(\.narrowRows, width < 560)
            .environment(\.litSetting, lit)
            .task(id: opened) {
                guard let chosen, opened > 0 else { return }
                // Once the part is there.
                try? await Task.sleep(nanoseconds: 80_000_000)
                guard !Task.isCancelled else { return }
                let place = Findable.id(chosen.title, heading: chosen.heading)
                proxy.scrollTo(place, anchor: .center)
                lit = place
                try? await Task.sleep(nanoseconds: 1_800_000_000)
                if !Task.isCancelled { lit = nil }
            }
        }
    }

    @ViewBuilder private var header: some View {
        if case .account(let id) = place, let account = model.account(id) {
            let summary = signInSummary(model.status(id))
            HeaderWords(title: model.displayName(account), about: summary.text, caution: !summary.ok, dot: account.color)
        } else {
            HeaderWords(title: part.name, about: part.about)
        }
    }

    @ViewBuilder private var content: some View {
        switch place {
        case .account(let id): AccountSettings(accountId: id)
        case .part(let part):
            switch part {
            case .general: GeneralSettings()
            case .look: LookSettings()
            case .conversations: ConversationSettings()
            case .notifications: NotificationSettings()
            case .terminal: TerminalSettings()
            case .keyboard: KeyboardSettings(takesCursor: straightToKeys)
            case .privacy: PrivacySettings()
            case .claude: ClaudeBehaviourSettings()
            case .permissions: ClaudePermissionSettings()
            case .connections: ClaudeConnectionSettings()
            case .plugins: ClaudePluginSettings()
            case .instructions: ClaudeInstructionSettings()
            case .accounts: SharedSettings()
            case .agents: AgentSettings()
            }
        }
    }
}

/// A page's name, and a line about it.
private struct HeaderWords: View {
    let title: String
    let about: String
    var caution = false
    var dot: AccountColor?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 10) {
                if let dot { AccountDot(color: dot, size: 9) }
                Text(title).font(Theme.pageTitle).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle).accessibilityAddTraits(.isHeader)
            }
            Text(about).font(.system(size: 13)).foregroundStyle(caution ? AnyShapeStyle(Theme.caution) : AnyShapeStyle(Theme.inkSecondary))
                .lineSpacing(2).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, -8)
    }
}

/// A part, an account or a search result in the list.
private struct ListRow<Mark: View>: View {
    let title: String
    /// Where it is, for a search result.
    var under: String?
    var keys: String?
    let on: Bool
    let action: () -> Void
    @ViewBuilder var mark: Mark
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: SidebarMetrics.gap) {
                mark.font(.system(size: 13)).foregroundStyle(on ? AnyShapeStyle(Theme.ink) : AnyShapeStyle(Theme.inkSecondary)).frame(width: SidebarMetrics.icon)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 13)).foregroundStyle(Theme.ink).lineLimit(under == nil ? 1 : 2).truncationMode(under == nil ? .middle : .tail)
                        .multilineTextAlignment(.leading)
                    if let under { Text(under).font(.system(size: 11.5)).foregroundStyle(Theme.inkTertiary).lineLimit(1).truncationMode(.middle) }
                }
                Spacer(minLength: 4)
                if let keys { Text(keys.replacingOccurrences(of: " ", with: "")).font(.system(size: 11.5)).foregroundStyle(Theme.inkTertiary).lineLimit(1).fixedSize() }
            }
            .padding(.horizontal, SidebarMetrics.iconStart).padding(.vertical, under == nil ? 0 : 5)
            .frame(minHeight: SidebarMetrics.row, alignment: .leading)
            .background(on ? AnyShapeStyle(Theme.selected) : hovering ? AnyShapeStyle(Theme.hover) : AnyShapeStyle(.clear),
                        in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Sets a panel apart from the page it lies over.
private struct Raised: ViewModifier {
    @Environment(\.lanesGlass) private var glass
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
        content.background { if glass { shape.fill(.regularMaterial) } else { shape.fill(Theme.surface) } }
            .clipShape(shape)
            .overlay(shape.strokeBorder(Theme.line, lineWidth: 1))
            .background { shape.fill(.black.opacity(0.3)).shadow(color: .black.opacity(scheme == .dark ? 0.5 : 0.18), radius: 20, y: 8) }
    }
}

/// The keys of Settings, wherever the cursor is: up and down go through the parts, Escape goes back.
/// While it's open nothing typed reaches the conversation under it, which gets its cursor back after.
private struct SettingsKeys: NSViewRepresentable {
    let arrow: (Int) -> Void
    let escape: () -> Void
    /// The cursor is in Settings' own search.
    let searching: () -> Bool
    /// Something else lies over Settings and has the keys.
    let asleep: () -> Bool

    func makeNSView(context: Context) -> Listener { Listener(keys: self) }
    func updateNSView(_ view: Listener, context: Context) { view.keys = self }

    final class Listener: NSView {
        var keys: SettingsKeys
        private var monitor: Any?
        private weak var under: NSResponder?
        private weak var home: NSWindow?

        init(keys: SettingsKeys) {
            self.keys = keys
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { fatalError("not used") }

        /// Where a conversation is written to.
        private static func isConversation(_ view: NSResponder?) -> Bool { view is LanesTerminalView || view is MessageField.FieldView }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard let window else { return giveBack() }
            home = window
            if Self.isConversation(window.firstResponder) {
                under = window.firstResponder
                window.makeFirstResponder(nil)
            }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window = self.window, event.window === window, window.attachedSheet == nil, !self.keys.asleep() else { return event }
                return self.take(event, window) ? nil : event
            }
        }

        private func giveBack() {
            guard let home, let under = under as? NSView, under.window === home, !Self.isConversation(home.firstResponder) else { return }
            home.makeFirstResponder(under)
        }

        private func take(_ event: NSEvent, _ window: NSWindow) -> Bool {
            guard event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { return false }
            let hidden = Self.isConversation(window.firstResponder)
            if hidden { window.makeFirstResponder(nil) }
            let field = window.firstResponder as? NSTextView
            // Half-typed Chinese or Japanese uses these keys itself.
            if field?.hasMarkedText() == true { return false }
            let elsewhere = field != nil && !keys.searching()
            switch event.keyCode {
            case 53:
                // Out of a field on the page first.
                if elsewhere { window.makeFirstResponder(nil) } else { keys.escape() }
                return true
            case 125 where !elsewhere: keys.arrow(1); return true
            case 126 where !elsewhere: keys.arrow(-1); return true
            default: return hidden
            }
        }
    }
}
