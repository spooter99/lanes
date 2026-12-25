import SwiftUI
import LanesCore

/// Settings: The tools and services Claude can use (MCP).
struct ClaudeConnectionSettings: View {
    @Environment(AppModel.self) private var model
    @State private var found: [ClaudeConnection]?
    @State private var setup = ClaudeSetup()
    @State private var projects: [URL] = []
    @State private var adding = false
    /// The one the person asks to remove, until they say so.
    @State private var removing: ClaudeConnection?
    @State private var busy = false
    @State private var said: (text: String, good: Bool)?

    var body: some View {
        if let account = model.claudeAccount ?? model.accounts.first {
            VStack(alignment: .leading, spacing: 12) {
                ClaudeScopePicker(everyAccount: false)
                Text("Claude Code calls them MCP servers. Turning one off keeps it out of the sessions Lanes starts, from their next start on. Adding, removing and signing in are done by Claude Code, in this account's own configuration.")
                    .font(.system(size: 12)).foregroundStyle(Theme.inkSecondary).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 24) {
                if let found { content(account, found) }
            }
            .reads(account.id) { await read(account) }
            .onChange(of: account.id) { (adding, removing, said, found) = (false, nil, nil, nil) }
        }
    }

    private func read(_ account: Account) async {
        let connections = await model.readConnections(account)
        setup = await model.readClaudeSetup(account)
        projects = await model.claudeProjects(account.id)
        found = connections
    }

    @ViewBuilder private func content(_ account: Account, _ found: [ClaudeConnection]) -> some View {
        let check = model.connectionChecks[account.id]
        let all = found + (check?.onClaudeAi ?? [])
        HStack(spacing: 8) {
            if check?.running == true {
                Spinner(size: 11, quiet: true)
                Text("Claude Code is trying each one…").font(.system(size: 12)).foregroundStyle(Theme.inkSecondary)
            } else if let at = check?.at {
                Text("Checked at \(at.formatted(date: .omitted, time: .shortened))").font(.system(size: 12)).foregroundStyle(Theme.inkTertiary)
            }
            Spacer(minLength: 0)
            Button(check?.at == nil ? "Check connections" : "Check again") { Task { await model.checkConnections(account.id, found) } }
                .disabled(check?.running == true || model.claudePath == nil)
                .help("Runs claude mcp list for this account, which tries every connection")
            Button("Add…") { (adding, said) = (true, nil) }.disabled(adding)
        }
        .buttonStyle(QuietButtonStyle(compact: true))
        if let problem = check?.problem { Notice(kind: .warning, text: problem) }
        if let said { Notice(kind: said.good ? .success : .error, text: said.text) }
        if adding {
            ConnectionMaker(account: account, projects: projects, existing: found, busy: busy) { new in
                Task { await add(new, to: account) }
            } cancel: { adding = false }
        }
        if all.isEmpty, !adding { NothingHere("Nothing here yet. A connection lets Claude use a tool or a site, like Notion, GitHub or a database.") }
        ForEach(groups(all), id: \.title) { group in
            PageSection(title: group.title, detail: group.detail) {
                RowList(items: group.items) { row($0, account, check) }
            }
        }
        let standing = ClaudeStanding(model: model, scope: account.id, files: [(account, setup.says)])
        PageSection(title: "From claude.ai") {
            RowGroup {
                ClaudeSwitchRow(standing: standing, title: "Use the ones you added on claude.ai",
                                detail: check?.at == nil ? "Checking connections lists them here." : nil, item: .claudeAiConnectors)
                ForEach(all.filter { $0.origin == .claudeAi }) { connection in
                    RowLine()
                    row(connection, account, check).disabled(standing.value(\.switches[.claudeAiConnectors]).now == false)
                }
            }
        }
    }

    private func groups(_ all: [ClaudeConnection]) -> [(title: String, detail: String?, items: [ClaudeConnection])] {
        var order: [ClaudeConnection.Origin] = [], by: [ClaudeConnection.Origin: [ClaudeConnection]] = [:]
        for one in all where one.origin != .claudeAi {
            // All the plugins' together: each row says whose it is.
            var origin = one.origin
            if case .plugin = origin { origin = .plugin("") }
            if by[origin] == nil { order.append(origin) }
            by[origin, default: []].append(one)
        }
        return order.map { origin in
            let words: (String, String?) = switch origin {
            case .account: ("In every folder", nil)
            case .folder(let path): ("Only in \(URL(fileURLWithPath: path).folderName)", model.paths.displayPath(path))
            case .project(let path): ("With the project \(URL(fileURLWithPath: path).folderName)", "From its .mcp.json, for everyone who works on it. Claude Code asks you once before using them.")
            case .mainFolder: ("From the main folder", "Lanes gives these to this account's sessions. Each asks for a sign-in of its own once.")
            case .plugin: ("With plugins", "They come and go with their plugin.")
            case .claudeAi: ("From claude.ai", nil)
            }
            return (words.0, words.1, by[origin] ?? [])
        }
    }

    // MARK: One connection

