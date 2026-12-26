import SwiftUI
import AppKit
import LanesCore

/// One account's page: sign-in, usage, sessions, what it shares, its browser.
struct AccountView: View {
    @Environment(AppModel.self) private var model
    let accountId: UUID
    let onNewSession: () -> Void
    var onResumeEarlier: () -> Void = {}
    @State private var showEdit = false
    @State private var signInSession: UUID?

    var body: some View {
        if let account = model.account(accountId) {
            ScrollView {
                AccountPage(accountId: accountId, onNewSession: onNewSession, onResumeEarlier: onResumeEarlier,
                            onEdit: { showEdit = true },
                            onSignIn: { signInSession = model.signIn(accountId)?.id },
                            onRemove: { model.removingAccount = accountId })
            }
            .background(Theme.canvas)
            .sheet(isPresented: $showEdit) { EditAccountSheet(account: account) }
            .sheet(item: Binding(get: { signInSession.map(IdentifiedUUID.init) }, set: { signInSession = $0?.id })) { item in
                SignInSheet(accountId: accountId, sessionId: item.id,
                            onRetry: { signInSession = model.signIn(accountId)?.id })
            }
            // "Add and Sign In", or Sign In from the sidebar: start once this page shows. A moment's
            // wait lets the sheet that asked close first; macOS drops a sheet opened while another closes.
            // The request is taken only after the wait: taking it changes this task's id, which cancels
            // the task, and with it the wait.
            .task(id: "\(accountId)|\(model.pendingSignIn?.uuidString ?? "")") {
                guard model.pendingSignIn == accountId else { return }
                try? await Task.sleep(nanoseconds: 450_000_000)
                guard !Task.isCancelled, model.pendingSignIn == accountId else { return }
                model.pendingSignIn = nil
                signInSession = model.signIn(accountId)?.id
            }
        }
    }
}

/// The page's content, separate from its scroll view so it can also be drawn to a picture.
struct AccountPage: View {
    @Environment(AppModel.self) private var model
    let accountId: UUID
    let onNewSession: () -> Void
    let onResumeEarlier: () -> Void
    let onEdit: () -> Void
    let onSignIn: () -> Void
    let onRemove: () -> Void
    /// Inside Settings, which has the name and the column: only what can be set.
    let inSettings: Bool
    @State private var showSettings: Bool
    /// The sessions Lanes didn't start, listed under their one-line summary.
    @State private var showOutside = false
    /// The shell's variables kept out of its sessions.
    @State private var showLeftOut = false

    init(accountId: UUID, onNewSession: @escaping () -> Void, onResumeEarlier: @escaping () -> Void,
         onEdit: @escaping () -> Void, onSignIn: @escaping () -> Void, onRemove: @escaping () -> Void,
         settingsOpen: Bool = false, inSettings: Bool = false) {
        self.accountId = accountId
        self.onNewSession = onNewSession
        self.onResumeEarlier = onResumeEarlier
        self.onEdit = onEdit
        self.onSignIn = onSignIn
        self.onRemove = onRemove
        self.inSettings = inSettings
        _showSettings = State(initialValue: settingsOpen)
    }

