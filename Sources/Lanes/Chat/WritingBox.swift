import SwiftUI
import AppKit
import LanesCore

/// The writing box: one line until there's more to say, files as chips above the words, and lists
/// that come up for "/" and "@". What it sends, and the buttons in its corner, are up to its owner.
struct WritingBox<Buttons: View>: View {
    @Environment(AppModel.self) private var model
    @Binding var text: String
    @Binding var files: [URL]
    /// Comments on changed lines go with the message too.
    var commentsOf: ChatStore?
    var placeholder: String
    /// The session's folder, whose files "@" lists.
    var folder: URL?
    /// The account's own folder, for the commands and skills the person added.
    var configFolder: URL?
    var commands = CommandHint.all
    /// Other agents "@" can name here.
    var agents: [Maker] = []
    /// Lines it's tall before anything's typed.
    var minLines = 1
    var maxLines = 10
    /// Rows the lists show before they scroll: fewer where there's little room above.
    var suggestionRows = 8
    var focusRequests = 0
    var onMake: (NSTextView) -> Void = { _ in }
    /// Messages sent before, oldest first: the up arrow brings them back.
    var history: () -> [String] = { [] }
    /// A command chosen from the list with Return or a click.
    var onCommand: (CommandHint) -> Void
    var onSend: () -> Void
    var onEscape: () -> Void = {}
    /// Shift-Tab, where it means something.
    var onBacktab: (() -> Void)?
    @ViewBuilder var buttons: Buttons

    @State private var height = MessageField.oneLine
    @Environment(\.chatTextSize) private var textSize
    @State private var dropping = false
    @State private var suggestions = Suggestions()
    @State private var field = FieldHandle()
    @State private var own: [CommandHint] = []
    /// How many messages back the up arrow has gone, and what it brought.
    @State private var recalled: (steps: Int, text: String) = (0, "")

    /// The text view, for putting a chosen name into the text.
    final class FieldHandle { weak var view: NSTextView? }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            let comments = commentsOf.flatMap { $0.comments.isEmpty ? nil : $0 }
            if !files.isEmpty || comments != nil {
                VStack(alignment: .leading, spacing: 6) {
                    if let comments { CommentsChip(chat: comments) }
                    if !files.isEmpty { AttachmentChips(files: $files) }
                }
                .padding(.horizontal, 8).padding(.top, 8).padding(.bottom, 2)
            }
            HStack(alignment: .bottom, spacing: 8) {
                MessageField(text: $text, height: $height, placeholder: placeholder, maxLines: maxLines, focusRequests: focusRequests,
                             onMake: { field.view = $0; onMake($0) }, onKey: key,
                             onToken: { suggestions.update($0, commands: commands + own, agents: agents, folder: folder, home: model.paths.home) },
                             onSend: { suggestions.close(); onSend() }, onEscape: onEscape, onBacktab: onBacktab, onFiles: add, onDropping: { dropping = $0 })
                    .frame(height: max(height, MessageField.lineHeight(textSize) * CGFloat(minLines) + MessageField.inset * 2))
                    .padding(.leading, 8)
                buttons
            }
            .padding(6)
        }
        .background(Theme.bubble, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(dropping ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.clear), lineWidth: 1.5))
        // The whole box is somewhere to click to write.
        .contentShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .onTapGesture { field.view?.window?.makeFirstResponder(field.view) }
        .animation(.easeOut(duration: 0.14), value: height)
        .animation(.easeOut(duration: 0.12), value: files)
        // A line with no height along the box's top: the list stands on it.
        .overlay(alignment: .top) {
            Color.clear.frame(height: 0).overlay(alignment: .bottom) {
                if suggestions.isOpen {
                    SuggestionList(suggestions: suggestions, most: suggestionRows, choose: { choose($0, filling: false) })
                        .padding(.bottom, 8).transition(.opacity)
                }
            }
        }
        .animation(.easeOut(duration: 0.1), value: suggestions.isOpen)
        .onDrop(of: [.fileURL], isTargeted: $dropping) { providers in
            Self.load(providers, into: add)
            return true
        }
        .task(id: "\(configFolder?.path ?? "")|\(folder?.path ?? "")") {
            guard let configFolder, let folder else { return }
            let known = Set(CommandHint.all.map(\.name))
            own = await Task.detached { OwnCommand.list(configFolder: configFolder, project: folder) }.value
                .filter { !known.contains($0.name) }.map { CommandHint(name: $0.name, what: $0.what) }
        }
    }

    private func add(_ urls: [URL]) {
        for url in urls where !files.contains(url) { files.append(url) }
    }

    static func load(_ providers: [NSItemProvider], into add: @escaping @MainActor ([URL]) -> Void) {
        for provider in providers {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in if let url { Task { @MainActor in add([url]) } } }
        }
    }

    // MARK: Keys

    private func key(_ key: FieldKey) -> Bool {
        if suggestions.isOpen {
            switch key {
            case .up: suggestions.move(-1)
            case .down: suggestions.move(1)
            case .enter: if let item = suggestions.current { choose(item, filling: false) }
            case .tab: if let item = suggestions.current { choose(item, filling: true) }
            case .escape: suggestions.close()
            }
            return true
        }
        switch key {
        case .up: return recall(1)
        case .down: return recall(-1)
        default: return false
        }
    }

    /// Return runs a command, Tab writes its name out to add words to it. With words written already it's
    /// written out before them, never run without them. A file's name goes into the text.
    private func choose(_ item: Suggestions.Item, filling: Bool) {
        guard let token = suggestions.token, let view = field.view else { return }
        switch item {
        case .command(let hint):
            let after = (view.string as NSString).substring(from: min(NSMaxRange(token.range), (view.string as NSString).length))
            if filling || hint.needsWords || !after.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                view.insertText(hint.name + (after.first?.isWhitespace == true ? "" : " "), replacementRange: token.range)
                // On past the name, which closes the list: the next Return sends it all.
                if !after.isEmpty { view.setSelectedRange(NSRange(location: view.string.utf16.count, length: 0)) }
            } else {
                suggestions.close()
                view.insertText("", replacementRange: token.range)
                onCommand(hint)
            }
        case .file(let entry):
            // Tab on a folder goes on into it.
            let open = entry.isFolder && filling
            view.insertText(open ? "@" + entry.path : MessageFiles.mention(entry.path) + " ", replacementRange: token.range)
        case .agent(let maker):
            view.insertText("@\(maker.name.lowercased()) ", replacementRange: token.range)
        }
        view.window?.makeFirstResponder(view)
    }

    /// The up arrow in an empty box brings back the last message, then the one before it.
    private func recall(_ step: Int) -> Bool {
        let brought = recalled.steps > 0 && text == recalled.text
        guard (text.isEmpty && files.isEmpty && step > 0) || (brought && field.view?.selectedRange().location == (text as NSString).length) else { return false }
        let all = history()
        let steps = (brought ? recalled.steps : 0) + step
        guard steps <= all.count, steps >= 0 else { return true }
        let (paths, words) = steps == 0 ? ([], "") : MessageFiles.split(all[all.count - steps])
        text = words
        files = paths.filter { FileManager.default.fileExists(atPath: $0) }.map { URL(fileURLWithPath: $0) }
        recalled = (steps, words)
        return true
    }
}

