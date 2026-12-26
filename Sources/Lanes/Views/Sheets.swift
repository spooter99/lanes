import SwiftUI
import AppKit
import LanesCore

/// Adding an account, in one choice: the account you use in Terminal and the Claude app
/// (~/.claude), or another Claude account with its own new folder and its own Chrome profile.
/// Name, colour, an existing folder, browser, email and sharing wait under More options.
struct AddAccountSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    enum Kind: Hashable { case main, another }
    enum FolderChoice: Hashable { case new, existing }

    @State private var kind: Kind = .another
    @State private var name = ""
    @State private var color: AccountColor = .blue
    @State private var folderChoice: FolderChoice = .new
    @State private var existingFolder: URL?
    @State private var ownChromeProfile = true
    @State private var browser: BrowserChoice = .systemDefault
    @State private var email = ""
    @State private var sharing: SharingChoices = .all
    @State private var showMore: Bool
    @State private var mainAuth: AuthStatus?
    @State private var error: String?

    /// `showMore` is for pictures: More options starts open.
    init(showMore: Bool = false) { _showMore = State(initialValue: showMore) }

    var body: some View {
        SheetPage(title: "Add an account") {
            if standardInUse {
                Text(anotherDetail).font(.system(size: 13)).foregroundStyle(Theme.inkSecondary).lineSpacing(2)
            } else {
                VStack(spacing: 6) {
                    ChoiceRow(selected: kind == .main, title: "The account you use in Terminal and the Claude app", detail: mainDetail) { kind = .main }
                    ChoiceRow(selected: kind == .another, title: "Another Claude account", detail: anotherDetail) { kind = .another }
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                Button { withAnimation(.easeOut(duration: 0.15)) { showMore.toggle() } } label: {
                    HStack(spacing: 6) {
                        Text("More options").font(.system(size: 13))
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).rotationEffect(.degrees(showMore ? 90 : 0))
                    }
                    .foregroundStyle(Theme.inkSecondary).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if showMore { ScrollView { options }.frame(maxHeight: 340) }
            }
            if let other = sharedBrowserAccount {
                Notice(kind: .warning, text: "\(model.displayName(other)) opens in this browser too, so both would share one claude.ai sign\u{2011}in there. Give each account its own Chrome profile.")
            }
            if let error { Notice(kind: .error, text: error) }
        } note: {
            VStack(alignment: .leading, spacing: 10) {
                Text("Only accounts that are yours: Anthropic's terms don't allow using someone else's.")
                Button { dismiss(); model.openSettings(.agents) } label: {
                    HStack(spacing: 7) {
                        HStack(spacing: 4) { ForEach(Maker.others) { MakerMark(maker: $0, size: 11) } }.accessibilityHidden(true)
                        Text("Add Codex, Grok or Gemini instead")
                    }
                }
                .buttonStyle(QuietLinkStyle())
            }
        } buttons: {
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(QuietButtonStyle())
            Button(signsInAfter ? "Add and sign in" : "Add account", action: add)
                .keyboardShortcut(.defaultAction)
                .buttonStyle(PrimaryButtonStyle())
        }
        .onAppear {
            kind = standardInUse ? .another : .main
            color = AccountColor.firstUnused(among: model.accounts.map(\.color))
        }
        .task { await checkMainFolder() }
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 16) {
            RowGroup {
                SettingRow(title: "Name", detail: "Once it's signed in, it's named after its email.") {
                    TextField("", text: $name).prompt(defaultName, shown: name.isEmpty).quietField().accessibilityLabel("Name").frame(width: 180)
                }
                RowLine()
                ColorRow(selection: $color)
                if kind == .another {
                    RowLine()
                    SettingRow(title: "Email", detail: "Fills in the sign-in page.") {
                        TextField("", text: $email).prompt("Optional", shown: email.isEmpty).quietField().accessibilityLabel("Email").frame(width: 180)
                    }
                }
            }
            RowGroup {
                if kind == .another {
                    SettingRow(title: "Folder", detail: folderChoice == .new ? model.paths.displayPath(newFolderURL)
                                                                             : existingFolder.map { model.paths.displayPath($0) } ?? "No folder chosen yet") {
                        HStack(spacing: 6) {
                            QuietPicker(name: "Folder", chosen: folderChoice == .new ? "A new one" : "One I already use", selection: $folderChoice) {
                                Text("A new one").tag(FolderChoice.new)
                                Text("One I already use").tag(FolderChoice.existing)
                            }
                            if folderChoice == .existing { Button("Choose…", action: chooseFolder).buttonStyle(QuietButtonStyle()) }
                        }
                    }
                    if model.chromeInstalled {
                        RowLine()
                        SwitchRow(title: "Its own Chrome profile", detail: "Its claude.ai sign-in stays apart from your other accounts'.", isOn: $ownChromeProfile)
                    }
                }
                if kind == .main || !usesOwnProfile {
                    if kind == .another { RowLine() }
                    SettingRow(title: "Opens in") { BrowserPicker(choice: $browser).frame(maxWidth: 240, alignment: .trailing) }
                }
            }
            if kind == .another {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Shared with the main folder").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.inkSecondary)
                    RowGroup {
                        SwitchRow(title: "Project memory", isOn: $sharing.memory)
                        RowLine()
                        SwitchRow(title: "Instructions (CLAUDE.md and rules)", isOn: $sharing.instructions)
                        RowLine()
                        SwitchRow(title: "Skills, agents and commands", isOn: $sharing.skills)
                        RowLine()
                        SwitchRow(title: "Settings", isOn: $sharing.settings)
                        RowLine()
                        SwitchRow(title: "MCP servers", isOn: $sharing.mcpServers)
                    }
                }
            }
        }
    }

    // MARK: Choices

    private var standardInUse: Bool { model.accounts.contains { $0.folder.isStandard } }

    private var mainDetail: String {
        if let auth = mainAuth, auth.isClaudeAISignIn, let email = auth.email {
            return "Signed in as \(Redaction.text(email)), so there's nothing more to do."
        }
        return "Uses the folder they use, ~/.claude."
    }

    /// Said the same whichever choice is selected (the folder and profile are under More Options).
    private var anotherDetail: String {
        if folderChoice == .existing {
            return "Uses \(existingFolder.map { model.paths.displayPath($0) } ?? "a folder you choose"). You sign in next."
        }
        return ownChromeProfile && model.chromeInstalled
            ? "Its own sign-in, history and Chrome profile. You sign in next."
            : "Its own sign-in and history. You sign in next."
    }

    private var defaultName: String {
        kind == .main ? "Main" : "Account \(model.accounts.count + 1)"
    }

    private var finalName: String {
        let typed = name.trimmingCharacters(in: .whitespaces)
        return typed.isEmpty ? defaultName : typed
    }

    private var usesOwnProfile: Bool { kind == .another && ownChromeProfile && model.chromeInstalled }

    /// A new folder has no sign-in yet, so adding it goes straight on to signing in.
    private var signsInAfter: Bool {
        kind == .another ? folderChoice == .new : mainAuth?.loggedIn == false
    }

    /// Another account already opening in the browser chosen here (a new Chrome profile never is).
    private var sharedBrowserAccount: Account? {
        usesOwnProfile ? nil : model.accountsSharingBrowser(browser, except: nil).first
    }

    private var newFolderURL: URL {
        let base = Account.folderSlug(for: finalName)
        var candidate = model.paths.accountsRoot.appendingPathComponent(base, isDirectory: true)
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = model.paths.accountsRoot.appendingPathComponent("\(base)-\(n)", isDirectory: true)
            n += 1
        }
        return candidate
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.showsHiddenFiles = true
        panel.directoryURL = model.paths.home
        panel.message = "Choose the Claude Code folder this account already uses, such as ~/.claude-account2"
        panel.prompt = "Use This Folder"
        if panel.runModal() == .OK { existingFolder = panel.url }
    }

    /// Whether ~/.claude is signed in, and as whom, for the first choice.
    private func checkMainFolder() async {
        guard !standardInUse, let claude = model.claudePath else { return }
        let probe = Account(name: "probe", color: .blue, folder: .standard)
        let result = await ProcessRunner.run(claude, ClaudeCommands.authStatus,
                                             environment: model.launchEnvironment(for: probe).variables, timeout: 20)
        if case .success(let output) = result { mainAuth = try? AuthStatus.parse(output.stdout) }
    }

    // MARK: Adding

    private func add() {
        error = nil
        let folder: ConfigFolder
        var chosenBrowser = browser
        switch (kind, folderChoice) {
        case (.main, _):
            folder = .standard
        case (.another, .new):
            folder = .custom(path: newFolderURL.path)
        case (.another, .existing):
            guard let url = existingFolder else { error = "Choose the folder first."; showMore = true; return }
            if let problem = SharingCoordinator.folderProblem(url, home: model.paths.home,
                                                              source: model.preferences.shareSource(home: model.paths.home)) {
                error = problem
                return
            }
            folder = .custom(path: url.standardizedFileURL.path)
        }
        // Real paths, so a link or /private can't hide that two accounts share a folder.
        let path = EntryLinker.canonicalPath(folder.url(home: model.paths.home))
        if model.accounts.contains(where: { EntryLinker.canonicalPath($0.folder.url(home: model.paths.home)) == path }) {
            error = "Another account already uses this folder."
            return
        }
        // Such as ~/.claude-accounts itself: removing that account could move the others' folders to the Trash.
        if model.accounts.contains(where: { SharingCoordinator.nested($0.folder.url(home: model.paths.home),
                                                                        folder.url(home: model.paths.home)) }) {
            error = "This folder is inside another account's folder, or holds one. Each account needs a folder of its own."
            return
        }
        if usesOwnProfile, let profile = model.newChromeProfile(named: finalName) {
            chosenBrowser = profile
        }
        if kind == .another, folderChoice == .new {
            let url = newFolderURL
            do {
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
            } catch {
                self.error = "Lanes couldn't create \(model.paths.displayPath(url)): \(error.localizedDescription)"
                return
            }
        }
        let trimmedEmail = email.trimmingCharacters(in: .whitespaces)
        let account = Account(name: finalName, color: color, folder: folder, browser: chosenBrowser,
                              email: kind == .another && !trimmedEmail.isEmpty ? trimmedEmail : nil, sharing: sharing)
        let signIn = signsInAfter
        model.addAccount(account)
        if signIn { model.pendingSignIn = account.id }
        dismiss()
    }
}