    var body: some View {
        if let account = model.account(accountId), inSettings {
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 12) {
                    warnings(account)
                    identity(account)
                }
                usage(account)
                SharingSettings(account: account)
                BrowserSettings(account: account)
                folderSettings(account)
            }
        } else if let account = model.account(accountId) {
            VStack(alignment: .leading, spacing: 32) {
                VStack(alignment: .leading, spacing: 16) {
                    header(account)
                    warnings(account)
                }
                usage(account)
                conversations(account)
                settings(account)
            }
            .modifier(PageColumn())
        }
    }

    /// What it shares, its browser and its folder: rarely needed, so folded away.
    private func settings(_ account: Account) -> some View {
        VStack(alignment: .leading, spacing: 24) {
            Button { withAnimation(.easeOut(duration: 0.15)) { showSettings.toggle() } } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("Settings").font(Theme.sectionTitle).foregroundStyle(Theme.ink)
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.inkTertiary)
                        .rotationEffect(.degrees(showSettings ? 90 : 0))
                    if !showSettings {
                        Text("What it shares, its browser and its folder").font(.system(size: 12)).foregroundStyle(Theme.inkTertiary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if showSettings {
                SharingSettings(account: account)
                BrowserSettings(account: account)
                folderSettings(account)
            }
        }
    }

    /// Who it's signed in as, and what it's called.
    private func identity(_ account: Account) -> some View {
        let auth = model.status(account.id).auth
        let signedIn = auth?.loggedIn == true
        let blocker = model.outsideSessionBlocker(account.id)
        return RowGroup {
            SettingRow(title: "Sign-in", detail: signedIn ? auth?.email.map(Redaction.text) ?? "Signed in" : "Claude Code signs you in, in the account's browser.") {
                HStack(spacing: 6) {
                    if signedIn {
                        Button("Sign out") { Task { await model.signOut(account.id) } }.disabled(blocker != nil).help(blocker ?? "Signs this account out of Claude Code")
                        Button("Sign in again…", action: onSignIn)
                    } else {
                        Button("Sign in…", action: onSignIn).disabled(model.claudePath == nil)
                    }
                }
            }
            RowLine()
            SettingRow(title: "Name and colour", detail: account.nameFollowsEmail ? "Named after its email." : "You named it.") { Button("Change…", action: onEdit) }
            RowLine()
            SettingRow(title: "Checkup", detail: "Claude Code looks over its own set-up here (claude doctor).") {
                Button("Run") { model.runCheckup(account.id) }.disabled(model.claudePath == nil)
            }
        }
        .buttonStyle(QuietButtonStyle(compact: true))
    }

    // MARK: Header

    private func header(_ account: Account) -> some View {
        let status = model.status(account.id)
        let summary = signInSummary(status)
        let signedIn = status.auth?.loggedIn == true
        let trouble = !summary.ok || status.auth.map { !$0.loggedIn } ?? false
        return HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 10) {
                    AccountDot(color: account.color, size: 9)
                    Text(model.displayName(account)).font(Theme.pageTitle).foregroundStyle(Theme.ink)
                        .lineLimit(1).truncationMode(.middle).textSelection(.enabled).accessibilityAddTraits(.isHeader)
                }
                HStack(spacing: 5) {
                    Text(summary.text).foregroundStyle(trouble ? AnyShapeStyle(Theme.caution) : AnyShapeStyle(Theme.inkSecondary))
                    if !account.nameFollowsEmail, let email = status.auth?.email { Text("· \(Redaction.text(email))") }
                    // Only a browser of its own is worth a mention; Settings shows it either way.
                    if account.browser != .systemDefault { Text("· \(account.browser.displayName)") }
                }
                .font(.system(size: 13)).foregroundStyle(Theme.inkSecondary).lineLimit(1)
                .padding(.leading, 19)
            }
            Spacer(minLength: 0)
            // One row: the main action, Resume, and the rest under ⋯ (as when right-clicking the
            // account in the sidebar).
            HStack(spacing: 8) {
                Menu {
                    Button("Rename or Recolour…", action: onEdit)
                    Divider()
                    Button("New Terminal…") { model.openNewSession(accountId: account.id, kind: .terminal) }
                    Button("Open claude.ai") { model.openClaudeCode(account.id) }
                    Divider()
                    if signedIn {
                        Button("Sign In Again…", action: onSignIn)
                        Button("Sign Out") { Task { await model.signOut(account.id) } }
                            .disabled(model.outsideSessionBlocker(account.id) != nil)
                        Divider()
                    }
                    Button("Check Status Now") { Task { await model.refreshAuth(account.id) } }
                    Button("Run a Checkup (claude doctor)") { model.runCheckup(account.id) }
                        .disabled(model.claudePath == nil)
                    Divider()
                    Button("Remove Account…", role: .destructive, action: onRemove)
                } label: {
                    Image(systemName: "ellipsis")
                }
                .menuStyle(.button).buttonStyle(PaneButtonStyle()).menuIndicator(.hidden).fixedSize()
                .help("Rename, a terminal, claude.ai, sign-in and more").accessibilityLabel("More")
                if signedIn {
                    Button("Resume…", action: onResumeEarlier)
                        .buttonStyle(QuietButtonStyle())
                        .help("Resume an earlier conversation of this account, from Claude Code's list")
                    Button("New session", action: onNewSession)
                        .buttonStyle(PrimaryButtonStyle())
                        .keyboardShortcut("n")
                } else {
                    Button("Sign in…", action: onSignIn)
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(model.claudePath == nil)
                }
            }
        }
    }

    // MARK: Warnings

    @ViewBuilder private func warnings(_ account: Account) -> some View {
        let status = model.status(account.id)
        if model.claudePath == nil {
            Notice(kind: .warning, text: "Claude Code isn't installed, or Lanes can't find it. The first page shows how to install it.")
        }
        if let warning = status.auth?.signInWarning {
            Notice(kind: .warning, text: warning)
        }
        if let auth = status.auth, auth.loggedIn, auth.expiresSoon() {
            Notice(kind: .warning, text: "This account's sign-in expires soon. Choose Sign In Again from the ⋯ menu, so its sessions keep working.")
        }
        if let error = status.authError {
            Notice(kind: .error, text: "Lanes couldn't check the sign-in: \(error)")
        }
        let settingsWarnings = settingsSignInKeys(account)
        if !settingsWarnings.isEmpty {
            Notice(kind: .warning, text: "This account's settings.json sets \(settingsWarnings.joined(separator: ", ")), which changes how it signs in. Remote Control needs a plain claude.ai sign-in.")
        }
    }

    private func settingsSignInKeys(_ account: Account) -> [String] {
        let file = account.folder.url(home: model.paths.home).appendingPathComponent("settings.json")
        guard let data = try? Data(contentsOf: file),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        var keys = object.keys.filter { EnvironmentPolicy.signInSettingsKeys.contains($0) }
        if let env = object["env"] as? [String: Any] {
            keys += env.keys.filter { EnvironmentPolicy.isSignInVariable($0) }.map { "env.\($0)" }
        }
        return keys.sorted()
    }

    // MARK: Usage

    @ViewBuilder private func usage(_ account: Account) -> some View {
        if let report = model.status(account.id).usage {
            PageSection(title: "Usage") {
                Text(UsageLeftPill.reported(report.updatedAt)).font(.system(size: 12)).foregroundStyle(Theme.inkTertiary).lineLimit(1)
                    .help(UsageLeftPill.isOld(report.updatedAt) ? "A session in this account brings a new figure." : "")
            } content: {
                HStack(alignment: .top, spacing: 32) {
                    if let five = report.fiveHour { UsageBar(title: "5-hour limit", window: five) }
                    if let week = report.sevenDay { UsageBar(title: "Weekly limit", window: week) }
                }
                if report.atLimit { limitReached(account) }
            }
        }
    }

    private func limitReached(_ account: Account) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("This account has reached its limit. Anthropic's options:").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.ink)
            Text("Wait for it to start again. In a session's terminal, Claude Code offers to continue by itself; from claude.ai, type /rate-limit-options.")
            Text("Usage credits, billed at API rates: type /usage-credits in a session, or use Settings > Usage on claude.ai.")
            Text("A bigger plan, or another model if only one model's limit is reached.")
            Button("Open usage on claude.ai") { model.openUsageSettings(account.id) }
                .buttonStyle(QuietButtonStyle(compact: true)).padding(.top, 4)
        }
        .font(.system(size: 12.5)).foregroundStyle(Theme.inkSecondary).lineSpacing(2)
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
    }

    // MARK: Conversations

    /// The account's conversations (and terminals) as the sidebar lists them: Claude Code's names,
    /// most recently active first (the order of the dates they show), with the same marks. A click opens one. Sessions Lanes didn't start fold
    /// into one line.
    private func conversations(_ account: Account) -> some View {
        let records = model.ordered(account.id)
        let outdated = records.filter { model.isOutdated($0.id) }
        let quiet = outdated.filter { model.isQuiet($0.id) }.count
        let elsewhere = model.externalSessions(account.id)
        let signedIn = model.status(account.id).auth?.loggedIn == true
        return PageSection(title: "Conversations") {
            if !outdated.isEmpty {
                HStack(spacing: 10) {
                    Text("\(outdated.count == 1 ? "1 session runs" : "\(outdated.count) sessions run") an older Claude Code than the one installed (\(model.installedVersion?.description ?? "")).")
                        .font(.system(size: 12.5)).foregroundStyle(Theme.inkSecondary).lineLimit(2)
                    Spacer(minLength: 8)
                    Button(quiet == 1 ? "Restart the Quiet One" : "Restart the \(quiet) Quiet Ones") { model.restartOutdated(account.id) }
                        .buttonStyle(QuietButtonStyle(compact: true)).disabled(quiet == 0)
                        .help("Each conversation carries on. Any that's working or waiting for you is left alone.")
                }
            }
            if records.isEmpty {
                Text(signedIn ? "No conversations yet. New Session starts one in any folder."
                              : "Sign in first, then start a session.")
                    .font(.system(size: 13)).foregroundStyle(Theme.inkSecondary)
            } else {
                VStack(spacing: 2) {
                    ForEach(records) { record in
                        AccountConversationRow(record: record)
                    }
                }
            }
            if !elsewhere.isEmpty { outside(elsewhere) }
        }
    }

    /// Sessions Lanes didn't start, under one quiet line.
    private func outside(_ agents: [AgentSession]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { withAnimation(.easeOut(duration: 0.15)) { showOutside.toggle() } } label: {
                HStack(spacing: 6) {
                    Text(agents.count == 1
                         ? "1 more is running outside Lanes, such as in Terminal or the Claude app. Lanes leaves it alone."
                         : "\(agents.count) more are running outside Lanes, such as in Terminal or the Claude app. Lanes leaves them alone.")
                        .lineLimit(2)
                    Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold)).rotationEffect(.degrees(showOutside ? 90 : 0))
                }
                .font(.system(size: 12)).foregroundStyle(Theme.inkTertiary).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if showOutside {
                ForEach(agents) { agent in
                    HStack(spacing: 8) {
                        Text(URL(fileURLWithPath: agent.cwd).folderName).foregroundStyle(Theme.ink)
                        Text(model.paths.displayPath(agent.cwd)).foregroundStyle(Theme.inkTertiary).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 8)
                        Text(agent.kind == .background ? "In the background" : (agent.status ?? "running").capitalized)
                            .foregroundStyle(agent.needsAttention ? AnyShapeStyle(Theme.caution) : AnyShapeStyle(Theme.inkSecondary))
                    }
                    .font(.system(size: 12))
                }
            }
        }
        .padding(.top, 2)
    }

    // MARK: Folder

    private func folderSettings(_ account: Account) -> some View {
        let folder = account.folder.url(home: model.paths.home)
        let leftOut = model.launchEnvironment(for: account).leftOut
        return PageSection(title: "Folder") {
            RowGroup {
                SettingRow(title: model.paths.displayPath(folder),
                           detail: account.folder.isStandard ? "The folder Claude Code uses by itself, in Terminal and the Claude app." : "This account's settings, history and sign-in.") {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
                        .buttonStyle(QuietButtonStyle(compact: true))
                }
                if model.shellReadFailed {
                    RowLine()
                    SettingRow(title: "Standard PATH", detail: "Lanes couldn't read your shell's start-up files, so sessions use a standard one.") {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.caution)
                    }
                }
                if !leftOut.isEmpty {
                    RowLine()
                    Button { withAnimation(.easeOut(duration: 0.15)) { showLeftOut.toggle() } } label: {
                        SettingRow(title: leftOut.count == 1 ? "1 variable from your shell is left out" : "\(leftOut.count) variables from your shell are left out",
                                   detail: "They could change how this account signs in or works. Switch one on to pass it through.") {
                            Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.inkTertiary)
                                .rotationEffect(.degrees(showLeftOut ? 90 : 0))
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if showLeftOut {
                        ForEach(leftOut, id: \.name) { item in
                            RowLine()
                            SwitchRow(title: item.name, detail: item.reason, isOn: allowedBinding(account, item.name)).padding(.leading, 14)
                        }
                    }
                }
            }
            Button("Remove account…", role: .destructive, action: onRemove).buttonStyle(QuietButtonStyle(compact: true)).padding(.top, 6)
                .modifier(Findable(title: "Remove account"))
        }
    }

    private func allowedBinding(_ account: Account, _ name: String) -> Binding<Bool> {
        Binding(get: { account.allowedVariables.contains(name) }, set: { allow in
            var updated = account
            if allow { updated.allowedVariables.append(name) } else { updated.allowedVariables.removeAll { $0 == name } }
            model.updateAccount(updated)
        })
    }
}

