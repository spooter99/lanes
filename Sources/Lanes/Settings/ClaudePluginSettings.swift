import SwiftUI
import AppKit
import LanesCore

/// Settings: Plugins, skills, agents and commands.
struct ClaudePluginSettings: View {
    @Environment(AppModel.self) private var model
    @State private var plugins: [ClaudePlugin]?
    @State private var files: [ClaudeFile.Kind: [ClaudeFile]] = [:]
    @State private var setup = ClaudeSetup()
    @State private var open: String?

    var body: some View {
        if let account = model.claudeAccount ?? model.accounts.first {
            VStack(alignment: .leading, spacing: 12) {
                ClaudeScopePicker(everyAccount: false)
                Text("What's turned off here stays out of the sessions Lanes starts, from their next start on. The account's own settings, and other programs, don't change.")
                    .font(.system(size: 12)).foregroundStyle(Theme.inkSecondary).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 24) {
                if let plugins {
                    let standing = ClaudeStanding(model: model, scope: account.id, files: [(account, setup.says)])
                    installed(plugins, account, standing)
                    own(.skill, "Skills", "What Claude knows how to do your way. You can also start one with / and its name.", "No skills in this account yet. A skill is a folder with a SKILL.md in it. Ask Claude to write one, and it's listed here.", standing)
                    own(.command, "Commands", "Messages you've saved, started with / and their name.", nil, standing)
                    own(.agent, "Helpers", "Agents Claude can hand a part of the work to.", nil, standing)
                }
            }
            .reads(account.id) { await read(account) }
            .onChange(of: account.id) { (plugins, open) = (nil, nil) }
        }
    }

    private func read(_ account: Account) async {
        let folder = model.claudeFolder(account), setup = await model.readClaudeSetup(account)
        let (found, files) = await Task.detached {
            (ClaudePlugin.list(accountFolder: folder, settings: setup.says),
             Dictionary(uniqueKeysWithValues: [ClaudeFile.Kind.skill, .command, .agent].map { ($0, ClaudeFile.list($0, in: folder)) }))
        }.value
        (self.setup, self.files, plugins) = (setup, files, found)
    }

    private func installed(_ plugins: [ClaudePlugin], _ account: Account, _ standing: ClaudeStanding) -> some View {
        PageSection(title: "Plugins", detail: "Skills, helpers and connections that come together.") {
            Button("Browse plugins…") { model.browsePlugins(account.id) }.buttonStyle(QuietButtonStyle(compact: true))
                .help("Opens Claude Code's own plugin screen for this account, to find, add and remove them")
        } content: {
            if plugins.isEmpty { NothingHere("No plugins in this account yet. Browse them on Claude Code's own screen.") } else {
                RowList(items: plugins) { plugin in
                    let value = standing.value(\.plugins[plugin.id]), on = value.now ?? false
                    HStack(spacing: 10) {
                        Image(systemName: "puzzlepiece.extension").font(.system(size: 12)).foregroundStyle(Theme.inkTertiary).frame(width: 16)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text(plugin.name).font(.system(size: 13)).foregroundStyle(Theme.ink)
                                Text(([plugin.from] + [plugin.version].compactMap { $0 }).joined(separator: " · ")).font(.system(size: 11.5)).foregroundStyle(Theme.inkTertiary)
                            }
                            .lineLimit(1)
                            if !plugin.what.isEmpty { Text(plugin.what).font(.system(size: 12)).foregroundStyle(Theme.inkSecondary).lineLimit(2) }
                            Text(holds(plugin)).font(.system(size: 12)).foregroundStyle(Theme.inkTertiary).lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        ClaudeUseSwitch(name: plugin.name, on: on) { on in standing.set(\.plugins[plugin.id], on == (value.otherwise ?? false) ? nil : on) }
                            .disabled(plugin.folder == nil && !on)
                            .help(plugin.folder == nil ? "It isn't on this Mac" : "Use it in the sessions Lanes starts")
                    }
                    .padding(.horizontal, 14).padding(.vertical, 9).frame(minHeight: 42)
                    .contextMenu { if let folder = plugin.folder { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([folder]) } } }
                }
            }
        }
    }

    private func holds(_ plugin: ClaudePlugin) -> String {
        guard plugin.folder != nil else { return "In the settings, and not on this Mac" }
        let all = plugin.holds.isEmpty ? ["Nothing Lanes can list"] : plugin.holds
        return (all + (plugin.project.map { ["only in \(URL(fileURLWithPath: $0).folderName)"] } ?? [])).joined(separator: ", ")
    }

    @ViewBuilder private func own(_ kind: ClaudeFile.Kind, _ title: String, _ detail: String, _ none: String?, _ standing: ClaudeStanding) -> some View {
        let found = files[kind] ?? []
        if !found.isEmpty || none != nil {
            PageSection(title: title, detail: found.isEmpty ? nil : detail) {
                if found.isEmpty, let none { NothingHere(none) } else {
                    RowList(items: found) { file in
                        ReadableRow(title: (kind == .agent ? "" : "/") + file.name, detail: words(file), symbol: kind.symbol, file: file.file, open: $open) {
                            if kind == .skill {
                                let value = standing.value(\.skills[file.name])
                                ClaudeUseSwitch(name: file.name, on: value.now ?? true) { on in standing.set(\.skills[file.name], on == (value.otherwise ?? true) ? nil : on) }
                                    .help("Use it in the sessions Lanes starts")
                            }
                        }
                    }
                }
            }
        }
    }

    private func words(_ file: ClaudeFile) -> String {
        let notes = [file.hidden ? "Only Claude uses it" : nil, file.linked ? "From the main folder" : nil].compactMap { $0 }
        return ([file.what].filter { !$0.isEmpty } + notes).joined(separator: " · ")
    }
}

private extension ClaudeFile.Kind {
    var symbol: String {
        switch self {
        case .skill: "wand.and.stars"
        case .command: "chevron.left.forwardslash.chevron.right"
        case .agent: "person.crop.square"
        case .style: "textformat"
        }
    }
}