/// A sheet: its title, what it's about, a line of small print, and its buttons at the bottom right.
struct SheetPage<Content: View, Note: View, Buttons: View>: View {
    let title: String
    var dot: AccountColor?
    @ViewBuilder var content: Content
    @ViewBuilder var note: Note
    @ViewBuilder var buttons: Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 9) {
                if let dot { AccountDot(color: dot, size: 8) }
                Text(title).font(Theme.title(17)).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle).accessibilityAddTraits(.isHeader)
            }
            content
            HStack(spacing: 8) {
                note.font(.system(size: 12)).foregroundStyle(Theme.inkTertiary).lineLimit(2)
                Spacer(minLength: 8)
                buttons.fixedSize()
            }
            .padding(.top, 2)
        }
        .padding(24)
        .frame(width: 520, alignment: .leading)
        // As tall as its words need (a sheet is a window of its own, so nothing gets pushed away).
        .fixedSize(horizontal: false, vertical: true)
        .background(Theme.canvas)
    }
}

/// One of Add Account's two choices: a round mark, a title and a line about it.
private struct ChoiceRow: View {
    let selected: Bool
    let title: String
    let detail: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 11) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 15))
                    .foregroundStyle(selected ? AnyShapeStyle(Theme.ink) : AnyShapeStyle(Theme.inkTertiary))
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.ink)
                    Text(detail).font(.system(size: 12.5)).foregroundStyle(Theme.inkSecondary).lineSpacing(1.5).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .background(selected ? AnyShapeStyle(Theme.selected) : hovering ? AnyShapeStyle(Theme.hover) : AnyShapeStyle(Theme.surface),
                        in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The nine colours.
struct ColorRow: View {
    @Binding var selection: AccountColor

    var body: some View {
        SettingRow(title: "Colour") {
            HStack(spacing: 9) {
                ForEach(AccountColor.allCases, id: \.self) { color in
                    Button { selection = color } label: {
                        Circle().fill(color.color).frame(width: 15, height: 15)
                            .overlay(Circle().strokeBorder(Theme.ink, lineWidth: selection == color ? 1.5 : 0).padding(-3))
                            .contentShape(Circle().inset(by: -4))
                    }
                    .buttonStyle(.plain)
                    .help(color.displayName).accessibilityLabel(color.displayName)
                    .accessibilityAddTraits(selection == color ? .isSelected : [])
                }
            }
            .padding(.trailing, 3)
        }
    }
}

/// Rename, recolour, change the sign-in email.
struct EditAccountSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let account: Account
    @State private var name = ""
    @State private var color: AccountColor = .blue
    @State private var email = ""
    @State private var followsEmail = true

    var body: some View {
        SheetPage(title: "Edit \(model.displayName(account))", dot: color) {
            RowGroup {
                SwitchRow(title: "Name it after its email", detail: "Whoever it's signed in as.", isOn: $followsEmail)
                RowLine()
                SettingRow(title: followsEmail ? "Name until it's signed in" : "Name") {
                    TextField("Name", text: $name).quietField().frame(width: 220)
                }
                RowLine()
                ColorRow(selection: $color)
                RowLine()
                SettingRow(title: "Email", detail: "Fills in the sign-in page.") {
                    TextField("", text: $email).prompt("Optional", shown: email.isEmpty).quietField().accessibilityLabel("Email").frame(width: 220)
                }
                RowLine()
                SettingRow(title: "Folder") {
                    Text(model.paths.displayPath(account.folder.url(home: model.paths.home))).font(.system(size: 12)).foregroundStyle(Theme.inkSecondary)
                        .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                }
            }
        } note: { EmptyView() } buttons: {
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(QuietButtonStyle())
            Button("Save") {
                var updated = account
                updated.name = name.trimmingCharacters(in: .whitespaces)
                updated.color = color
                updated.nameFollowsEmail = followsEmail
                let trimmed = email.trimmingCharacters(in: .whitespaces)
                updated.email = trimmed.isEmpty ? nil : trimmed
                model.updateAccount(updated)
                dismiss()
            }
            .keyboardShortcut(.defaultAction)
            .buttonStyle(PrimaryButtonStyle())
            .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .onAppear {
            name = account.name
            color = account.color
            email = account.email ?? ""
            followsEmail = account.nameFollowsEmail
        }
    }
}

/// Signing in: Claude Code's own `claude auth login`, with the page in the account's browser.
struct SignInSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.self) private var environment
    let accountId: UUID
    let sessionId: UUID
    /// Starts a new sign-in and shows it in this sheet.
    var onRetry: () -> Void = {}

    var body: some View {
        let account = model.account(accountId)
        let session = model.terminals[sessionId]
        let status = model.status(accountId)
        let finished = session.map { !$0.isRunning } ?? true
        let signedIn = status.auth?.loggedIn == true
        let name = account.map(model.displayName) ?? "this account"
        SheetPage(title: finished && signedIn ? name.capitalizedFirst : "Sign in to \(name)", dot: account?.color) {
            if finished, signedIn, !status.checkingAuth {
                done(status)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    step(1, "A sign-in page opens in \(browserName(account)).")
                    step(2, "Sign in\(account?.email.map { " as \(Redaction.text($0))" } ?? " with the account you want here"), then click Authorize.")
                    step(3, "If the page shows a code instead, paste it below and press Return.")
                }
                if let session {
                    TerminalHost(session: session)
                        .id(session.id)
                        .frame(height: 200)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                        .onAppear { session.terminal.setCard(NSColor(Theme.surface.resolve(in: environment))) }
                }
                if finished {
                    if status.checkingAuth {
                        HStack(spacing: 8) { Spinner(); Text("Checking").font(.system(size: 13)).foregroundStyle(Theme.inkSecondary) }
                    } else {
                        Notice(kind: .warning, text: "Not signed in yet.")
                    }
                }
            }
        } note: {
            if !(finished && signedIn) { Text("The box is Claude Code itself. Lanes never sees your password or codes.") }
        } buttons: {
            if finished, !signedIn {
                Button("Try again") {
                    model.dismissSignIn(sessionId)
                    onRetry()
                }
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
            }
            Button(finished ? "Done" : "Cancel") { close() }
                .buttonStyle(QuietButtonStyle())
                .keyboardShortcut(.cancelAction)
            if finished, signedIn {
                Button("Start a session") {
                    close()
                    model.openNewSession(accountId: accountId)
                }
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    private func close() {
        model.dismissSignIn(sessionId)
        dismiss()
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number)").font(.system(size: 11, weight: .medium)).monospacedDigit().foregroundStyle(Theme.inkSecondary)
                .frame(width: 18, height: 18).background(Theme.bubble, in: Circle())
            Text(text).font(.system(size: 13)).foregroundStyle(Theme.ink).lineLimit(2)
        }
        .accessibilityElement(children: .combine)
    }

    private func done(_ status: AccountStatus) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 22)).foregroundStyle(Theme.good).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("You're signed in").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.ink)
                Text([status.auth?.email.map { Redaction.text($0) }, status.auth?.planName].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 12.5)).foregroundStyle(Theme.inkSecondary)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
    }

    /// "Chrome (Lanes work)", or "your default browser".
    private func browserName(_ account: Account?) -> String {
        guard let account, account.browser != .systemDefault else { return "your default browser" }
        return account.browser.displayName
    }
}
