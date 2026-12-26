import SwiftUI
import AppKit
import LanesCore

/// New session, the app's front door: a greeting, the writing box, and where Claude works. Or a
/// terminal, or an earlier conversation from Claude Code's own list.
struct NewSessionPage: View {
    /// True while the form's switch is on Terminal: the page goes black, like the terminal it opens.
    @State private var terminalChosen = false
    @Environment(\.lanesGlass) private var glass
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { page in
            ScrollView { NewSessionForm(pageHeight: page.size.height) }
        }
        // In the Glass look, a dark tint over the blur rather than black.
        .background(terminalChosen ? AnyShapeStyle(Color.black.opacity(glass ? 0.45 : 1)) : AnyShapeStyle(Theme.canvas))
        .environment(\.colorScheme, terminalChosen ? .dark : colorScheme)
        .animation(.easeOut(duration: 0.2), value: terminalChosen)
        .onPreferenceChange(TerminalChosenKey.self) { terminalChosen = $0 }
    }
}

/// Tells the page which way the form's Claude or Terminal switch points.
struct TerminalChosenKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

/// The page's content, separate from its scroll view so it can also be drawn to a picture.
struct NewSessionForm: View {
    @Environment(AppModel.self) private var model
    @State private var accountId: UUID?
    @State private var folder: URL?
    /// True once the person chose the folder (from the list, Finder or Open Another Folder),
    /// so picking an account no longer moves it to that account's most recent folder.
    @State private var folderPickedByHand = false
    /// Set when the form starts with a given account (pictures); otherwise the page's preset applies.
    private let startsPreset: Bool
    @State private var name = ""
    @State private var earlier = false
    /// Whose earlier conversation: another agent's. nil: the Claude account's.
    @State private var earlierWith: Maker?
    /// nil until the person says: as Settings has it for the account.
    @State private var remoteControl: Bool?
    /// An agent (the default) or a terminal.
    @State private var kind: SessionRecord.Kind = .claude
    /// The full form: account, folder, name, Remote Control, earlier conversation.
    @State private var showMore = false
    /// Saved conversations for the chosen folder: in this account, and in ~/.claude.
    @State private var saved: SavedConversations?
    /// The page's height, to put a short form in its middle.
    private let pageHeight: CGFloat
    /// What the start page's box holds: its words, who gets them, and how they work.
    @State private var start = StartDraft.shared
    /// The branch the folder is on now.
    @State private var branch: String?
    /// Something from Finder is over the page.
    @State private var dropping = false

    struct SavedConversations: Equatable {
        var here: Int?
        var standard: Int?
    }

    /// `expanded`, `earlier` and `kind` open the form as More options, Earlier conversation and
    /// the Claude or Terminal switch would (pictures).
    init(accountId: UUID? = nil, folder: URL? = nil, expanded: Bool = false, earlier: Bool = false,
         kind: SessionRecord.Kind = .claude, pageHeight: CGFloat = 860) {
        self.pageHeight = pageHeight
        _accountId = State(initialValue: accountId)
        _folder = State(initialValue: folder)
        _showMore = State(initialValue: expanded)
        _earlier = State(initialValue: earlier && kind == .claude)
        _kind = State(initialValue: kind)
        startsPreset = accountId != nil
    }

