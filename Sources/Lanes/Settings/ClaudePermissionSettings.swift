import SwiftUI
import AppKit
import LanesCore

/// Settings: What Claude may do without asking.
struct ClaudePermissionSettings: View {
    @Environment(AppModel.self) private var model
    @State private var setups: [UUID: ClaudeSetup]?
    @State private var connections: [String] = []
    @State private var adding = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ClaudeScopePicker()
            ClaudeChangesNote()
        }
        VStack(alignment: .leading, spacing: 24) {
            if let setups {
                let accounts = model.claudeAccount.map { [$0] } ?? model.accounts
                rules(accounts, setups)
                folders(accounts, setups)
                sandbox(ClaudeStanding(model: model, scope: model.claudeAccount?.id, files: accounts.compactMap { account in setups[account.id].map { (account, $0.says) } }))
            }
        }
        .reads(model.claudeAccount?.id) { await read() }
        .onChange(of: model.claudeAccount?.id) { adding = false }
    }

    private func read() async {
        var out: [UUID: ClaudeSetup] = [:], names = Set<String>()
        for account in model.accounts {
            out[account.id] = await model.readClaudeSetup(account)
            if model.claudeAccount?.id == nil || model.claudeAccount?.id == account.id { names.formUnion(await model.readConnections(account).map(\.fullName)) }
        }
        (setups, connections) = (out, names.sorted())
    }

    // MARK: Rules

    /// A rule with where it's from. Only Lanes' own, seen where they were made, can be taken out.
    private struct Line: Identifiable {
        let rule: String
        let answer: PermissionRules.Answer
        let from: String?
        var id: String { "\(answer.rawValue) \(from ?? "") \(rule)" }
    }

    private func lines(_ answer: PermissionRules.Answer, _ accounts: [Account], _ setups: [UUID: ClaudeSetup]) -> [Line] {
        var out = model.claudeChoices(for: model.claudeAccount?.id).rules[answer].map { Line(rule: $0, answer: answer, from: nil) }
        if model.claudeAccount?.id != nil { out += model.preferences.claude.rules[answer].map { Line(rule: $0, answer: answer, from: "All accounts") } }
        for account in accounts {
            guard let setup = setups[account.id] else { continue }
            let own = accounts.count > 1 ? Redaction.text(model.displayName(account)) : "This account's settings"
            out += setup.says.rules[answer].map { Line(rule: $0, answer: answer, from: setup.sharedRules[answer].contains($0) ? "The main folder" : own) }
        }
        // The same rule in several accounts' settings: once.
        var seen: [String: Int] = [:], once: [Line] = []
        for line in out {
            if line.from != nil, let index = seen[line.rule] { once[index] = Line(rule: line.rule, answer: answer, from: once[index].from == nil ? nil : once[index].from == line.from ? line.from : "Several accounts") } else {
                seen[line.rule] = once.count
                once.append(line)
            }
        }
        return once
    }

    private func rules(_ accounts: [Account], _ setups: [UUID: ClaudeSetup]) -> some View {
        let groups = [PermissionRules.Answer.deny, .ask, .allow].map { ($0, lines($0, accounts, setups)) }.filter { !$0.1.isEmpty }
        return PageSection(title: "Rules", detail: "They hold in every mode. Never comes first, then ask, then always.") {
            if !adding { Button("Add a rule…") { adding = true }.buttonStyle(QuietButtonStyle(compact: true)) }
        } content: {
            if adding { RuleMaker(connections: connections, taken: model.claudeChoices(for: model.claudeAccount?.id).rules) { rule, answer in
                model.changeClaude(for: model.claudeAccount?.id) { $0.rules[answer].append(rule) }
                adding = false
            } cancel: { adding = false } }
            if groups.isEmpty, !adding { NothingHere("None yet, so Claude asks as its mode says. A rule can let it run your tests without asking, or keep it out of a folder.") }
            ForEach(groups, id: \.0) { answer, lines in
                VStack(alignment: .leading, spacing: 8) {
                    Label(answer.title, systemImage: answer.symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.inkSecondary).accessibilityAddTraits(.isHeader)
                    RowList(items: lines) { line in
                        RuleRow(rule: line.rule, from: line.from, remove: line.from == nil ? { model.changeClaude(for: model.claudeAccount?.id) { $0.rules[line.answer].removeAll { $0 == line.rule } } } : nil)
                    }
                }
                .padding(.top, 2)
            }
        }
    }

    // MARK: Folders

    private struct Folder: Identifiable {
        let path: String
        let from: String?
        var id: String { "\(from ?? "") \(path)" }
    }

    private func folders(_ accounts: [Account], _ setups: [UUID: ClaudeSetup]) -> some View {
        var shown = model.claudeChoices(for: model.claudeAccount?.id).folders.map { Folder(path: $0, from: nil) }
        if model.claudeAccount?.id != nil { shown += model.preferences.claude.folders.map { Folder(path: $0, from: "All accounts") } }
        for account in accounts {
            shown += (setups[account.id]?.says.folders ?? []).map { Folder(path: $0, from: accounts.count > 1 ? Redaction.text(model.displayName(account)) : "This account's settings") }
        }
        return PageSection(title: "Other folders", detail: "Claude works in the folder a conversation starts in. In these it may read and change files too.") {
            Button("Add a folder…", action: addFolder).buttonStyle(QuietButtonStyle(compact: true))
        } content: {
            if !shown.isEmpty {
                RowList(items: shown) { folder in
                    RuleRow(symbol: "folder", words: model.paths.displayPath(folder.path), rule: nil, from: folder.from,
                            remove: folder.from == nil ? { model.changeClaude(for: model.claudeAccount?.id) { $0.folders.removeAll { $0 == folder.path } } } : nil)
                }
            }
        }
    }

    private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.directoryURL = model.paths.home
        panel.message = "Choose folders Claude may work in, besides a conversation's own"
        guard panel.runModal() == .OK else { return }
        let chosen = panel.urls.map(\.path)
        model.changeClaude(for: model.claudeAccount?.id) { choices in choices.folders += chosen.filter { !choices.folders.contains($0) } }
    }

    // MARK: Sandbox

    private func sandbox(_ standing: ClaudeStanding) -> some View {
        let on = standing.value(\.switches[.sandbox]).now ?? false
        return PageSection(title: "Sandbox") {
            RowGroup {
                ClaudeSwitchRow(standing: standing, title: "Run commands in a sandbox",
                                detail: "macOS keeps them from changing files outside the project, and Claude Code asks before one connects to a new site. Some tools don't work inside it.", item: .sandbox)
                if on {
                    RowLine()
                    ClaudeSwitchRow(standing: standing, title: "Don't ask about commands in the sandbox", detail: "Those that need to leave it still ask.", item: .sandboxFree)
                }
            }
        }
    }
}

