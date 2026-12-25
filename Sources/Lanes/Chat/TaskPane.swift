import SwiftUI
import AppKit
import LanesCore

/// Something in the background, beside the chat: a command's output as it comes, or what a helper is doing.
struct TaskPane: View {
    @Environment(AppModel.self) private var model
    let id: String
    let content: PanelContent
    let chat: ChatStore
    let shown: Bool

    var body: some View {
        let live = model.terminals[chat.id]?.isRunning == true && model.showsClaude(chat.id)
        let since = live ? model.startedAt(chat.id) : nil
        VStack(spacing: 0) {
            if let task = chat.tasks.first(where: { $0.id == id }) {
                PaneBar(chat: chat, content: content) {
                    TaskMark(task: task, since: since)
                    TaskTime(task: task, since: since).font(.system(size: 12)).foregroundStyle(Theme.inkTertiary)
                } actions: {
                    if let site = chat.sites[task.id], task.isRunning(since: since) {
                        Button("Preview") { chat.panel = .site(site) }.buttonStyle(QuietButtonStyle(compact: true)).help("Open \(LocalSite.name(site)) here")
                    }
                    if task.isRunning(since: since) {
                        Button("Stop…") { model.sendCommand("/tasks", to: chat.id) }
                            .buttonStyle(QuietButtonStyle(compact: true)).help("Opens Claude Code's own list, where you can stop it")
                    }
                }
                switch task.kind {
                case .command, .watch: CommandOutput(task: task, shown: shown)
                case .helper:
                    if let file = chat.helperFile(task.id) { HelperConversation(file: file, answer: task.answer, main: chat, shown: shown) }
                case .workflow: WorkflowPane(task: task, state: AgentStep.state(ToolCall(kind: .workflow, title: "", detail: ""), task, since: since), chat: chat)
                }
            } else {
                PaneBar(chat: chat, content: content) { EmptyView() } actions: { EmptyView() }
                PaneMessage(title: "It isn't here any more", detail: "This went on in an earlier part of the conversation.") { EmptyView() }
            }
        }
    }
}

/// One helper's conversation in a panel of its own.
struct HelperPane: View {
    let file: String
    let content: PanelContent
    let chat: ChatStore
    let shown: Bool

    var body: some View {
        VStack(spacing: 0) {
            PaneBar(chat: chat, content: content) { EmptyView() } actions: { EmptyView() }
            HelperConversation(file: file, answer: nil, main: chat, shown: shown)
        }
    }
}

/// The end of a command's output, following as it grows.
private struct CommandOutput: View {
    let task: SideTask
    let shown: Bool
    @State private var text = ""
    @State private var missing = false
    private static let most: UInt64 = 120_000

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !task.detail.isEmpty {
                Text(Redaction.text(task.detail)).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.inkSecondary)
                    .textSelection(.enabled).lineLimit(4).truncationMode(.tail)
                    .padding(.horizontal, 14).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)
                Rectangle().fill(Theme.line).frame(height: 1)
            }
            if text.isEmpty {
                Text(missing ? "Its output isn't kept any more." : task.state == .running ? "Nothing printed yet" : "It printed nothing")
                    .font(.system(size: 13)).foregroundStyle(Theme.inkTertiary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                OutputText(text: Redaction.text(text))
            }
        }
        .task(id: "\(task.output ?? "")\(shown)") {
            guard shown else { return }
            var seen: (Int64, Int)?
            while !Task.isCancelled {
                if let path = task.output, NSApp.occlusionState.contains(.visible) {
                    var info = stat()
                    if stat(path, &info) == 0 {
                        missing = false
                        let now = (Int64(info.st_size), info.st_mtimespec.tv_nsec &+ info.st_mtimespec.tv_sec)
                        if seen == nil || seen! != now {
                            seen = now
                            text = await Task.detached { Self.end(of: path) }.value
                        }
                    } else { missing = true }
                } else if task.output == nil { missing = true }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
    }

    nonisolated private static func end(of path: String) -> String {
        guard let handle = FileHandle(forReadingAtPath: path), let size = try? handle.seekToEnd() else { return "" }
        defer { try? handle.close() }
        try? handle.seek(toOffset: size > most ? size - most : 0)
        var text = String(decoding: (try? handle.readToEnd()) ?? Data(), as: UTF8.self)
        if size > most, let line = text.firstIndex(where: \.isNewline) { text = "…" + text[line...] }
        // A progress line that rewrites itself shows as it last was.
        return ChatTranscript.plain(text).replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
            .map { $0.contains("\r") ? String($0.split(separator: "\r").last ?? "") : $0 }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Output as the Mac's own text: only what's in view is drawn, however much there is. It stays at the
/// end as more comes, and holds still while you've gone up to read or have some of it selected.
private struct OutputText: NSViewRepresentable {
    let text: String

    func makeNSView(context: Context) -> OutputView { OutputView() }

    func updateNSView(_ view: OutputView, context: Context) {
        view.show(text, ink: NSColor(Theme.ink.resolve(in: context.environment)).withAlphaComponent(0.88))
    }

    final class OutputView: NSScrollView {
        private let page = NSTextView(usingTextLayoutManager: false)
        private var shown = "", waiting: String?
        private var ink = NSColor.labelColor
        private var atEnd = true

        override init(frame: NSRect) {
            super.init(frame: frame)
            page.isEditable = false
            page.isRichText = false
            page.drawsBackground = false
            page.usesFindBar = true
            page.textContainerInset = NSSize(width: 0, height: 12)
            page.textContainer?.lineFragmentPadding = 14
            page.textContainer?.widthTracksTextView = true
            page.isVerticallyResizable = true
            page.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
            page.autoresizingMask = [.width]
            page.setAccessibilityLabel("Output")
            documentView = page
            drawsBackground = false
            hasVerticalScroller = true
            autohidesScrollers = true
            contentView.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(moved), name: NSView.boundsDidChangeNotification, object: contentView)
        }

        required init?(coder: NSCoder) { fatalError("not used") }

        func show(_ text: String, ink: NSColor) {
            let recoloured = ink != self.ink
            self.ink = ink
            guard text != shown || recoloured else { waiting = nil; return }
            guard atEnd && page.selectedRange().length == 0 || recoloured || shown.isEmpty else { waiting = text; return }
            set(text)
        }

        private func set(_ text: String) {
            waiting = nil
            let style = NSMutableParagraphStyle()
            style.lineSpacing = 3
            let look: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular), .foregroundColor: ink, .paragraphStyle: style]
            // Usually there's only more of it.
            if !shown.isEmpty, text.utf8.count > shown.utf8.count, text.utf8.starts(with: shown.utf8) {
                page.textStorage?.append(NSAttributedString(string: String(text[text.utf8.index(text.startIndex, offsetBy: shown.utf8.count)...]), attributes: look))
            } else {
                page.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: look))
            }
            shown = text
            if atEnd { toEnd() }
        }

        private func toEnd() {
            if let layout = page.layoutManager, let container = page.textContainer { layout.ensureLayout(for: container) }
            page.sizeToFit()
            contentView.scroll(to: NSPoint(x: 0, y: max(0, page.frame.height - contentView.bounds.height)))
            reflectScrolledClipView(contentView)
        }

        /// Still at the end in its new size. Never during the layout itself: moving there asks for another.
        override func setFrameSize(_ size: NSSize) {
            let follows = atEnd, changed = size != frame.size
            super.setFrameSize(size)
            guard follows, changed, !shown.isEmpty else { return }
            atEnd = true
            DispatchQueue.main.async { [weak self] in if let self, follows { toEnd() } }
        }

        /// Back at the end: what came meanwhile shows.
        override func scrollWheel(with event: NSEvent) {
            super.scrollWheel(with: event)
            if atEnd, let waiting, page.selectedRange().length == 0 { set(waiting) }
        }

        @objc private func moved() { atEnd = page.frame.height - contentView.bounds.maxY < 24 }
    }
}

