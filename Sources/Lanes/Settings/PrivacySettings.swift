import SwiftUI
import AppKit
import LanesCore

/// Settings: what Lanes keeps and where, and what it never does (docs/TRUST.md, in short).
struct PrivacySettings: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @State private var copies: (days: Int, newest: Date?) = (0, nil)
    @State private var indexSize = 0

    private static let never = [
        "Reads, copies or sends your passwords, sign-in codes or tokens. You sign in with each agent's own program, in your browser.",
        "Comes between an agent and its maker, or changes its program.",
        "Passes a conversation to another company by itself. You choose another agent, or let a project's agent hand out its work.",
        "Moves work from one account to another, or switches when one reaches its limit.",
        "Sends anything anywhere. No tracking and no crash reports.",
        "Stops or changes a session it didn't start.",
    ]

    var body: some View {
        PageSection(title: "What Lanes keeps") {
            RowGroup {
                SettingRow(.lists, detail: "Your accounts, what your conversations are called, schedules and these settings. In \(model.paths.displayPath(model.paths.appSupport)), readable only by you.") {
                    show(model.paths.appSupport)
                }
                RowLine()
                SettingRow(.copies, detail: copiesNote) { show(model.paths.copiesDirectory).disabled(copies.days == 0) }
                RowLine()
                SettingRow(.index, detail: indexNote) {
                    if model.preferences.searchInside {
                        Button("Delete") { model.setSearchInside(false); indexSize = 0 }.help("Deletes the index and turns off searching inside conversations")
                    } else {
                        Button("Set up…") { model.openSettings(.conversations) }.help("Search inside conversations is in Conversations")
                    }
                }
                RowLine()
                SettingRow(.saved) { EmptyView() }
                RowLine()
                SettingRow(.agentChats) { show(model.paths.chatsDirectory).disabled(!FileManager.default.fileExists(atPath: model.paths.chatsDirectory.path)) }
                RowLine()
                SettingRow(.projectFiles) { show(model.paths.projectsDirectory).disabled(!FileManager.default.fileExists(atPath: model.paths.projectsDirectory.path)) }
            }
            .buttonStyle(QuietButtonStyle(compact: true))
        }
        .task(id: model.indexing) { await measure() }
        PageSection(title: Setting.never.title) {
            Button("The whole list") { NSWorkspace.shared.open(AppModel.page("docs/TRUST.md")) }.buttonStyle(PaneButtonStyle())
                .help("What Lanes touches, and never does, on GitHub")
        } content: {
            VStack(alignment: .leading, spacing: 9) {
                ForEach(Self.never, id: \.self) { line in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.inkTertiary).accessibilityHidden(true)
                        Text(line).font(.system(size: 13)).foregroundStyle(Theme.ink).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        RowGroup {
            SettingRow(.report) { Button("Report…") { openWindow(id: "problem") }.buttonStyle(QuietButtonStyle(compact: true)) }
        }
    }

    private func show(_ folder: URL) -> some View {
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
    }

    private var copiesNote: String {
        guard copies.days > 0 else { return "A copy of those lists each day, kept for two weeks. There's none yet." }
        let newest = copies.newest.map { Calendar.current.isDateInToday($0) ? "today" : ConversationDate.label(for: $0) }
        return "A copy of those lists each day, kept for two weeks: \(copies.days) now, the newest from \(newest ?? "earlier"). If a list is ever damaged, Lanes goes back to one by itself."
    }

    private var indexNote: String {
        guard model.preferences.searchInside else { return "There's none: searching inside conversations is off." }
        return "The words of your conversations, for ⌘K. \(model.indexing ? "Being made now." : indexSize.formatted(.byteCount(style: .file))) Deleting it also turns that search off."
    }

    private func measure() async {
        let paths = model.paths
        let found = await Task.detached { (SafetyCopies(folder: paths.copiesDirectory).summary, ConversationSearch.size(paths.searchFile)) }.value
        copies = found.0
        indexSize = found.1
    }
}