    var body: some View {
        let blocker = startBlocker
        let terminal = kind == .terminal
        VStack(spacing: 0) {
            // Claude or a terminal. Not while resuming a conversation (that's Claude's), and not
            // before there's an account to start either for.
            Group {
                if !earlier, !model.accounts.isEmpty {
                    WordSwitch(choice: $kind, options: [(.claude, model.makersShown.isEmpty ? "Claude" : "Agent", model.makersShown.isEmpty ? "Start Claude Code in a folder" : "Start an agent in a folder"),
                                                         (.terminal, "Terminal", "Open a terminal in a folder, where claude uses the account")])
                }
            }
            .frame(height: Theme.barHeight)
            if blocker == nil, showMore {
                options.frame(maxWidth: 560).padding(.top, 24)
                Spacer(minLength: 40)
            } else {
                // A little above the middle, where the eye rests.
                Spacer(minLength: 24).frame(maxHeight: .infinity)
                VStack(spacing: 24) {
                    Text(terminal ? "Where should the terminal open?" : blocker != nil ? "Welcome to Lanes" : GreetingWords.now())
                        .font(Theme.greeting(32)).foregroundStyle(Theme.ink)
                        .multilineTextAlignment(.center).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    if let blocker {
                        blockerView(blocker)
                    } else if terminal {
                        terminalPlaces
                    } else {
                        StartBox {
                            // The form goes on from what the box says.
                            if let picked = start.folder { folder = picked; folderPickedByHand = true }
                            if let picked = start.agents(in: start.folder, model).first(where: { $0.maker == .claude })?.account { accountId = picked }
                            showOptions(true)
                        }
                    }
                }
                .frame(maxWidth: 660)
                Spacer(minLength: 24).frame(maxHeight: .infinity)
                Color.clear.frame(height: Theme.barHeight * 1.5)
            }
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, minHeight: pageHeight)
        .contentShape(Rectangle())
        .onDrop(of: [.fileURL], isTargeted: $dropping) { providers in
            WritingBox<EmptyView>.load(providers, into: dropped)
            return true
        }
        .overlay {
            if dropping {
                RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(Theme.accent, lineWidth: 1.5)
                    .overlay(alignment: .bottom) {
                        Text("Drop a folder to work in it").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.ink)
                            .padding(.horizontal, 14).frame(height: 34).background(Theme.bubble, in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
                            .padding(.bottom, 28)
                    }
                    .padding(8).allowsHitTesting(false)
            }
        }
        .preference(key: TerminalChosenKey.self, value: terminal)
        .onAppear { if !startsPreset { applyPreset() } }
        .onChange(of: accountId) { _, _ in
            // Follow the account to its most recent folder, unless one was picked by hand.
            if folder == nil || !folderPickedByHand { folder = recentFolders.first }
        }
        .onChange(of: earlierWith.flatMap { model.crew.earlier[$0]?.readAt }) { _, _ in if earlier, let earlierWith { lookFor(earlierWith) } }
        .task(id: folder) { branch = await Task.detached { [folder] in folder.flatMap(Worktree.branch) }.value }
        .task(id: "\(accountId?.uuidString ?? "")|\(folder?.path ?? "")|\(earlier)") { countSaved() }
    }

    /// A folder is where to work; anything else goes with the message.
    private func dropped(_ urls: [URL]) {
        for url in urls {
            let what = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
            if what?.isDirectory == true, what?.isPackage != true {
                if kind == .terminal, !showMore { open(url) } else if showMore { folder = model.asListed(url); folderPickedByHand = true } else { start.dropped = url }
            } else if kind == .claude, !start.files.contains(url) {
                start.files.append(url)
            }
        }
    }

    private func showOptions(_ on: Bool) {
        withAnimation(.easeOut(duration: 0.15)) {
            showMore = on
            if !on { earlier = false }
        }
    }

    // MARK: A terminal, the quick way

    /// Recent folders, one click each, or another folder.
    private var terminalPlaces: some View {
        VStack(spacing: 0) {
            ForEach(quickFolders, id: \.folder) { item in
                QuickFolderRow(folder: item.folder, account: item.account) { begin(accountId: item.account.id, folder: item.folder) }
            }
            HStack(spacing: 8) {
                Button(action: openAnotherFolder) { Text(quickFolders.isEmpty ? "Choose a folder…" : "Another folder…") }
                    .buttonStyle(quickFolders.isEmpty ? AnyButtonStyle(PrimaryButtonStyle()) : AnyButtonStyle(ComposerButtonStyle()))
                if !quickFolders.isEmpty { Spacer(minLength: 0) }
                Button("More options") { showOptions(true) }.buttonStyle(ComposerButtonStyle()).help("Choose the account, or name the terminal")
            }
            .padding(.horizontal, 3).padding(.top, 8)
        }
        .frame(maxWidth: 520)
    }

    // MARK: The full form