    @ViewBuilder private func row(_ connection: ClaudeConnection, _ account: Account, _ check: ConnectionCheck?) -> some View {
        let state = check?.state(of: connection)
        let standing = ClaudeStanding(model: model, scope: account.id, files: [(account, setup.says)])
        let value = standing.value(\.servers[connection.fullName])
        // Claude Code adds names up from every settings file, so one that's off there stays off.
        let held = setup.says.servers[connection.fullName] == false
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                StateMark(state: state)
                VStack(alignment: .leading, spacing: 2) {
                    Text(connection.origin == .claudeAi ? String(connection.name.dropFirst("claude.ai ".count)) : connection.name).font(.system(size: 13)).foregroundStyle(Theme.ink).lineLimit(1)
                    Text(detail(connection, state, held)).font(.system(size: 12)).foregroundStyle(Theme.inkSecondary).lineLimit(2).truncationMode(.middle)
                }
                Spacer(minLength: 8)
                if state == .needsSignIn { Button("Sign in…") { model.signInToConnection(connection, of: account.id) }.buttonStyle(QuietButtonStyle(compact: true)).help(signInWords(connection)) }
                if case .plugin = connection.origin {} else {
                    ClaudeUseSwitch(name: connection.name, on: value.now ?? true) { on in standing.set(\.servers[connection.fullName], on == (value.otherwise ?? true) ? nil : on) }
                        .disabled(held)
                        .help(held ? "Off in the account's own settings, and only there can it be turned on" : "Use it in the sessions Lanes starts")
                }
                menu(connection, account, state)
            }
            .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 9).frame(minHeight: 46)
            if removing == connection { confirmRemoval(connection, account) }
        }
    }

    private func detail(_ connection: ClaudeConnection, _ state: ClaudeConnection.State?, _ held: Bool) -> String {
        var words = connection.origin == .claudeAi ? "" : connection.reaches
        if case .plugin(let id) = connection.origin { words += " · \(id.components(separatedBy: "@")[0])" }
        if let state { words += (words.isEmpty ? "" : " · ") + state.words }
        return words + (held ? " · Off in the account's settings" : "")
    }

    private func signInWords(_ connection: ClaudeConnection) -> String {
        connection.origin == .claudeAi ? "Opens claude.ai in this account's browser" : "Runs claude mcp login \(connection.fullName) in a terminal; the page opens in this account's browser"
    }

    @ViewBuilder private func menu(_ connection: ClaudeConnection, _ account: Account, _ state: ClaudeConnection.State?) -> some View {
        let canSignIn = connection.isSite && connection.origin != .mainFolder
        Menu {
            if canSignIn { Button(connection.origin == .claudeAi ? "Open claude.ai" : "Sign in…") { model.signInToConnection(connection, of: account.id) } }
            if connection.removeArguments != nil { Button("Remove…", role: .destructive) { (removing, said) = (connection, nil) } }
        } label: { Image(systemName: "ellipsis") }
            .menuStyle(.button).buttonStyle(PaneButtonStyle()).menuIndicator(.hidden).fixedSize()
            .help("Sign in, or remove it").accessibilityLabel("More for \(connection.name)")
            .disabled(!canSignIn && connection.removeArguments == nil)
            .opacity(!canSignIn && connection.removeArguments == nil ? 0 : 1)
    }

    private func confirmRemoval(_ connection: ClaudeConnection, _ account: Account) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Claude Code takes it out of this account's configuration, for Terminal and other programs too, and forgets its sign-in.")
                .font(.system(size: 12.5)).foregroundStyle(Theme.ink).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            RunsWords(command: "claude " + (connection.removeArguments ?? []).joined(separator: " "), what: "This changes \(model.paths.displayPath(account.folder.globalConfigFile(home: model.paths.home))).")
            HStack(spacing: 6) {
                if busy { Spinner(size: 11, quiet: true) }
                Spacer(minLength: 0)
                Button("Cancel") { removing = nil }
                Button("Remove \(connection.name)", role: .destructive) { Task { await remove(connection, account) } }.disabled(busy)
            }
            .buttonStyle(QuietButtonStyle(compact: true))
        }
        .padding(12).background(Theme.sunken, in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
        .padding(.horizontal, 10).padding(.bottom, 10)
    }

    // MARK: Doing it

    private func add(_ new: ClaudeConnection.New, to account: Account) async {
        busy = true
        let problem = await model.addConnection(new, to: account.id)
        busy = false
        if problem == nil { adding = false }
        said = problem.map { ($0, false) } ?? ("Added \(new.name). New sessions have it. If it needs a sign-in, checking connections says so.", true)
        await read(account)
    }

    private func remove(_ connection: ClaudeConnection, _ account: Account) async {
        busy = true
        let problem = await model.removeConnection(connection, from: account.id)
        busy = false
        removing = nil
        said = problem.map { ($0, false) } ?? ("Removed \(connection.name).", true)
        await read(account)
    }
}

extension ClaudeConnection.State {
    var words: String {
        switch self {
        case .connected: "Connected"
        case .needsSignIn: "Needs a sign-in"
        case .waitsForYes: "Claude Code asks you about it in the project"
        case .off: "Turned off in Claude Code"
        case .blocked: "Your organization doesn't allow it"
        case .notChecked: "Not tried: this folder isn't one you've trusted yet"
        case .failed(let why): why.isEmpty ? "Didn't connect" : why
        }
    }
}

