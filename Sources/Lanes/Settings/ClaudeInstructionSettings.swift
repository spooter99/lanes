import SwiftUI
import LanesCore

/// Settings: CLAUDE.md, what Claude remembers, and what runs by itself.
struct ClaudeInstructionSettings: View {
    @Environment(AppModel.self) private var model
    @State private var found: Found?
    @State private var setup = ClaudeSetup()
    @State private var open: String?

    /// What an account's sessions read, and what Claude wrote down.
    private struct Found: Sendable {
        struct Project: Identifiable, Sendable {
            let folder: URL
            let notes: [ClaudeNote]
            var id: String { folder.path }
        }

        var everywhere: [ClaudeNote] = []
        var main: [ClaudeNote] = []
        var projects: [Project] = []
        var memory: [Project] = []
    }

    var body: some View {
        if let account = model.claudeAccount ?? model.accounts.first {
            VStack(alignment: .leading, spacing: 12) {
                ClaudeScopePicker(everyAccount: false)
                Text("These are your files. Lanes shows them, and opens them in your own app to change them.")
                    .font(.system(size: 12)).foregroundStyle(Theme.inkSecondary).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 24) {
                if let found {
                    instructions(found, account)
                    memory(found, account)
                    hooks()
                }
            }
            .reads(account.id) { await read(account) }
            .onChange(of: account.id) { (found, open) = (nil, nil) }
        }
    }

    private func read(_ account: Account) async {
        let folder = model.claudeFolder(account), home = model.paths.home
        let main = model.mainFolder(sharing: \.instructions, with: account)
        // Shared memory is the main folder's, wherever the account itself keeps its own.
        let shared = model.mainFolder(sharing: \.memory, with: account)
        let setup = await model.readClaudeSetup(account), projects = await model.claudeProjects(account.id)
        let result = await Task.detached {
            var out = Found()
            out.everywhere = ClaudeNote.instructions(accountFolder: folder)
            out.main = main.map(ClaudeNote.instructions(accountFolder:)) ?? []
            out.projects = projects.map { .init(folder: $0, notes: ClaudeNote.instructions(project: $0)) }.filter { !$0.notes.isEmpty }
            var seen = Set<String>()
            for project in projects {
                guard let place = ClaudeNote.memoryFolder(project: project, configFolder: shared ?? folder, setting: shared == nil ? setup.memoryFolder : nil, home: home),
                      seen.insert(place.path).inserted else { continue }
                let notes = ClaudeNote.memory(in: place)
                if !notes.isEmpty { out.memory.append(.init(folder: ProjectKey.memoryRoot(for: project), notes: notes)) }
            }
            return out
        }.value
        (self.setup, found) = (setup, result)
    }

    // MARK: Instructions

    @ViewBuilder private func instructions(_ found: Found, _ account: Account) -> some View {
        PageSection(title: "For every project") {
            if found.everywhere.isEmpty, found.main.isEmpty {
                NothingHere("This account has no CLAUDE.md. It's a page of what Claude should always know, such as how you like things done. Tell Claude “add this to my own CLAUDE.md”, and it writes it.")
            } else { notes(found.everywhere + found.main.filter { note in !found.everywhere.contains(note) }, main: Set(found.main.map(\.id))) }
        }
        if !found.projects.isEmpty {
            PageSection(title: "In your projects") {
                ForEach(found.projects) { project in folder(project) }
            }
        }
    }

    private func notes(_ notes: [ClaudeNote], main: Set<String> = []) -> some View {
        RowList(items: notes) { note in
            ReadableRow(title: note.title, detail: [note.what, main.contains(note.id) ? "From the main folder" : ""].filter { !$0.isEmpty }.joined(separator: " · "), file: note.file, open: $open)
        }
    }

    private func folder(_ project: Found.Project) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(project.folder.folderName, systemImage: "folder").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.inkSecondary)
                .help(model.paths.displayPath(project.folder)).accessibilityAddTraits(.isHeader)
            notes(project.notes)
        }
        .padding(.top, 2)
    }

    // MARK: Memory

    private func memory(_ found: Found, _ account: Account) -> some View {
        let standing = ClaudeStanding(model: model, scope: account.id, files: [(account, setup.says)])
        return PageSection(title: "What Claude remembers", detail: "Notes it writes for itself, for each project. You can change or delete any of them.") {
            RowGroup { ClaudeSwitchRow(standing: standing, title: "Let Claude remember", detail: "Off, it neither reads its notes nor writes new ones in the sessions Lanes starts.", item: .memory) }
            if found.memory.isEmpty { NothingHere("No notes yet in the projects this account worked in lately.") }
            ForEach(found.memory) { project in folder(project) }
        }
    }

    // MARK: Hooks

    @ViewBuilder private func hooks() -> some View {
        if setup.hooksOff {
            Notice(kind: .warning, text: "This account's settings turn off every hook, and with them two that Lanes needs: your limits don't show, and answers appear only once they're finished. Take disableAllHooks out of its settings.json to have them back.")
        }
        if !setup.hooks.isEmpty {
            PageSection(title: "What runs by itself", detail: "Hooks from this account's settings. Change them in its settings.json, or ask Claude to.") {
                RowList(items: setup.hooks) { hook in
                    HStack(spacing: 10) {
                        Image(systemName: "bolt").font(.system(size: 12)).foregroundStyle(Theme.inkTertiary).frame(width: 16)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(hook.when).font(.system(size: 13)).foregroundStyle(Theme.ink)
                            if let matcher = hook.matcher { Text("For \(matcher.replacingOccurrences(of: "|", with: ", "))").font(.system(size: 12)).foregroundStyle(Theme.inkSecondary).lineLimit(2) }
                        }
                        .help(hook.event)
                        Spacer(minLength: 8)
                        Text(hook.runs).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.inkSecondary).lineLimit(1).truncationMode(.middle)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 9).frame(minHeight: 42)
                }
            }
        }
    }
}