/// What the account shares with the main folder.
private struct SharingSettings: View {
    @Environment(AppModel.self) private var model
    let account: Account

    var body: some View {
        let source = model.preferences.shareSource(home: model.paths.home)
        let sourcePath = model.paths.displayPath(source.url(home: model.paths.home))
        if SharingCoordinator.isSource(account, source: source, home: model.paths.home) {
            PageSection(title: "Shared", detail: "This is the main folder the other accounts share from (\(sourcePath)).") {}
        } else if !SharingCoordinator.mainFolderExists(source, home: model.paths.home) {
            PageSection(title: "Shared", detail: "The main folder, \(sourcePath), doesn't exist yet, so nothing is shared. Settings > Shared between accounts chooses which folder is the main one.") {}
        } else {
            PageSection(title: "Shared", detail: "From \(sourcePath), so Claude knows the same things here.") {
                RowGroup {
                    row("Project memory", "Each session uses the main folder's memory for its project.", \.memory)
                    RowLine()
                    row("Instructions", "CLAUDE.md, through one import line, and your rules.", \.instructions)
                    RowLine()
                    row("Skills, agents and commands", "Linked one by one. claude.ai's synced skills stay per account.", \.skills)
                    RowLine()
                    row("Settings", model.preferences.settingsSharingVerified ? "Model, plugins, permissions and theme, copied in when a session starts."
                                                                              : "Off for every account, in Settings > Shared between accounts.", \.settings)
                    RowLine()
                    row("MCP servers", "Given to each session. Ones that need a sign-in ask once per account.", \.mcpServers)
                }
                if model.sharingWaiting.contains(account.id) {
                    Notice(kind: .info, text: "A session started outside Lanes is running in this account, so Lanes waits before changing its folder (Claude Code reloads these files while it runs). Memory and MCP servers already work in Lanes' own sessions.")
                    Button("Apply now anyway") {
                        var updated = account
                        updated.applySharingNow = true
                        model.updateAccount(updated)
                    }
                    .buttonStyle(QuietButtonStyle(compact: true))
                }
                if let report = model.sharingReports[account.id], !report.conflicts.isEmpty {
                    Text("Kept this account's own: \(report.conflicts.joined(separator: ", ")).")
                        .font(.system(size: 12)).foregroundStyle(Theme.inkSecondary)
                }
            }
        }
    }