/// How a connection is doing, by shape as well as colour.
private struct StateMark: View {
    let state: ClaudeConnection.State?

    var body: some View {
        Group {
            switch state {
            case .connected?: Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.good)
            case .needsSignIn?: Image(systemName: "person.crop.circle.badge.exclamationmark").foregroundStyle(Theme.caution)
            case .waitsForYes?: Image(systemName: "hand.raised.fill").foregroundStyle(Theme.caution)
            case .failed?, .blocked?: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.danger)
            case .off?: Image(systemName: "minus.circle").foregroundStyle(Theme.inkTertiary)
            case .notChecked?, nil: Image(systemName: "circle.dotted").foregroundStyle(Theme.inkTertiary)
            }
        }
        .font(.system(size: 13)).frame(width: 18).help(state?.words ?? "Not checked yet").accessibilityLabel(state?.words ?? "Not checked yet")
    }
}

/// What runs, and what file it changes, before the person says yes.
private struct RunsWords: View {
    let command: String
    var given: String?
    let what: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(command).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.inkSecondary)
            if let given { Text(given).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.inkTertiary) }
            Text(what).font(.system(size: 12)).foregroundStyle(Theme.inkTertiary)
        }
        .lineLimit(4).truncationMode(.middle).textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Fills in a new connection and says what will run.
private struct ConnectionMaker: View {
    @Environment(AppModel.self) private var model
    let account: Account
    let projects: [URL]
    let existing: [ClaudeConnection]
    let busy: Bool
    let add: (ClaudeConnection.New) -> Void
    let cancel: () -> Void

    @State private var new = ClaudeConnection.New()
    @State private var tried = false

    var body: some View {
        let taken = existing.filter { one in
            if case .folder(let path) = one.origin { return path == new.folder }
            return one.origin == .account && new.folder == nil
        }.map(\.name)
        let problem = new.problem(existing: taken)
        VStack(alignment: .leading, spacing: 12) {
            QuietSwitch(choices: [(true, "A site"), (false, "A program on this Mac")], selection: $new.isSite)
            HStack(spacing: 8) {
                TextField("", text: $new.name).prompt("Name, like notion", shown: new.name.isEmpty).quietField().accessibilityLabel("Name").frame(width: 170)
                TextField("", text: $new.target).prompt(new.isSite ? "https://mcp.notion.com/mcp" : "npx -y airtable-mcp-server", shown: new.target.isEmpty).quietField()
                    .accessibilityLabel(new.isSite ? "Address" : "Command")
            }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(new.secrets.indices, id: \.self) { index in
                    HStack(spacing: 8) {
                        TextField("", text: $new.secrets[index].name).prompt(new.isSite ? "Authorization" : "API_KEY", shown: new.secrets[index].name.isEmpty).quietField()
                            .accessibilityLabel(new.isSite ? "Header" : "Variable").frame(width: 170)
                        SecureField("", text: $new.secrets[index].value).prompt(new.isSite ? "Bearer …" : "Its value", shown: new.secrets[index].value.isEmpty).quietField().accessibilityLabel("Its value")
                        Button { new.secrets.remove(at: index) } label: { Image(systemName: "xmark") }.buttonStyle(PaneButtonStyle()).help("Take it out").accessibilityLabel("Take it out")
                    }
                }
                Button(new.isSite ? "Add a header, such as a key" : "Add a variable, such as a key") { new.secrets.append(("", "")) }.buttonStyle(QuietLinkStyle())
                    .help("It goes straight to Claude Code. Lanes doesn't keep it.")
            }
            HStack(spacing: 8) {
                Text("Use it").font(.system(size: 13)).foregroundStyle(Theme.inkSecondary)
                QuietPicker(name: "Where", chosen: new.folder.map { "only in \(URL(fileURLWithPath: $0).folderName)" } ?? "in every folder", selection: $new.folder) {
                    Text("in every folder").tag(String?.none)
                    ForEach(projects, id: \.path) { Text("only in \($0.folderName)").tag(String?.some($0.path)) }
                }
                .fixedSize()
                Spacer(minLength: 0)
            }
            if problem == nil {
                RunsWords(command: "claude " + ClaudeConnection.addArguments(new).joined(separator: " "), given: new.shown,
                          what: "Claude Code reads the second line\(new.secrets.isEmpty ? "" : ", with the real values,") and saves it in \(model.paths.displayPath(account.folder.globalConfigFile(home: model.paths.home))).")
            } else if tried, let problem {
                Text(problem).font(.system(size: 12)).foregroundStyle(Theme.caution).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 6) {
                if busy { Spinner(size: 11, quiet: true) }
                Spacer(minLength: 0)
                Button("Cancel", action: cancel).buttonStyle(QuietButtonStyle())
                Button("Add") { if problem == nil { add(new) } else { tried = true } }.buttonStyle(PrimaryButtonStyle()).disabled(busy)
            }
        }
        .padding(14).background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
    }
}
