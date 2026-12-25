import SwiftUI
import AppKit
import LanesCore

/// Settings: the one Claude folder the accounts share from ("same brain"), and what each takes from it.
struct SharedSettings: View {
    @Environment(AppModel.self) private var model
    @State private var problem: String?

    var body: some View {
        let source = model.preferences.shareSource(home: model.paths.home)
        let there = SharingCoordinator.mainFolderExists(source, home: model.paths.home), folder = model.paths.displayPath(source.url(home: model.paths.home))
        VStack(alignment: .leading, spacing: 12) {
            RowGroup {
                SettingRow(.mainFolder, detail: there ? "\(folder). The others read their memory, instructions and skills from it."
                                                : "\(folder) doesn't exist yet, so nothing is shared.") {
                    HStack(spacing: 6) {
                        if model.preferences.shareSourcePath != nil {
                            Button("Use ~/.claude") { problem = model.changeShareSource(to: nil) }
                        }
                        Button("Choose…", action: choose)
                    }
                    .buttonStyle(QuietButtonStyle(compact: true))
                }
                RowLine()
                SwitchRow(.shareSettings, isOn: model.binding(\.settingsSharingVerified))
            }
            if let problem { Notice(kind: .error, text: problem) }
        }
        if !model.accounts.isEmpty {
            PageSection(title: "What each account takes from it") {
                RowGroup {
                    ForEach(model.accounts) { account in
                        if account.id != model.accounts.first?.id { RowLine() }
                        AccountRow(account: account, takes: takes(account, from: source)) { model.openSettings(account: account.id) }
                    }
                }
            }
        }
    }

    private func takes(_ account: Account, from source: ConfigFolder) -> String {
        if SharingCoordinator.isSource(account, source: source, home: model.paths.home) { return "This is the main folder" }
        let sharing = account.sharing
        let list = [(sharing.memory, "memory"), (sharing.instructions, "instructions"), (sharing.skills, "skills"),
                    (sharing.settings && model.preferences.settingsSharingVerified, "settings"), (sharing.mcpServers, "MCP servers")].filter(\.0).map(\.1)
        return list.isEmpty ? "Nothing: it keeps to itself" : list.formatted(.list(type: .and).locale(Locale(identifier: "en_GB"))).capitalizedFirst
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.showsHiddenFiles = true
        panel.directoryURL = model.paths.home
        panel.message = "Choose the Claude folder the other accounts share from"
        if panel.runModal() == .OK, let url = panel.url { problem = model.changeShareSource(to: url.standardizedFileURL.path) }
    }

    private struct AccountRow: View {
        @Environment(AppModel.self) private var model
        let account: Account
        let takes: String
        let open: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: open) {
                HStack(spacing: 10) {
                    AccountDot(color: account.color, size: 8)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.displayName(account)).font(.system(size: 13)).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
                        Text(takes).font(.system(size: 12)).foregroundStyle(Theme.inkSecondary).lineLimit(2)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(hovering ? AnyShapeStyle(Theme.ink) : AnyShapeStyle(Theme.inkTertiary))
                }
                .padding(.horizontal, 14).padding(.vertical, 9).frame(minHeight: 42).contentShape(Rectangle())
            }
            .buttonStyle(.plain).onHover { hovering = $0 }
            .help("Open this account's settings")
        }
    }
}

/// One account's own settings: the account page's, without its conversations.
struct AccountSettings: View {
    @Environment(AppModel.self) private var model
    let accountId: UUID
    @State private var showEdit = false
    @State private var signInSession: UUID?

    var body: some View {
        if let account = model.account(accountId) {
            AccountPage(accountId: accountId, onNewSession: {}, onResumeEarlier: {}, onEdit: { showEdit = true },
                        onSignIn: { signInSession = model.signIn(accountId)?.id }, onRemove: { model.removingAccount = accountId }, inSettings: true)
                .sheet(isPresented: $showEdit) { EditAccountSheet(account: account) }
                .sheet(item: Binding(get: { signInSession.map(IdentifiedUUID.init) }, set: { signInSession = $0?.id })) { item in
                    SignInSheet(accountId: accountId, sessionId: item.id, onRetry: { signInSession = model.signIn(accountId)?.id })
                }
        }
    }
}
