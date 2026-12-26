import SwiftUI
import AppKit
import LanesCore

/// ⌘K: type a few letters to reach any conversation, folder, account or action.
struct CommandPalette: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.lanesGlass) private var glass
    @State private var text = ""
    @State private var selected = 0
    @State private var pointer = NSEvent.mouseLocation
    /// What had the cursor before the panel opened: it gets it back.
    @State private var before: NSResponder?
    @FocusState private var focused: Bool
    @State private var said: [AppModel.FoundConversation] = []

    private enum Group: String { case waiting = "Needs you", projects = "Projects", recent = "Recent", start = "Start a session in", actions = "Actions", accounts = "Accounts",
                                 earlier = "Earlier conversations", said = "Where it was said" }

    private struct Entry: Identifiable {
        let id: String
        var group = Group.actions
        var symbol = ""
        let title: String
        /// Beside the title, quieter: the folder it's in.
        var place = ""
        /// At the row's end: a keyboard shortcut, or whose it is.
        var keys = ""
        var whose: Whose?
        /// In place of the symbol: the agent it's about.
        var agent: Maker?
        /// A conversation's id: it can also open beside the others.
        var session: UUID?
        var mark = ConversationMark.none
        /// In its colour, when it's a project.
        var tint: AccountColor?
        let run: () -> Void
    }

    var body: some View {
        let entries = results, grouped = query.isEmpty
        ZStack(alignment: .top) {
            Color.black.opacity(colorScheme == .dark ? 0.35 : 0.12).ignoresSafeArea().onTapGesture(perform: close).accessibilityHidden(true)
            VStack(spacing: 0) {
                field(entries)
                Rectangle().fill(Theme.line).frame(height: 1)
                if entries.isEmpty {
                    Text("Nothing matches “\(query)”").font(.system(size: 13)).foregroundStyle(Theme.inkSecondary).lineLimit(1)
                        .frame(maxWidth: .infinity).frame(height: 96).padding(.horizontal, 24)
                } else {
                    list(entries, grouped: grouped)
                }
                Rectangle().fill(Theme.line).frame(height: 1)
                footer(entries.indices.contains(selected) ? entries[selected] : nil)
            }
            .background(Theme.surface)
            .background { if glass { Rectangle().fill(.regularMaterial) } }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
            .background { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.black.opacity(0.4)).shadow(color: .black.opacity(colorScheme == .dark ? 0.6 : 0.22), radius: 32, y: 14) }
            .frame(maxWidth: 620).padding(.horizontal, 24).padding(.top, 84)
            .accessibilityElement(children: .contain).accessibilityLabel("Go to anything")
        }
        .onAppear {
            before = (NSApp.keyWindow ?? NSApp.windows.first { $0.isVisible && $0.canBecomeMain })?.firstResponder
            text = model.paletteText
            model.paletteText = ""
            focused = true
        }
        .onChange(of: text) { _, _ in selected = 0 }
        .task(id: text) {
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled else { return }
            if text.count > 1 { model.readEarlier() }
            said = text.count > 2 ? await model.search(text) : []
        }
        .onDisappear(perform: giveBackCursor)
    }

    private var query: String { text.trimmingCharacters(in: .whitespaces) }

    // MARK: Parts

    private func field(_ entries: [Entry]) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").font(.system(size: 15)).foregroundStyle(Theme.inkTertiary).frame(width: 20)
            TextField("", text: $text).prompt("Find a conversation, a folder or an action", shown: text.isEmpty)
                .textFieldStyle(.plain).font(.system(size: 16)).foregroundStyle(Theme.ink).focused($focused)
                .accessibilityLabel("Search")
                .onSubmit { run(entries) }
                .onKeyPress(keys: [.return], phases: .down) { press in
                    guard press.modifiers.contains(.command) else { return .ignored }
                    run(entries, beside: true)
                    return .handled
                }
                .onKeyPress(keys: [.downArrow, .upArrow]) { press in move(press.key == .downArrow ? 1 : -1, entries); return .handled }
                .onKeyPress(characters: CharacterSet(charactersIn: "\u{0e}\u{10}np"), phases: [.down, .repeat]) { press in
                    // ⌃N and ⌃P, as in any list on the Mac.
                    guard press.modifiers.contains(.control) else { return .ignored }
                    move(["n", "\u{0e}"].contains(press.characters) ? 1 : -1, entries)
                    return .handled
                }
                .onKeyPress(.escape) { close(); return .handled }
        }
        .padding(.horizontal, 16).frame(height: 50)
    }

    private func list(_ entries: [Entry], grouped: Bool) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                        if grouped || [.earlier, .said].contains(entry.group), index == 0 || entries[index - 1].group != entry.group {
                            Text(entry.group.rawValue).font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(entry.group == .waiting ? AnyShapeStyle(Theme.caution) : AnyShapeStyle(Theme.inkTertiary))
                                .padding(.leading, 10).padding(.top, index == 0 ? 4 : 10).padding(.bottom, 4)
                                .accessibilityAddTraits(.isHeader)
                        }
                        row(entry, on: index == selected).id(index)
                            .onTapGesture { selected = index; run(entries, beside: NSApp.currentEvent?.modifierFlags.contains(.command) == true) }
                            .onContinuousHover { phase in
                                // Only when the pointer itself moved, not when the list moved under it.
                                guard case .active = phase, NSEvent.mouseLocation != pointer else { return }
                                pointer = NSEvent.mouseLocation
                                if selected != index { selected = index }
                            }
                    }
                }
                .padding(8)
            }
            .frame(maxHeight: 396).fixedSize(horizontal: false, vertical: true)
            .onChange(of: selected) { _, now in proxy.scrollTo(now) }
        }
    }

    private func row(_ entry: Entry, on: Bool) -> some View {
        HStack(spacing: 10) {
            SwiftUI.Group {
                if entry.mark != .none, entry.mark != .asleep {
                    MarkIcon(mark: entry.mark, maker: entry.session.map(model.maker(of:)) ?? .claude)
                } else if let agent = entry.agent {
                    MakerMark(maker: agent, size: 14)
                } else if let tint = entry.tint {
                    ProjectGlyph(symbol: entry.symbol, color: tint, size: 13)
                } else {
                    Image(systemName: entry.symbol).font(.system(size: 13)).foregroundStyle(on ? AnyShapeStyle(Theme.ink) : AnyShapeStyle(Theme.inkSecondary))
                }
            }
            .frame(width: 20)
            Text(entry.title).font(.system(size: 13)).foregroundStyle(Theme.ink).lineLimit(1).layoutPriority(1)
            if !entry.place.isEmpty { Text(entry.place).font(.system(size: 13)).foregroundStyle(Theme.inkTertiary).lineLimit(1).truncationMode(entry.group == .projects ? .tail : .middle) }
            Spacer(minLength: 12)
            if let whose = entry.whose {
                HStack(spacing: 6) {
                    WhoseSign(whose: whose)
                    Text(model.name(whose)).font(.system(size: 12)).foregroundStyle(Theme.inkSecondary).lineLimit(1).truncationMode(.middle)
                }
                .frame(maxWidth: 170, alignment: .trailing)
            } else if !entry.keys.isEmpty {
                Text(entry.keys).font(.system(size: 12)).foregroundStyle(Theme.inkTertiary)
            }
        }
        .padding(.horizontal, 10).frame(height: 34)
        .background(on ? AnyShapeStyle(Theme.selected) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    private func footer(_ entry: Entry?) -> some View {
        HStack(spacing: 16) {
            hint("↩", entry?.session == nil ? "Choose" : "Open")
            if entry?.session != nil, !model.selectedSessions.isEmpty { hint("⌘↩", "Open beside") }
            Spacer()
            hint("↑↓", "Move")
            hint("esc", "Close")
        }
        .padding(.horizontal, 18).frame(height: 34)
        .accessibilityHidden(true)
    }

    private func hint(_ keys: String, _ what: String) -> some View {
        HStack(spacing: 5) {
            Text(keys).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.inkSecondary)
                .padding(.horizontal, 5).frame(minWidth: 18, minHeight: 17)
                .background(Theme.selected, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            Text(what).font(.system(size: 11.5)).foregroundStyle(Theme.inkTertiary)
        }
    }

    // MARK: Choosing

    private func move(_ step: Int, _ entries: [Entry]) {
        guard !entries.isEmpty else { return }
        selected = (selected + step + entries.count) % entries.count
    }

    private func close() { model.showPalette = false }

    private func giveBackCursor() {
        // A box's text is edited by the window's own editor, which is gone by now: skip that one.
        if let view = before as? NSView, let window = view.window, (view as? NSTextView)?.isFieldEditor != true {
            DispatchQueue.main.async { window.makeFirstResponder(view) }
        } else if let id = model.focusedSession, model.showsChat(id) {
            model.chat(id).focusRequests += 1
        }
    }

    private func run(_ entries: [Entry], beside: Bool = false) {
        guard entries.indices.contains(selected) else { return }
        let entry = entries[selected]
        if entry.session == nil || beside { giveBackCursor() }
        before = nil
        close()
        if beside, let id = entry.session { model.showBeside(id) } else { entry.run() }
    }

    // MARK: What there is

    /// Saved conversations not in the sidebar: by name, then by what was said in them.
    private func older(_ query: String) -> [Entry] {
        func entry(_ item: ConversationHistory.Entry, _ account: Account, _ group: Group, _ place: String) -> Entry {
            Entry(id: "\(group.rawValue)-\(item.id)", group: group, symbol: "clock", title: item.title, place: place, whose: .account(account)) { model.openEarlier(item, accountId: account.id) }
        }
        func score(_ title: String, _ folder: String) -> Int? { FuzzyMatch.score(query, in: title + " " + model.placeName(folder)).flatMap { $0 >= 60 ? $0 : nil } }
        let claudes = model.accounts.flatMap { account in
            model.earlier(account.id).prefix(1_500).compactMap { item in score(item.title, item.folder).map { ($0, item.lastUsed, entry(item, account, .earlier, model.placeName(item.folder)), item.id) } }
        }
        // What the other agents' programs have saved, once they've said.
        let others = model.makersShown.flatMap { maker in
            model.earlier(of: maker).compactMap { item in
                score(item.title, item.folder).map { ($0, item.lastActive, Entry(id: "\(Group.earlier.rawValue)-\(item.id)", group: .earlier, symbol: "clock", title: Redaction.text(item.title), place: model.placeName(item.folder), whose: .agent(maker)) { model.openEarlier(item, with: maker) }, item.id) }
            }
        }
        let named = (claudes + others).sorted { ($0.0, $0.1) > ($1.0, $1.1) }.prefix(6)
        let known = Set(named.map(\.3))
        return named.map(\.2)
            + said.filter { !known.contains($0.id) }.prefix(6).map { hit in
                Entry(id: "\(Group.said.rawValue)-\(hit.id)", group: .said, symbol: "clock", title: hit.entry.title, place: hit.excerpt.replacingOccurrences(of: "«", with: "").replacingOccurrences(of: "»", with: ""),
                      whose: hit.whose) { model.open(hit) }
            }
    }

    private var results: [Entry] {
        let query = query
        let records = model.records.sorted { model.lastActive($0) > model.lastActive($1) }
        let projects = model.projects.map { $0.sorted { model.lastActive(in: $0) > model.lastActive(in: $1) } } ?? []
        let places = projects.map { project in
            Entry(id: "project-" + project.id.uuidString, group: .projects, symbol: project.symbol, title: project.name, place: project.goal, keys: project.archived ? "Archived" : "Project", tint: project.color) { model.openProject(project.id) }
        }
        // A project's own conversation is the project.
        let conversations = records.filter { model.projectLed(by: $0.id) == nil || model.activity(of: $0.id).needsYou }.map { record in
            let mark = model.mark(record.id, record: record), title = model.title(of: record.id), folder = model.placeName(record.folder)
            return Entry(id: record.id.uuidString, group: model.activity(of: record.id).needsYou ? .waiting : .recent, symbol: record.kind == .terminal ? "apple.terminal" : "text.bubble",
                         title: title, place: model.project(record.project).map { $0.name == title ? "" : $0.name } ?? (folder == title ? "" : folder), whose: model.whose(record),
                         session: record.id, mark: mark) { model.show(record.id) }
        }
        let folders = model.recentFolders(for: .claude, limit: 12).map { item in
            Entry(id: "folder-" + item.folder.path, group: .start, symbol: "folder", title: item.folder.folderName, place: model.paths.displayPath(item.folder.deletingLastPathComponent()),
                  whose: .account(item.account)) { model.startSession(accountId: item.account.id, folder: item.folder) }
        }
        let accounts = model.accounts.map { account in
            Entry(id: account.id.uuidString, group: .accounts, symbol: "person.crop.circle", title: model.displayName(account), keys: "Account") { model.openPage(.account(account.id)) }
        }
        guard !query.isEmpty else {
            // Before anything's typed: what's waiting, the latest, then the usual places to go. The
            // one that's open is left out, so ⌘K and Return goes back to the one before.
            let others = conversations.filter { model.selectedSessions != [$0.session] }
            let open = zip(projects, places).filter { !$0.0.archived && $0.0.id != model.shownProject?.id }.map(\.1)
            return others.filter { $0.group == .waiting } + open.prefix(3) + others.filter { $0.group == .recent }.prefix(5)
                + folders.prefix(3) + actions.prefix(4)
        }
        // A session's link, pasted: open it, as whichever account it belongs to.
        if let id = RemoteSession.id(in: query) {
            return model.accounts.map { account in
                Entry(id: "link-" + account.id.uuidString, group: .accounts, symbol: "laptopcomputer", title: "Open this session as \(model.displayName(account))", whose: .account(account)) {
                    model.openRemoteSession(RemoteSession(id: id, name: ""), of: account.id)
                }
            }
        }
        let remote = model.remoteSessions.map { item in
            Entry(id: "remote-" + item.session.id, group: .recent, symbol: "laptopcomputer", title: item.session.name, place: "On another computer", whose: .account(item.account)) { model.openRemoteSession(item.session, of: item.account.id) }
        }
        // What can be done with an agent comes before the conversations it has.
        let all = places.map { (45, $0) } + conversations.enumerated().map { (40 - min($0, 40), $1) } + remote.map { (30, $0) } + actions.map { ($0.agent == nil ? 20 : 45, $0) }
            + folders.map { folder in (10, named(folder, "New session in \(folder.title)")) } + accounts.map { (10, $0) }
        let found = all.compactMap { weight, entry -> (score: Int, weight: Int, entry: Entry)? in
            // In its own name counts for more than in where it is.
            let named = FuzzyMatch.score(query, in: entry.title).map { $0 + 12 }, anywhere = FuzzyMatch.score(query, in: "\(entry.title) \(entry.place) \(model.name(entry.whose))")
            return [named, anywhere].compactMap { $0 }.max().map { ($0, weight, entry) }
        }
        // Once something matches whole words, letters scattered through a name are only noise.
        let best = found.map(\.score).max() ?? 0
        return found.filter { best < 60 || $0.score * 2 >= best }
            .sorted { $0.score * 4 + $0.weight > $1.score * 4 + $1.weight }.prefix(12).map(\.entry) + older(query)
    }

    /// The same row under a name that says what it does, when it isn't under its heading.
    private func named(_ entry: Entry, _ title: String) -> Entry {
        Entry(id: entry.id, group: entry.group, symbol: entry.symbol, title: title, place: entry.place, whose: entry.whose, agent: entry.agent, run: entry.run)
    }

    private var actions: [Entry] {
        var list = [
            Entry(id: "new", symbol: "square.and.pencil", title: "New session", keys: "⌘N") { model.openNewSession() },
            Entry(id: "newProject", symbol: "plus.square.on.square", title: "New project", keys: "⌥⌘N") { model.makeProject() },
            Entry(id: "projects", symbol: "square.stack.3d.up", title: "Projects", keys: "⌥⌘P") { model.openPage(.projects) },
            Entry(id: "terminal", symbol: "apple.terminal", title: "New terminal") { model.openNewSession(kind: .terminal) },
            Entry(id: "history", symbol: "clock", title: "All conversations") { model.openPage(.history(nil)) },
            Entry(id: "schedules", symbol: "calendar", title: "Scheduled sessions") { model.openPage(.schedules) },
            Entry(id: "remote", symbol: "laptopcomputer", title: "Sessions on other computers") { model.openPage(.remote) },
            Entry(id: "grid", symbol: "square.grid.2x2", title: "Show running conversations side by side") { model.showRunningSideBySide() },
            Entry(id: "accounts", symbol: "person.2", title: "Accounts") { model.openPage(.home) },
            Entry(id: "account", symbol: "person.badge.plus", title: "Add an account", keys: "⇧⌘N") { model.pendingAddAccount = true },
            Entry(id: "agents", symbol: "square.on.square", title: "Other agents", place: "Codex, Grok and Gemini") { model.openSettings(.agents) },
            Entry(id: "settings", symbol: "gearshape", title: "Settings", keys: "⌘,") { model.openSettings() },
            Entry(id: "sidebar", symbol: "sidebar.left", title: model.sidebarShown ? "Hide the sidebar" : "Show the sidebar", keys: "⌃⌘S") {
                withAnimation(.easeOut(duration: 0.18)) { model.sidebarShown.toggle() }
            },
        ]
        let ready = model.makersShown.filter { model.crew.status($0).isReady }
        list.insert(contentsOf: ready.map { maker in Entry(id: "start-" + maker.rawValue, title: "New session with \(maker.name)", agent: maker) { model.openNewSession(accountId: maker.lane) } }, at: 1)
        if !model.waiting.isEmpty { list.insert(Entry(id: "next", symbol: "hand.raised", title: "Next that needs you", keys: "⌘J") { model.openNextWaiting() }, at: 0) }
        if let id = model.focusedSession, model.canChat(id) || model.maker(of: id) != .claude {
            let chat = model.showsChat(id)
            if model.canChat(id) { list.append(Entry(id: "toggle", symbol: chat ? "apple.terminal" : "text.bubble", title: chat ? "Show the terminal" : "Show the chat", keys: "⌥⌘T") { model.toggleChat(id) }) }
            list.append(Entry(id: "details", symbol: "info.circle", title: "Conversation details", keys: "⌘I") { BarState.shared.details = id })
            if chat { list.append(Entry(id: "changes", symbol: "plus.forwardslash.minus", title: "See what changed", place: "This conversation") { model.chat(id).panel = .changes(nil) }) }
        }
        if let id = model.focusedSession, let record = model.record(id), record.kind == .claude, model.showsChat(id) {
            list.append(Entry(id: "agent", symbol: "slider.horizontal.3", title: "Choose the agent and model", place: "This conversation", keys: "⌥⌘M") { model.chooseAgent(id) })
            for choice in model.others(for: record) {
                let whose = choice.account.flatMap(model.account).map(Whose.account)
                list.append(Entry(id: "over-\(choice.maker.rawValue)-\(choice.account?.uuidString ?? "")", title: "Go on with \(choice.maker.name)", place: "This conversation", whose: whose, agent: choice.maker) { model.choose(choice, for: id) })
            }
        }
        if let project = model.shownProject {
            let name = "In “\(project.name)”"
            if !project.paused { list.append(Entry(id: "newChat", symbol: "plus.bubble", title: "New chat in this project", place: name, keys: "⌃⌘N") { model.newChat(in: project.id) }) }
            for (tab, symbol) in [(OverviewTab.context, "doc.on.doc"), (.instructions, "text.book.closed"), (.memory, "note.text"), (.scheduled, "calendar")] {
                list.append(Entry(id: "overview-" + tab.rawValue, symbol: symbol, title: "Project \(tab.rawValue)", place: name) { model.openOverview(project.id, at: tab) })
            }
            list.append(Entry(id: "projectSettings", symbol: "slider.horizontal.3", title: "Project settings", place: name) { ProjectDesk.shared.settings = project.id })
        }
        if let id = model.focusedSession, let record = model.record(id) {
            list.append(Entry(id: "pin", symbol: "pin", title: record.pinned ? "Unpin this conversation" : "Pin this conversation") { model.setPinned(id, !record.pinned) })
            if model.canSave(record) { list.append(Entry(id: "markdown", symbol: "square.and.arrow.down", title: "Save this conversation as Markdown") { model.saveAsMarkdown(id) }) }
        }
        for (name, grouping) in [("by account", SidebarArrangement.Grouping.account), ("by project", .project), ("by day", .none)] where grouping != model.preferences.sidebar.grouping {
            list.append(Entry(id: "group-" + grouping.rawValue, symbol: "sidebar.left", title: "Group conversations \(name)") { model.updatePreferences { $0.sidebar.grouping = grouping } })
        }
        for (name, look) in [("Match the Mac", Preferences.Appearance.system), ("Light", .light), ("Dark", .dark), ("Glass", .glass), ("Matrix", .matrix)] where look != model.preferences.appearance {
            list.append(Entry(id: "look-" + look.rawValue, symbol: "circle.lefthalf.filled", title: "Look: \(name)") { model.updatePreferences { $0.appearance = look } })
        }
        return list
    }
}