    /// Instead of the quick way: account, folder, name, Remote Control, or an earlier conversation.
    private var options: some View {
        let account = accountId.flatMap { model.account($0) }
        let terminal = kind == .terminal, agents = agents
        // Another maker's agent has its own sign-in, and no account here.
        let usesAccount = terminal || (earlier ? earlierWith == nil : agents.contains { $0.maker == .claude }), others = terminal || !earlier ? [] : readyAgents
        let signedIn = !usesAccount || account.map { model.status($0.id).auth?.loggedIn == true } ?? false
        let canCopy = folder.map(Worktree.isPossible) ?? false, several = start.isSeveral && !terminal && !earlier
        return VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 6) {
                Text(terminal ? "New terminal" : earlier ? "Earlier conversation" : "New session").font(Theme.pageTitle).foregroundStyle(Theme.ink)
                // Read as Markdown, for `claude`.
                Text(LocalizedStringKey(subtitle)).font(.system(size: 13)).foregroundStyle(Theme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !terminal {
                WordSwitch(choice: Binding(get: { earlier }, set: showEarlier), options: [(false, "New conversation", "Start from nothing"), (true, "Earlier conversation", "Carry on one saved in the folder")])
                    .padding(.leading, -2)
            }
            if !terminal, !earlier {
                step("Who does it", grouped: false) {
                    HStack(spacing: 0) { StartAgents(start: start, picks: agents, folder: folder, canCopy: canCopy) }.padding(.leading, several ? 0 : -7)
                }
            }
            if usesAccount || !others.isEmpty { step(!others.isEmpty ? "Whose" : agents.contains { $0.maker != .claude } && !terminal && !earlier ? "Claude's account" : "Account") {
                ForEach(model.accounts) { candidate in
                    ChoiceRow(selected: usesAccount && candidate.id == accountId) { (accountId, earlierWith) = (candidate.id, nil) } label: { AccountLine(account: candidate) }
                }
                ForEach(others) { maker in
                    ChoiceRow(selected: maker == earlierWith) { lookFor(maker) } label: {
                        MakerMark(maker: maker, size: 13).frame(width: 16)
                        Text(maker.name).foregroundStyle(Theme.ink)
                        Spacer(minLength: 8)
                        Text(AgentState(model.crew.status(maker)).words(model.crew.status(maker))).font(.system(size: 12)).foregroundStyle(Theme.inkSecondary)
                    }
                }
            } }
            step("Folder") {
                ForEach(folderChoices, id: \.self) { url in
                    ChoiceRow(selected: url == folder) {
                        folder = url
                        folderPickedByHand = true
                    } label: { FolderLine(folder: url) }
                }
                ChoiceRow(selected: false, action: chooseFolder) {
                    Image(systemName: "plus").font(.system(size: 11)).foregroundStyle(Theme.inkTertiary).frame(width: 16)
                    Text("Another folder…").foregroundStyle(Theme.inkSecondary)
                }
            }
            if let earlierWith, earlier { step("Conversation") { EarlierPicks(maker: earlierWith, folder: folder) } }
            if !earlier {
                step("Name", grouped: false) {
                    TextField("", text: $name)
                        .prompt(terminal ? "Optional. Lanes names it after the folder." : "Optional. It gets a name by itself.", shown: name.isEmpty)
                        .textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(Theme.ink)
                        .padding(.horizontal, 12).frame(height: 34)
                        .background(Theme.bubble, in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
                        .onSubmit(begin)
                        .accessibilityLabel("Name")
                }
            }
            if !terminal, !earlier {
                step(several ? "How they work" : "How it works", grouped: false) {
                    HStack(spacing: 0) {
                        if several { SeveralPlaceMenu(start: start, canCopy: canCopy, branch: branch) } else if canCopy { StartCopyMenu(copy: $start.copy, branch: branch) }
                        if !several, let pick = agents.first { StartAgentMode(pick: pick) { start.pick($0, at: 0, from: agents) } }
                    }
                    .padding(.leading, -7)
                }
                if !message.isEmpty {
                    step("First message", grouped: false) {
                        Text(message).font(.system(size: 13)).foregroundStyle(Theme.ink).lineLimit(3)
                            .padding(.horizontal, 12).padding(.vertical, 9).frame(maxWidth: .infinity, alignment: .leading)
                            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
                    }
                }
            }
            if !terminal, usesAccount {
                Toggle(isOn: Binding(get: { remoteControl ?? accountId.map(model.startsRemote) ?? true }, set: { remoteControl = $0 })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Remote Control").font(.system(size: 13)).foregroundStyle(Theme.ink)
                        Text("Use it from claude.ai/code and the Claude app too, signed in to \(account.map(model.displayName) ?? "this account").")
                            .font(.system(size: 12)).foregroundStyle(Theme.inkSecondary).fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(QuietToggleStyle()).accessibilityLabel("Remote Control")
            }
            VStack(alignment: .leading, spacing: 8) {
                if let preparing = model.together.preparing { GettingReady(preparing: preparing) }
                if several, !canCopy, !start.onlyAnswers, let folder {
                    Notice(kind: .warning, text: "\(folder.folderName) isn't a git project, so they'd all work in the same folder and can overwrite each other's changes. You can let them only answer instead.")
                }
                if earlier, earlierWith == nil {
                    Notice(kind: .info, text: "Don't pick a conversation that's still open somewhere else, such as in the Claude app.")
                    if let account, folder != nil, let saved { savedNotice(saved, account: account) }
                }
                if terminal {
                    // A terminal opens either way; Claude Code in it needs the sign-in. Only once
                    // Lanes knows, not while it's still checking.
                    if let account, model.status(account.id).auth?.loggedIn == false {
                        Notice(kind: .info, text: "This account isn't signed in. The terminal still opens; to use Claude Code in it, sign in on the account's page.")
                    }
                } else if usesAccount, account != nil, !signedIn {
                    Notice(kind: .warning, text: "This account isn't signed in. Sign in on its page first.")
                }
            }
            HStack {
                Button("Fewer options") { showOptions(false) }.buttonStyle(ComposerButtonStyle()).padding(.leading, -7).help("Back to the start page")
                Spacer()
                if !earlier || earlierWith == nil { Button(earlier ? "Show conversations" : terminal ? "Open terminal" : "Start session", action: begin)
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(usesAccount && account == nil || folder == nil || (!signedIn && !terminal) || several && (agents.count < 2 || message.isEmpty) || model.together.preparing != nil) }
            }
        }
    }

    // MARK: Parts

    /// Why no session can start yet: there's no account, or none is signed in (a terminal
    /// doesn't need a sign-in).
    private enum Blocker { case noAccount, signedOut(Account) }

    private var startBlocker: Blocker? {
        // Any agent that's ready can start, with or without a Claude account.
        if kind == .claude, model.makersShown.contains(where: { model.crew.status($0).isReady }) { return nil }
        guard let first = model.accounts.first else { return .noAccount }
        if kind == .terminal { return nil }
        let statuses = model.accounts.map { model.status($0.id) }
        if statuses.contains(where: { $0.auth?.loggedIn == true }) { return nil }
        // Still checking (just after launch): don't flash "sign in first".
        if statuses.contains(where: { $0.auth == nil && $0.authError == nil }) { return nil }
        return .signedOut(first)
    }

    /// Under the form's title, in Markdown.
    private var subtitle: String {
        if earlier, let earlierWith { return "Pick the folder you worked in, then the conversation, wherever you had it: in Terminal, \(earlierWith == .codex ? "in Codex's own app or " : "or ")in an editor. You can read it first. Writing to it carries it on." }
        if earlier { return "Pick the account and the folder you worked in. Claude Code lists the conversations there, and the one you pick continues here." }
        return kind == .terminal ? "Pick the account and the folder. In the terminal, `claude` uses that account." : "Pick who does it, and the folder to work in."
    }

    @ViewBuilder private func blockerView(_ blocker: Blocker) -> some View {
        VStack(spacing: 20) {
            switch blocker {
            case .noAccount:
                Text("Add a Claude account to start. Claude Code works in a folder you choose, signed in to it.")
                    .foregroundStyle(Theme.inkSecondary).multilineTextAlignment(.center)
                Button("Add account…") { model.pendingAddAccount = true }
                    .buttonStyle(PrimaryButtonStyle())
            case .signedOut(let account):
                Text(model.accounts.count == 1 ? "Sign in to \(model.displayName(account)) to start."
                                               : "Sign in to one of your accounts to start.")
                    .foregroundStyle(Theme.inkSecondary)
                Button("Sign in to \(model.displayName(account))…") {
                    model.openPage(.account(account.id))
                    model.pendingSignIn = account.id
                }
                .buttonStyle(PrimaryButtonStyle())
            }
        }
    }

    /// Recent folders (of conversations and terminals), each with the account last used there.
    private var quickFolders: [(folder: URL, account: Account)] {
        model.recentFolders(for: kind, limit: 6)
    }

    /// Whether the account can start what the switch says: Claude needs it signed in, a terminal doesn't.
    private func usable(_ account: Account) -> Bool {
        kind == .terminal || model.status(account.id).auth?.loggedIn == true
    }

    /// Starts Claude, or opens a terminal, in the folder for the account, the quick way.
    private func begin(accountId: UUID, folder: URL) {
        if kind == .terminal {
            model.startTerminal(accountId: accountId, folder: folder)
        } else {
            model.startSession(accountId: accountId, folder: folder)
        }
    }

    /// A folder from Finder: starts at once with its usual account, or the only account that
    /// can start it; otherwise the full form opens to pick the account.
    private func openAnotherFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.message = kind == .terminal ? "Choose the folder the terminal opens in" : "Choose the folder this session works in"
        if panel.runModal() == .OK, let url = panel.url { open(url) }
    }

    private func open(_ url: URL) {
        let candidates = model.accounts.filter(usable)
        if let known = model.lastAccount(for: url), candidates.contains(where: { $0.id == known }) {
            begin(accountId: known, folder: url)
        } else if candidates.count == 1, let only = candidates.first {
            begin(accountId: only.id, folder: url)
        } else {
            folder = model.asListed(url)
            folderPickedByHand = true
            earlier = false
            showMore = true
        }
    }

    private func step<Content: View>(_ title: String, grouped: Bool = true, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.inkSecondary)
            if grouped {
                VStack(spacing: 0, content: content).padding(4)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            } else {
                content()
            }
        }
    }