    private func row(_ title: String, _ detail: String, _ key: WritableKeyPath<SharingChoices, Bool>) -> some View {
        SwitchRow(title: title, detail: detail, isOn: Binding(get: { account.sharing[keyPath: key] }, set: { value in
            var updated = account
            updated.sharing[keyPath: key] = value
            model.updateAccount(updated)
        }))
    }
}

/// The account's browser, and Claude in Chrome.
private struct BrowserSettings: View {
    @Environment(AppModel.self) private var model
    let account: Account

    var body: some View {
        PageSection(title: "Browser") {
            RowGroup {
                SettingRow(title: "Opens in", detail: "Sign-in, claude.ai and links from this account's sessions.") {
                    BrowserPicker(choice: Binding(get: { account.browser }, set: { choice in
                        var updated = account
                        updated.browser = choice
                        if !choice.supportsClaudeInChrome { updated.browserControl = false }
                        model.updateAccount(updated)
                    }))
                    .frame(maxWidth: 260, alignment: .trailing)
                }
                if model.chromeInstalled, account.browser.profileDirectory?.hasPrefix("Lanes ") != true {
                    RowLine()
                    SettingRow(title: "A Chrome of its own", detail: "Its own cookies, sign-ins and Claude extension. Chrome opens it on claude.ai so you can sign in once.") {
                        Button("Make one") { model.createChromeProfile(account.id) }.buttonStyle(QuietButtonStyle(compact: true))
                    }
                }
                RowLine()
                SwitchRow(title: "Claude can use this browser",
                          detail: account.browser.supportsClaudeInChrome
                              ? "In new sessions, through Claude in Chrome. Install the Claude extension in \(account.browser.displayName), sign it in to this same account, and keep the browser open."
                              : "Claude in Chrome works in Chrome, Edge and others like them, not in Safari. Choose a Chrome profile signed in to this account to use it.",
                          isOn: Binding(get: { account.browserControl }, set: { value in
                              var updated = account
                              updated.browserControl = value
                              model.updateAccount(updated)
                          }))
                    .disabled(!account.browser.supportsClaudeInChrome)
            }
            if let other = model.accountsSharingBrowser(account.browser, except: account.id).first {
                Notice(kind: .warning, text: "\(model.displayName(other)) opens in this browser too, so both share one claude.ai sign\u{2011}in there and a sign-in can go to the wrong account. Give each account its own Chrome profile.")
            }
        }
    }
}