extension PermissionRules.Answer {
    var title: String {
        switch self {
        case .allow: "Always allowed"
        case .ask: "Ask first"
        case .deny: "Never"
        }
    }

    var symbol: String {
        switch self {
        case .allow: "checkmark"
        case .ask: "hand.raised"
        case .deny: "nosign"
        }
    }
}

/// A rule in plain words, as it's written under them, and where it's from or a way to take it out.
private struct RuleRow: View {
    var symbol: String?
    let words: String
    let rule: String?
    let from: String?
    let remove: (() -> Void)?

    init(rule: String, from: String?, remove: (() -> Void)?) { self.init(words: PermissionRule.words(rule), rule: rule, from: from, remove: remove) }

    init(symbol: String? = nil, words: String, rule: String?, from: String?, remove: (() -> Void)?) {
        (self.symbol, self.words, self.rule, self.from, self.remove) = (symbol, words, rule, from, remove)
    }

    var body: some View {
        HStack(spacing: 10) {
            if let symbol { Image(systemName: symbol).font(.system(size: 12)).foregroundStyle(Theme.inkTertiary).frame(width: 16) }
            VStack(alignment: .leading, spacing: 2) {
                Text(words).font(.system(size: 13)).foregroundStyle(Theme.ink).lineLimit(2).truncationMode(.middle)
                if let rule, rule != words { Text(rule).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(Theme.inkTertiary).lineLimit(1).truncationMode(.middle).textSelection(.enabled) }
            }
            .help(rule ?? words)
            Spacer(minLength: 8)
            if let from { Text(from).font(.system(size: 12)).foregroundStyle(Theme.inkTertiary).lineLimit(1).truncationMode(.middle).frame(maxWidth: 170, alignment: .trailing) }
            if let remove {
                Button(action: remove) { Image(systemName: "xmark") }.buttonStyle(PaneButtonStyle()).help("Take it out").accessibilityLabel("Take out \(words)")
            }
        }
        .padding(.leading, 14).padding(.trailing, remove == nil ? 14 : 8).padding(.vertical, 8).frame(minHeight: 42)
    }
}

