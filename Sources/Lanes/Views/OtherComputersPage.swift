import SwiftUI
import LanesCore

/// Sessions that run somewhere else under one of the accounts. claude.ai shows them live, opened as
/// that account; the ones worth keeping are saved here by their link.
struct OtherComputersPage: View {
    @Environment(AppModel.self) private var model
    @State private var link = ""
    @State private var name = ""
    @State private var chosen: UUID?

    var body: some View {
        let id = RemoteSession.id(in: link)
        let account = chosen.flatMap(model.account) ?? model.accounts.first
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Other computers").font(Theme.pageTitle).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                    Text("Sessions your accounts run somewhere else, with Remote Control on. They open on claude.ai in that account's browser, where you can read along, write and answer.")
                        .font(.system(size: 13)).foregroundStyle(Theme.inkSecondary).lineSpacing(2)
                }
                PageSection(title: "Running now", detail: "Each account's own list, live.") {
                    RowGroup {
                        ForEach(Array(model.accounts.enumerated()), id: \.element.id) { index, account in
                            if index > 0 { RowLine() }
                            HStack(spacing: 10) {
                                AccountDot(color: account.color, size: 8)
                                Text(model.displayName(account)).font(.system(size: 13)).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 8)
                                Button { model.openClaudeCode(account.id) } label: { HStack(spacing: 5) { Text("Open"); Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .semibold)) } }
                                    .buttonStyle(QuietButtonStyle(compact: true)).help("Opens claude.ai/code as this account")
                                    .accessibilityLabel("Open the sessions of \(model.displayName(account))")
                            }
                            .padding(.horizontal, 14).frame(minHeight: 44)
                        }
                    }
                }
                PageSection(title: "Kept here", detail: "Save a session's link and it's one click away in the sidebar and in ⌘K.") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            TextField("", text: $link).textFieldStyle(.plain).prompt("https://claude.ai/code/session_…", shown: link.isEmpty).quietField().onSubmit { save(id, account) }
                            TextField("", text: $name).textFieldStyle(.plain).prompt("Name", shown: name.isEmpty).quietField().frame(width: 150).onSubmit { save(id, account) }
                        }
                        HStack(spacing: 8) {
                            if model.accounts.count > 1, let account {
                                Text("It belongs to").font(.system(size: 13)).foregroundStyle(Theme.inkSecondary)
                                QuietPicker(name: "Account", chosen: model.displayName(account), selection: Binding(get: { account.id }, set: { chosen = $0 })) {
                                    ForEach(model.accounts) { Text(model.displayName($0)).tag($0.id) }
                                }
                                .fixedSize()
                            }
                            Spacer(minLength: 0)
                            if !link.isEmpty, id == nil { Text("That isn't a session's link.").font(.system(size: 12)).foregroundStyle(Theme.caution) }
                            Button("Save") { save(id, account) }.buttonStyle(PrimaryButtonStyle()).disabled(id == nil || account == nil)
                        }
                        if !model.remoteSessions.isEmpty { list.padding(.top, 4) }
                    }
                }
                PageSection(title: "On the other computer") {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("In the project's folder, with Claude Code signed in to the same account:").font(.system(size: 13)).foregroundStyle(Theme.inkSecondary)
                        CommandBox(command: "claude remote-control")
                        Text("Or type /remote-control in a conversation that's already open there. It shows the link to save here, and it has to stay open for the session to answer.")
                            .font(.system(size: 13)).foregroundStyle(Theme.inkSecondary).lineSpacing(2)
                        Text("Everyone signed in to an account can open all of its sessions that have Remote Control on, the ones on this Mac too. To keep new ones here to yourself, turn off “Connect to claude.ai” in Settings > Model and behaviour.")
                            .font(.system(size: 12)).foregroundStyle(Theme.inkTertiary).lineSpacing(2).padding(.top, 4)
                    }
                }
            }
            .modifier(PageColumn())
        }
        .background(Theme.canvas)
    }

    private var list: some View {
        RowGroup {
            ForEach(Array(model.remoteSessions.enumerated()), id: \.element.session) { index, item in
                if index > 0 { RowLine() }
                HStack(spacing: 10) {
                    AccountDot(color: item.account.color, size: 8)
                    Text(Redaction.text(item.session.name)).font(.system(size: 13)).foregroundStyle(Theme.ink).lineLimit(1)
                    Text("saved \(item.session.addedAt.formatted(date: .abbreviated, time: .omitted))").font(.system(size: 12)).foregroundStyle(Theme.inkTertiary).lineLimit(1)
                    Spacer(minLength: 8)
                    Button("Open") { model.openRemoteSession(item.session, of: item.account.id) }.buttonStyle(QuietButtonStyle(compact: true))
                        .accessibilityLabel("Open \(item.session.name)")
                    Menu { RemoteSessionMenu(account: item.account, session: item.session) } label: { Image(systemName: "ellipsis") }
                        .menuStyle(.button).buttonStyle(PaneButtonStyle()).menuIndicator(.hidden).fixedSize().help("Rename, copy its link or remove").accessibilityLabel("More for \(item.session.name)")
                }
                .padding(.leading, 14).padding(.trailing, 8).frame(minHeight: 44)
            }
        }
    }

    private func save(_ id: String?, _ account: Account?) {
        guard let id, let account, model.saveRemoteSession(id, name: name, accountId: account.id) else { return }
        (link, name) = ("", "")
    }
}

/// What can be done with a saved one: the same in the sidebar and on the page.
struct RemoteSessionMenu: View {
    @Environment(AppModel.self) private var model
    let account: Account
    let session: RemoteSession

    var body: some View {
        Button("Open on claude.ai") { model.openRemoteSession(session, of: account.id) }
        Button("Copy Link") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(session.url.absoluteString, forType: .string)
        }
        Button("Rename…") { rename() }
        Divider()
        Button("Remove from Lanes") { model.removeRemoteSession(session.id, of: account.id) }
    }

    private func rename() {
        let alert = NSAlert()
        alert.messageText = "Rename session"
        alert.informativeText = "Only here in Lanes. claude.ai keeps its own name for it."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = session.name
        alert.accessoryView = field
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        if alert.runModal() == .alertFirstButtonReturn { model.renameRemoteSession(session.id, of: account.id, to: field.stringValue) }
    }
}
