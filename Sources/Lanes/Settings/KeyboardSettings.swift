import SwiftUI
import LanesCore

/// Something the keyboard does in Lanes. Keep this list as the menus (`LanesCommands`), the writing
/// box (`MessageField`), the chat and the terminal have it.
struct Shortcut: Identifiable {
    let title: String
    /// Its keys with spaces between them; "or" and "to" are read as words.
    let keys: String
    var words = ""
    var id: String { title }
    var setting: Setting { Setting(.keyboard, title, words: words + " shortcut key", keys: keys) }

    init(_ title: String, _ keys: String, words: String = "") {
        self.title = title
        self.keys = keys
        self.words = words
    }

    static let groups: [(name: String, shortcuts: [Shortcut])] = [
        ("Anywhere", [
            Shortcut("New session", "⌘ N", words: "start conversation chat"),
            Shortcut("New project", "⌥ ⌘ N", words: "start make stream of work"),
            Shortcut("Every project", "⌥ ⌘ P", words: "projects page list"),
            Shortcut("Go to anything", "⌘ K", words: "search find palette open conversation folder action"),
            Shortcut("The next one that needs you", "⌘ J", words: "waiting permission question"),
            Shortcut("Show or hide the sidebar", "⌃ ⌘ S"),
            Shortcut("Settings", "⌘ ,", words: "preferences"),
            Shortcut("These shortcuts", "⌘ /", words: "keyboard help list"),
            Shortcut("Add an account", "⇧ ⌘ N"),
            Shortcut("Bring up Lanes' window", "⇧ ⌘ 0", words: "show main"),
            Shortcut("Close a pane, or the window", "⌘ W"),
        ]),
        ("Between conversations", [
            Shortcut("The one you were in before, and on through them", "⌃ Tab or ⌃ ⇧ Tab", words: "recent last switch"),
            Shortcut("The conversation above or below", "⌥ ⌘ ↑ or ⌥ ⌘ ↓", words: "previous next switch"),
            Shortcut("The same, with other keys", "⇧ ⌘ [ or ⇧ ⌘ ]", words: "previous next conversation above below"),
            Shortcut("A pane, or a running conversation, by its place", "⌘ 1 to ⌘ 8", words: "number go to switch tab"),
            Shortcut("Open beside the others", "⌘ Click", words: "side by side split grid sidebar"),
            Shortcut("Open every one up to here", "⇧ Click", words: "side by side range grid sidebar"),
            Shortcut("Open beside, whatever is open", "⌥ Click", words: "side by side split sidebar option"),
            Shortcut("Open in its own window", "⌥ ⌘ Click", words: "separate window sidebar"),
        ]),
        ("In a conversation", [
            Shortcut("Switch between the chat and its terminal", "⌥ ⌘ T"),
            Shortcut("Compare what several agents did", "⌃ ⌘ C", words: "together results side by side keep"),
            Shortcut("Its details", "⌘ I", words: "info branch model pull request context"),
            Shortcut("What's in this chat", "⌥ ⌘ I", words: "remote control artifacts files panel side show hide"),
            Shortcut("A project's Overview", "⌥ ⌘ O", words: "chats context instructions memory show hide"),
            Shortcut("A new chat in the project that's open", "⌃ ⌘ N", words: "start thread"),
            Shortcut("Choose the agent and its model", "⌥ ⌘ M", words: "switch claude codex grok gemini opus sonnet haiku gpt hand over"),
            Shortcut("Stop what it's doing", "Esc", words: "interrupt cancel escape claude agent"),
            Shortcut("Close what's open beside the chat", "Esc", words: "panel escape"),
            Shortcut("Ask something on the side", "⌘ ;", words: "btw question quick"),
            Shortcut("How much the chat shows: summary, normal, everything", "⌃ O", words: "verbose detail steps"),
            Shortcut("Comment on the change you're at", "⌃ ⌘ M", words: "review line changes diff"),
            Shortcut("Send your comments on the changes", "⌘ Return", words: "review enter"),
            Shortcut("Find", "⌘ F", words: "search in conversation"),
            Shortcut("The next match, or the one before", "⌘ G or ⇧ ⌘ G", words: "find search"),
            Shortcut("The change above or below", "⌃ ⌘ ↑ or ⌃ ⌘ ↓", words: "changes diff previous next"),
            Shortcut("From Claude Code's own screen back to the chat", "⌘ Esc", words: "terminal drawer done escape"),
            Shortcut("Bigger or smaller text", "⌘ + or ⌘ −", words: "zoom font size"),
            Shortcut("The usual text size", "⌘ 0", words: "zoom font reset"),
        ]),
        ("While writing", [
            Shortcut("Send", "Return or ⌘ Return", words: "message enter"),
            Shortcut("A new line", "⇧ Return or ⌥ Return", words: "enter break"),
            Shortcut("Change the mode: ask first, accept edits, plan, auto", "⇧ Tab", words: "permission cycle"),
            Shortcut("Run a command", "/", words: "slash"),
            Shortcut("Name a file", "@", words: "mention at"),
            Shortcut("Take the first suggestion", "Tab", words: "complete autocomplete"),
            Shortcut("Bring back what you sent before", "↑", words: "history last message recall"),
        ]),
        ("In “Go to anything”", [
            Shortcut("Up and down the list", "↑ or ↓"),
            Shortcut("Open it", "Return", words: "enter"),
            Shortcut("Open it beside the others", "⌘ Return", words: "side by side enter"),
        ]),
        ("In Settings", [
            Shortcut("Search the settings", "⌘ F", words: "find"),
            Shortcut("The part above or below", "↑ or ↓"),
            Shortcut("Back to where you were", "Esc", words: "close leave escape"),
        ]),
    ]