/// Picks a browser, and for Chrome-family browsers a profile.
struct BrowserPicker: View {
    @Environment(AppModel.self) private var model
    @Binding var choice: BrowserChoice
    @State private var installed: [Browsers.Installed] = []

    var body: some View {
        QuietPicker(name: "Browser", chosen: choice == .systemDefault ? "Mac's default browser" : Redaction.text(choice.displayName), selection: $choice) {
            Text("Mac's default browser").tag(BrowserChoice.systemDefault)
            ForEach(installed) { browser in
                let profiles = ChromiumProfiles.profiles(bundleIdentifier: browser.bundleIdentifier, home: model.paths.home)
                if profiles.count > 1 {
                    ForEach(profiles) { profile in
                        Text(Redaction.text("\(browser.name) — \(profile.displayName)"))
                            .tag(BrowserChoice(bundleIdentifier: browser.bundleIdentifier, profileDirectory: profile.directory,
                                               displayName: "\(browser.name) (\(profile.name))"))
                    }
                } else {
                    Text(browser.name).tag(BrowserChoice(bundleIdentifier: browser.bundleIdentifier, displayName: browser.name))
                }
            }
            if !installed.isEmpty, !isListed(choice) {
                Text(choice.displayName).tag(choice)
            }
        }
        .onAppear { installed = Browsers.installed() }
    }