/// A menu that looks like the quiet buttons beside it.
struct QuietMenu: ViewModifier {
    func body(content: Content) -> some View {
        content.menuStyle(.button).buttonStyle(ComposerButtonStyle()).menuIndicator(.hidden).fixedSize()
    }
}

/// The small controls under the writing box, beside replies and in panels: plain until pointed at.
struct ComposerButtonStyle: ButtonStyle {
    /// Switched on.
    var on = false
    func makeBody(configuration: Configuration) -> some View { Styled(configuration: configuration, on: on) }
    private struct Styled: View {
        let configuration: Configuration
        let on: Bool
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false
        var body: some View {
            configuration.label.font(.system(size: 12.5))
                .foregroundStyle(!isEnabled ? AnyShapeStyle(Theme.inkTertiary) : on || hovering || configuration.isPressed ? AnyShapeStyle(Theme.ink) : AnyShapeStyle(Theme.inkSecondary))
                .padding(.horizontal, 7).frame(minWidth: 26, minHeight: 26)
                .background(hovering && isEnabled ? AnyShapeStyle(Theme.hover) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .contentShape(Rectangle()).onHover { hovering = $0 }
        }
    }
}

/// The square button in the box's corner: clay to send, grey to stop or to open an empty conversation.
struct SendButtonStyle: ButtonStyle {
    let ready: Bool
    func makeBody(configuration: Configuration) -> some View { Styled(configuration: configuration, ready: ready) }
    private struct Styled: View {
        let configuration: Configuration
        let ready: Bool
        @Environment(\.lanesMatrix) private var matrix
        @State private var hovering = false
        var body: some View {
            configuration.label.foregroundStyle(ready ? AnyShapeStyle(matrix ? .black : .white) : AnyShapeStyle(Theme.ink))
                .frame(width: 28, height: 28)
                .background(ready ? AnyShapeStyle(Theme.accentFill) : hovering ? AnyShapeStyle(Theme.selected) : AnyShapeStyle(Theme.hover),
                            in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
                .modifier(ProjectRing(shown: ready))
                .opacity(configuration.isPressed ? 0.8 : ready && hovering ? 0.92 : 1)
                .contentShape(Rectangle()).onHover { hovering = $0 }
        }
    }
}