    static let all = groups.flatMap(\.shortcuts)
}

/// Settings: every shortcut Lanes has.
struct KeyboardSettings: View {
    /// ⌘/ brought the person here: they can type what they're after straight away.
    let takesCursor: Bool
    @State private var query = ""
    @FocusState private var focused: Bool

    var body: some View {
        let groups = shown
        TextField("", text: $query).prompt("Find a shortcut", shown: query.isEmpty).focused($focused).quietField()
            .onChange(of: takesCursor, initial: true) { if takesCursor { focused = true } }
        if groups.isEmpty { Text("No shortcut for “\(query)”").font(.system(size: 13)).foregroundStyle(Theme.inkSecondary).lineLimit(2) }
        ForEach(groups, id: \.name) { group in
            PageSection(title: group.name) {
                RowGroup {
                    ForEach(Array(group.shortcuts.enumerated()), id: \.element.id) { n, shortcut in
                        if n > 0 { RowLine() }
                        HStack(spacing: 16) {
                            Text(shortcut.title).font(.system(size: 13)).foregroundStyle(Theme.ink).lineLimit(2)
                            Spacer(minLength: 0)
                            KeyCaps(keys: shortcut.keys)
                        }
                        .padding(.leading, 14).padding(.trailing, 10).padding(.vertical, 6).frame(minHeight: 36)
                        .accessibilityElement(children: .combine)
                        .modifier(Findable(title: shortcut.title))
                    }
                }
            }
        }
        if query.isEmpty {
            Text("Claude Code has more of its own in its terminal. Type ? there to see them.").font(.system(size: 12)).foregroundStyle(Theme.inkTertiary).lineLimit(2)
        }
    }

    private var shown: [(name: String, shortcuts: [Shortcut])] {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return Shortcut.groups }
        return Shortcut.groups.map { group in (group.name, group.shortcuts.filter { WordFinder.score(query, name: $0.title, words: $0.words) != nil }) }.filter { !$0.1.isEmpty }
    }
}

/// Keys, drawn as keys.
struct KeyCaps: View {
    let keys: String

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(keys.split(separator: " ").map(String.init).enumerated()), id: \.offset) { _, key in
                if key == "or" || key == "to" {
                    Text(key).font(.system(size: 11.5)).foregroundStyle(Theme.inkTertiary).padding(.horizontal, 4)
                } else {
                    Text(key).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Theme.ink)
                        .padding(.horizontal, key.count > 1 ? 6 : 0).frame(minWidth: 22, minHeight: 22)
                        .background(Theme.canvas, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
                }
            }
        }
        .fixedSize()
        .accessibilityElement().accessibilityLabel(spoken)
    }

    private var spoken: String {
        let names = ["⌘": "Command", "⌥": "Option", "⌃": "Control", "⇧": "Shift", "↑": "Up arrow", "↓": "Down arrow", ",": "Comma", "/": "Slash", "Esc": "Escape", "−": "Minus", "+": "Plus", "@": "At sign"]
        return keys.split(separator: " ").map { names[String($0)] ?? String($0) }.joined(separator: " ")
    }
}