    /// The recent ones, and the one picked by hand if it isn't among them.
    private var folderChoices: [URL] {
        // Where the agent whose conversation it is has worked comes first.
        var seen = Set<String>()
        let theirs = earlier ? earlierWith.map { model.earlier(of: $0).map(\.folder).filter { seen.insert($0).inserted }.prefix(5).map { URL(fileURLWithPath: $0, isDirectory: true) } } ?? [] : []
        let recent = theirs.isEmpty ? recentFolders : theirs
        return recent + [folder].compactMap { $0 }.filter { !recent.contains($0) }
    }

    /// The selected account's recent folders first, then other recent ones.
    private var recentFolders: [URL] {
        // A folder Lanes keeps for a project isn't one to start anything else in.
        let sorted = model.records.filter { !model.isProjectsOwn($0.folder) }.sorted { $0.lastStartedAt > $1.lastStartedAt }
        let mine = sorted.filter { $0.accountId == accountId }.map { model.projectFolder($0.folder) }
        let others = sorted.filter { $0.accountId != accountId }.map { model.projectFolder($0.folder) }
        var seen = Set<String>()
        return (mine + others).filter { seen.insert($0).inserted }.prefix(5)
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    /// How many conversations the account has saved for the folder, and where they are if none.
    @ViewBuilder private func savedNotice(_ saved: SavedConversations, account: Account) -> some View {
        let home = model.paths.home
        let plural: (Int) -> String = { $0 == 1 ? "1 saved conversation" : "\($0) saved conversations" }
        if let here = saved.here, here > 0 {
            Notice(kind: .info, text: "This account has \(plural(here)) for this folder.")
        } else if let elsewhere = saved.standard, elsewhere > 0 {
            if let standardAccount = model.accounts.first(where: { SharingCoordinator.sameFolder($0.folder, .standard, home: home) }) {
                Notice(kind: .warning, text: "This account has none for this folder. \(plural(elsewhere).capitalizedFirst) are in \(model.displayName(standardAccount)), which uses ~/.claude: choose it above.")
            } else {
                Notice(kind: .warning, text: "This account has none for this folder. \(plural(elsewhere).capitalizedFirst) are in ~/.claude, the folder the Claude app and plain claude use, which isn't in Lanes. To resume those, add it as its own account (Add Account > the folder plain claude uses) and sign it in to the Claude account you used there.")
            }
        } else if saved.here == 0 {
            Notice(kind: .info, text: "This account has no saved conversations for this folder. In Claude Code's list, Ctrl+A shows its other folders.")
        }
    }

    // MARK: Actions

    private func applyPreset() {
        let preset = model.newSessionPreset
        kind = preset.kind
        earlier = preset.earlier
        // Another maker's agent, asked for from its own place in the sidebar: the box, set to it. Once the
        // box is there: it starts afresh as it appears.
        let agent = preset.accountId.flatMap(Maker.init(lane:))
        if let agent, !preset.earlier { DispatchQueue.main.async { start.begin(with: agent) } }
        showMore = preset.earlier || (preset.accountId != nil && agent == nil)
        let lastUsed = model.records.max { $0.lastStartedAt < $1.lastStartedAt }?.accountId
        let signedIn = model.accounts.first { model.status($0.id).auth?.loggedIn == true }?.id
        accountId = [preset.accountId, lastUsed, signedIn, model.accounts.first?.id]
            .compactMap { $0 }.first { model.account($0) != nil }
        folder = recentFolders.first
        earlierWith = nil
        if preset.earlier, let agent { lookFor(agent) }
    }

    private var readyAgents: [Maker] { model.makersShown.filter { model.crew.status($0).isReady } }

    /// The switch between a new conversation and an earlier one: an earlier one is most likely with whoever is picked now.
    private func showEarlier(_ on: Bool) {
        let first = agents.first?.maker ?? .claude, ready = readyAgents
        earlier = on
        guard on else { return }
        if ready.contains(first) { lookFor(first) } else if model.accounts.isEmpty, let any = ready.first { lookFor(any) }
    }

    /// Its folders are known once it has said what it has; the latest is the likeliest.
    private func lookFor(_ maker: Maker) {
        earlierWith = maker
        model.readEarlier(maker)
        if !folderPickedByHand, let latest = model.earlier(of: maker).first { folder = URL(fileURLWithPath: latest.folder, isDirectory: true) }
    }

    private func countSaved() {
        saved = nil
        guard earlier, let account = accountId.flatMap({ model.account($0) }), let folder else { return }
        let home = model.paths.home
        let here = ClaudeSessionFiles.conversationCount(configFolder: account.folder.url(home: home), projectFolder: folder)
        let standard = SharingCoordinator.sameFolder(account.folder, .standard, home: home) ? nil
            : ClaudeSessionFiles.conversationCount(configFolder: ConfigFolder.standard.url(home: home), projectFolder: folder)
        saved = SavedConversations(here: here, standard: standard)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.message = kind == .terminal ? "Choose the folder the terminal opens in" : "Choose the folder this session works in"
        if panel.runModal() == .OK, let url = panel.url {
            folder = model.asListed(url)
            folderPickedByHand = true
        }
    }

    /// What the start page's box holds, as it will be sent.
    private var message: String { MessageFiles.join(start.text.trimmingCharacters(in: .whitespacesAndNewlines), files: start.files.map(\.path)) }

    /// Who does it. Claude, when it's one of them, for the account chosen here.
    private var agents: [AgentPick] {
        start.agents(in: folder, model).map { pick in
            guard pick.maker == .claude else { return pick }
            var pick = pick
            pick.account = accountId
            return pick
        }
    }

    private func begin() {
        guard let folder else { return }
        let typed = name.trimmingCharacters(in: .whitespaces), called = typed.isEmpty ? nil : typed
        if kind == .terminal {
            guard let accountId else { return }
            model.startTerminal(accountId: accountId, folder: folder, name: called)
        } else if earlier {
            guard let accountId else { return }
            model.startSession(accountId: accountId, folder: folder, remoteControl: remoteControl, earlier: true)
        } else {
            model.start(start.order(in: folder, agents, canCopy: Worktree.isPossible(in: folder), name: called, remoteControl: remoteControl)) { [start] went in if went { start.sent() } }
        }
        name = ""
    }
}

/// Two or three words side by side, one of them chosen: quieter than the Mac's own segments.
private struct WordSwitch<Value: Hashable>: View {
    @Binding var choice: Value
    let options: [(value: Value, title: String, help: String)]
    @State private var hovering: Value?

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.value) { option in
                let on = option.value == choice
                Button { withAnimation(.easeOut(duration: 0.15)) { choice = option.value } } label: {
                    Text(option.title).font(.system(size: 12.5))
                        .foregroundStyle(on || hovering == option.value ? AnyShapeStyle(Theme.ink) : AnyShapeStyle(Theme.inkSecondary))
                        .padding(.horizontal, 11).frame(height: 24)
                        .background(on ? AnyShapeStyle(Theme.selected) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).help(option.help)
                .onHover { hovering = $0 ? option.value : nil }
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Theme.hover, in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
    }
}

/// One choice in a list of them, ticked when it's the one.
private struct ChoiceRow<Label: View>: View {
    let selected: Bool
    let action: () -> Void
    @ViewBuilder let label: Label
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                HStack(spacing: 9) { label }.frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.ink).opacity(selected ? 1 : 0)
            }
            .font(.system(size: 13)).lineLimit(1)
            .padding(.horizontal, 10).frame(height: 32)
            .background(selected ? AnyShapeStyle(Theme.selected) : hovering ? AnyShapeStyle(Theme.hover) : AnyShapeStyle(.clear),
                        in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// An account in a list: its dot, its name, and what's left of its limits.
private struct AccountLine: View {
    @Environment(AppModel.self) private var model
    let account: Account

    var body: some View {
        let status = model.status(account.id)
        AccountDot(color: account.color, size: 7).frame(width: 16)
        Text(model.displayName(account)).foregroundStyle(Theme.ink).truncationMode(.middle)
        Spacer(minLength: 8)
        Group {
            if status.auth?.loggedIn == true, let usage = status.usage, usage.hasLimits {
                // What's left, as on the account's own page.
                Text(usage.leftInWords).monospacedDigit()
                    .help(UsageLeftPill.reported(usage.updatedAt))
            } else {
                Text(signInSummary(status).text)
            }
        }
        .font(.system(size: 12)).foregroundStyle(Theme.inkSecondary)
    }
}

/// A folder in a list: its name, then where it is.
private struct FolderLine: View {
    @Environment(AppModel.self) private var model
    let folder: URL

    var body: some View {
        Image(systemName: "folder").font(.system(size: 12)).foregroundStyle(Theme.inkTertiary).frame(width: 16)
        Text(folder.folderName).foregroundStyle(Theme.ink).layoutPriority(1)
        Text(model.paths.displayPath(folder.deletingLastPathComponent())).font(.system(size: 12)).foregroundStyle(Theme.inkTertiary).truncationMode(.middle)
    }
}

/// A recent folder, one click to open a terminal there with its usual account.
private struct QuickFolderRow: View {
    @Environment(AppModel.self) private var model
    let folder: URL
    let account: Account
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                FolderLine(folder: folder)
                Spacer(minLength: 12)
                HStack(spacing: 6) {
                    AccountDot(color: account.color, size: 7)
                    Text(model.displayName(account)).truncationMode(.middle)
                }
                .font(.system(size: 12)).foregroundStyle(Theme.inkSecondary)
                Image(systemName: "arrow.right").font(.system(size: 11)).foregroundStyle(Theme.ink).opacity(hovering ? 1 : 0)
            }
            .font(.system(size: 13)).lineLimit(1)
            .padding(.horizontal, 10).frame(height: 36)
            .background(hovering ? AnyShapeStyle(Theme.hover) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
        .help("Open a terminal here for \(model.displayName(account))")
    }
}