/// Makes a rule from plain words, and shows it as it's made. Someone who knows how they're written can write one.
private struct RuleMaker: View {
    @Environment(AppModel.self) private var model
    let connections: [String]
    let taken: PermissionRules
    let add: (String, PermissionRules.Answer) -> Void
    let cancel: () -> Void

    private enum Kind: CaseIterable, Hashable {
        case run, read, change, fetch, connection, written

        var title: String {
            switch self {
            case .run: "Run commands that start with"
            case .read: "Read files in"
            case .change: "Change files in"
            case .fetch: "Open pages of the site"
            case .connection: "Use the connection"
            case .written: "A rule I write myself"
            }
        }

        var example: String {
            switch self {
            case .run: "npm test"
            case .read: ".env, or a folder"
            case .change: "a folder"
            case .fetch: "docs.swift.org"
            case .connection: "github"
            case .written: "Bash(git push *)"
            }
        }
    }

    @State private var kind = Kind.run
    @State private var text = ""
    /// The text is a folder picked in Finder, so everything in it is meant.
    @State private var folder: String?
    @State private var answer = PermissionRules.Answer.allow

    private var rule: String {
        switch kind {
        case .run: PermissionRule.run(text)
        case .read, .change: PermissionRule.files(text, change: kind == .change, home: model.paths.home, isFolder: folder == text)
        case .fetch: PermissionRule.fetch(text)
        case .connection: PermissionRule.connection(text)
        case .written: text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    var body: some View {
        let rule = rule
        let problem = rule.isEmpty ? nil : taken[answer].contains(rule) ? "You have this rule already." : PermissionRule.problem(rule, as: answer)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text("Claude").font(.system(size: 13)).foregroundStyle(Theme.inkSecondary)
                QuietSwitch(choices: [(.allow, "may always"), (.ask, "asks before it can"), (.deny, "may never")], selection: $answer)
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                QuietPicker(name: "What the rule is about", chosen: kind.title, selection: $kind) { ForEach(Kind.allCases, id: \.self) { Text($0.title).tag($0) } }.fixedSize()
                if kind == .connection, !connections.isEmpty {
                    QuietPicker(name: "Connection", chosen: text.isEmpty ? "Choose one" : text, selection: $text) { ForEach(connections, id: \.self) { Text($0).tag($0) } }
                    Spacer(minLength: 0)
                } else {
                    TextField("", text: $text).prompt(kind.example, shown: text.isEmpty).quietField()
                        .font(kind == .written || kind == .run ? .system(size: 12.5, design: .monospaced) : .system(size: 13))
                        .accessibilityLabel(kind.title).onSubmit { if !rule.isEmpty, problem == nil { add(rule, answer) } }
                }
                if [.read, .change].contains(kind) { Button("Choose…", action: choose).buttonStyle(QuietButtonStyle()) }
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(rule.isEmpty ? "The rule shows here." : rule).font(.system(size: 12, design: .monospaced)).foregroundStyle(rule.isEmpty ? Theme.inkTertiary : Theme.inkSecondary).textSelection(.enabled)
                    if let problem { Text(problem).font(.system(size: 12)).foregroundStyle(Theme.caution).fixedSize(horizontal: false, vertical: true) }
                }
                Spacer(minLength: 8)
                Button("Cancel", action: cancel).buttonStyle(QuietButtonStyle())
                Button("Add") { add(rule, answer) }.buttonStyle(PrimaryButtonStyle()).disabled(rule.isEmpty || problem != nil)
            }
        }
        .padding(14).background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .onChange(of: kind) { (text, folder) = ("", nil) }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.showsHiddenFiles = true
        panel.directoryURL = model.paths.home
        panel.message = kind == .change ? "Choose the file or folder" : "Choose the file or folder Claude reads"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        var isFolder: ObjCBool = false
        FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder)
        text = url.path
        folder = isFolder.boolValue ? url.path : nil
    }
}