    private func isListed(_ choice: BrowserChoice) -> Bool {
        if choice == .systemDefault { return true }
        guard let id = choice.bundleIdentifier, installed.contains(where: { $0.bundleIdentifier == id }) else { return false }
        let profiles = ChromiumProfiles.profiles(bundleIdentifier: id, home: model.paths.home)
        if profiles.count > 1 {
            return profiles.contains { profile in
                choice == BrowserChoice(bundleIdentifier: id, profileDirectory: profile.directory,
                                        displayName: "\(installed.first { $0.bundleIdentifier == id }?.name ?? "") (\(profile.name))")
            }
        }
        return choice.profileDirectory == nil
            && choice.displayName == installed.first { $0.bundleIdentifier == id }?.name
    }
}

/// A conversation (or a terminal) on the account page, as the sidebar shows it (its mark and
/// Claude Code's name for it), with its folder and how it's doing. A click opens it.
private struct AccountConversationRow: View {
    @Environment(AppModel.self) private var model
    let record: SessionRecord
    @State private var hovering = false

    var body: some View {
        let activity = model.activity(of: record.id)
        let elsewhere = model.openElsewhere(record)
        let terminal = record.kind == .terminal
        let lastActive = model.lastActive(record)
        Button { model.show(record.id) } label: {
            HStack(spacing: 10) {
                // Another agent has it now.
                if record.maker != .claude { MakerMark(maker: record.maker, size: 12, speaks: true).padding(.trailing, -2) }
                Text(model.title(of: record.id)).font(.system(size: 13)).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.tail).layoutPriority(1)
                Text(model.placeName(record.folder)).font(.system(size: 12)).foregroundStyle(Theme.inkTertiary).lineLimit(1)
                    .help(model.paths.displayPath(record.folder))
                Spacer(minLength: 8)
                if model.sharedConversations.contains(record.id) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10)).foregroundStyle(Theme.caution)
                        .help("Also open somewhere else. Close one copy.")
                }
                if let state = elsewhere ? "Open elsewhere" : terminal ? "Terminal" : [.stopped, .idle].contains(activity) ? nil : activity.label {
                    Text(state).font(.system(size: 12, weight: activity.needsYou ? .medium : .regular))
                        .foregroundStyle(activity.needsYou ? AnyShapeStyle(Theme.caution) : AnyShapeStyle(Theme.inkSecondary)).lineLimit(1)
                }
                if !terminal, ![.stopped, .idle].contains(activity) { ActivityIndicator(activity: activity, size: 11, maker: record.maker).frame(width: 14) }
                Text(ConversationDate.label(for: lastActive)).font(.system(size: 12)).monospacedDigit().foregroundStyle(Theme.inkTertiary)
                    .lineLimit(1).fixedSize().frame(minWidth: 64, alignment: .trailing)
                    .help("Last active \(ConversationDate.full(for: lastActive))")
            }
            .padding(.horizontal, 10).frame(height: 32)
            .background(hovering ? AnyShapeStyle(Theme.hover) : AnyShapeStyle(Color.clear),
                        in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, -10)
        .onHover { hovering = $0 }
        .help(elsewhere ? "Open somewhere else now, like Terminal or the Claude app"
              : terminal ? "Open this terminal" : "Open this conversation")
    }
}