/// What a helper was asked, did and answered, read as the chat reads the main conversation.
struct HelperConversation: View {
    @Environment(AppModel.self) private var model
    let file: String
    /// Its answer, for when its own file is gone.
    let answer: String?
    let main: ChatStore
    let shown: Bool
    @State private var store = ChatStore(id: UUID(), ofHelper: true)

    var body: some View {
        let folder = model.folder(of: main.id)?.path
        let rows = ChatRow.rows(store.entries.suffix(store.shown), working: false)
        // Its steps are what it's opened for.
        let detail: Preferences.ChatDetail = model.preferences.chatDetail == .verbose ? .verbose : .normal
        Group {
            if rows.isEmpty, let answer {
                ScrollView { MarkdownView(text: answer).equatable().padding(18) }
            } else if rows.isEmpty {
                Text(store.loaded ? "Starting…" : "").font(.system(size: 13)).foregroundStyle(Theme.inkTertiary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    PageStack(count: rows.count) {
                        if store.entries.count > store.shown {
                            Button("Show earlier steps") { store.shown += ChatStore.page }.buttonStyle(QuietLinkStyle()).frame(maxWidth: .infinity).padding(.bottom, 16)
                        }
                        ForEach(rows) { row in EntryRow(row: row, chat: store, folder: folder, newest: false, detail: detail, isHelpers: true).equatable().modifier(Arrives(id: row.id, chat: store)) }
                    }
                    .padding(18)
                }
                .defaultScrollAnchor(.bottom)
            }
        }
        .environment(\.proseFolder, folder)
        // What's opened from here opens as a tab beside this one.
        .onChange(of: store.panel) { _, opened in
            guard let opened else { return }
            store.panel = nil
            main.panel = opened
        }
        .task(id: "\(file)\(shown)") {
            guard shown else { return }
            await store.follow({ FileManager.default.fileExists(atPath: file) ? URL(fileURLWithPath: file) : nil },
                               visible: { NSApp.occlusionState.contains(.visible) }, opensArtifacts: { false })
        }
    }
}

/// A workflow beside the chat: how far it is, every agent in it, and what it came to.
private struct WorkflowPane: View {
    let task: SideTask
    let state: AgentMark.State
    let chat: ChatStore

    var body: some View {
        let progress = chat.workflows[task.id] ?? WorkflowProgress()
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(Redaction.text(task.title)).font(.system(size: 13)).foregroundStyle(Theme.inkSecondary).lineSpacing(2)
                    if state == .running { WorkflowBar(progress: progress) }
                }
                .padding(.horizontal, 8)
                WorkflowParts(progress: progress, state: state, chat: chat)
                if let answer = progress.result ?? task.answer { MarkdownView(text: String(answer.prefix(40_000))).equatable().padding(.horizontal, 8) }
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear { chat.want(workflow: task.id) }
    }
}
