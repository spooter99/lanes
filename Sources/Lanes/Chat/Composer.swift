import SwiftUI
import AppKit
import LanesCore

/// Writing to a conversation: the box, and a quiet row under it with what can be added, the model,
/// how hard it thinks, and how full the conversation is.
struct Composer: View {
    @Environment(AppModel.self) private var model
    @Bindable var chat: ChatStore
    let compact: Bool

    var body: some View {
        let id = chat.id
        let record = model.records.first { $0.id == id }
        let running = model.terminals[id]?.isRunning == true && model.showsClaude(id)
        let working = running && model.activity(of: id) == .working
        let account = (model.terminals[id]?.accountId ?? record?.accountId).flatMap(model.account)
        let folder = model.folder(of: id)
        // Nothing said yet: the greeting takes half the page and this the other, so the box is in the middle.
        let blank = chat.isEmpty && chat.loaded
        VStack(spacing: 4) {
            WritingBox(text: $chat.draft, files: $chat.files, commentsOf: chat, placeholder: placeholder(running: running, record: record),
                       folder: folder, configFolder: account?.folder.url(home: model.paths.home), commands: chat.isEmpty ? CommandHint.forNothingYet : CommandHint.all,
                       maxLines: compact ? 6 : 10, suggestionRows: compact ? 4 : 8, focusRequests: chat.focusRequests,
                       onMake: { chat.field = $0 }, history: { chat.sentMessages },
                       onCommand: { run($0.name) }, onSend: send, onEscape: { escape(working) },
                       onBacktab: running && chat.mode != nil ? { model.setMode(nil, of: id) } : nil) {
                HStack(spacing: 6) {
                    if working {
                        Button { model.interrupt(id) } label: { RoundedRectangle(cornerRadius: 2, style: .continuous).frame(width: 10, height: 10) }
                            .buttonStyle(SendButtonStyle(ready: false)).help("Stop (Escape)").accessibilityLabel("Stop Claude")
                    }
                    if canSend {
                        Button(action: send) { Image(systemName: "arrow.up").font(.system(size: 13, weight: .semibold)) }
                            .buttonStyle(SendButtonStyle(ready: true))
                            .help(working ? "Send now; Claude reads it at its next step" : "Send (Return). Shift-Return starts a new line.")
                            .accessibilityLabel("Send")
                            .transition(.opacity.combined(with: .scale(scale: 0.8)))
                    }
                }
                .animation(.easeOut(duration: 0.12), value: canSend)
                .animation(.easeOut(duration: 0.12), value: working)
            }
            // A new box for each conversation: its own cursor and undo.
            .id(id)
            HStack(spacing: 0) {
                AddMenu(files: $chat.files, text: $chat.draft, folder: folder, configFolder: account?.folder.url(home: model.paths.home), chat: chat) { chat.focusRequests += 1 }
                if running, let mode = chat.mode { ModeMenu(mode: mode, compact: compact) { model.setMode($0, of: id) } }
                Spacer(minLength: 0)
                if let report = model.reports[id] {
                    if let name = report.model { ModelMenu(name: name, settled: account.map { model.preferences.claude.with($0.claude).model != nil } ?? false) { model.sendCommand($0, to: id) }.disabled(!running || working) }
                    if !compact, let effort = report.effort { EffortMenu(level: effort) { model.sendCommand($0, to: id) }.disabled(!running || working) }
                }
                // Not an empty ring for a conversation that isn't running: it says nothing.
                if let account, model.reports[id]?.contextUsed != nil || (running && model.status(account.id).usage?.hasLimits == true) {
                    let used = model.reports[id]?.contextUsed
                    ContextRing(used: used, accountId: account.id, makeRoom: running && !working && (used ?? 0) >= 20 ? { run("/compact") } : nil, open: $chat.usageShown)
                }
            }
            .padding(.horizontal, 2)
            if blank, !compact { GreetingIdeas(chat: chat).transition(.opacity) }
        }
        .frame(maxHeight: blank ? .infinity : nil, alignment: .top)
    }

    private func placeholder(running: Bool, record: SessionRecord?) -> String {
        if let record, model.openElsewhere(record) { return "Open somewhere else now. Close it there to carry on here." }
        if chat.isEmpty { return compact ? "Ask for anything" : "Ask for anything, or type / for commands" }
        return running ? "Type / for commands" : compact ? "Reply to carry on" : "Reply to pick this up again"
    }

    private var canSend: Bool { chat.hasWritten || !chat.comments.isEmpty }

    /// Escape stops Claude; with nothing to stop, it closes what's open above the box.
    private func escape(_ working: Bool) {
        if working { model.interrupt(chat.id) } else if chat.sideShown { chat.sideShown = false } else if chat.finding != nil { chat.finding = nil } else { chat.openList = nil }
    }

    private func send() { model.sendWritten(chat.id) }

    /// Runs a command; one that can't run yet goes back in the box.
    private func run(_ command: String) { model.runWritten(command, in: chat.id) }
}

extension AppModel {
    /// Sends what's in a conversation's box, with its files and the comments on changed lines.
    func sendWritten(_ id: UUID) {
        let chat = chat(id)
        guard chat.hasWritten || !chat.comments.isEmpty else { return }
        // Open in another program: say so, and keep what's written.
        if let record = records.first(where: { $0.id == id }), openElsewhere(record) { requestResume(record); return }
        let words = chat.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if chat.files.isEmpty, Self.isCommand(words) { runWritten(words, in: id); return }
        let comments = chat.comments.isEmpty ? nil : LineComment.message(chat.comments, in: folder(of: id)?.path)
        let message = MessageFiles.join([words, comments ?? ""].filter { !$0.isEmpty }.joined(separator: "\n\n"), files: MessageFiles.paths(chat.files))
        // The first message takes the box from the middle of the page to its foot.
        withAnimation(chat.isEmpty ? .easeOut(duration: 0.2) : nil) {
            chat.draft = ""
            chat.files = []
            chat.comments = []
            sendMessage(message, to: id)
        }
    }

    /// Runs a command written in the box; one that can't run yet goes back in it.
    func runWritten(_ command: String, in id: UUID) {
        let chat = chat(id)
        chat.draft = ""
        if !sendCommand(command, to: id), chat.draft.isEmpty { chat.draft = command }
    }
}

/// The model. Its family is chosen here; the rest is on Claude Code's own screen.
private struct ModelMenu: View {
    let name: String
    /// Settings says which model new conversations begin with, so one chosen here is for this one.
    let settled: Bool
    let run: (String) -> Void

    var body: some View {
        Menu {
            ForEach(ClaudeFamily.all) { family in
                Toggle(isOn: Binding(get: { name.localizedCaseInsensitiveContains(family.name) }, set: { _ in run("/model \(family.id)") })) {
                    Text(family.name)
                    Text(family.what)
                }
            }
            Divider()
            Button("More models…") { run("/model") }
            Text(settled ? "New ones start as Settings says" : "New sessions start with it too")
        } label: { Text(name).lineLimit(1) }
        .modifier(QuietMenu()).help("The model. Choose another.").accessibilityLabel("Model: \(name)")
    }
}

extension PermissionMode {
    var title: String {
        switch self {
        case .manual: "Ask first"
        case .acceptEdits: "Accept edits"
        case .plan: "Plan"
        case .auto: "Auto"
        case .bypass: "Never ask"
        case .dontAsk: "Only what's allowed"
        }
    }

    var what: String {
        switch self {
        case .manual: "Claude asks before it changes files or runs commands"
        case .acceptEdits: "Changes files without asking, asks before commands"
        case .plan: "Looks around and writes a plan; changes nothing"
        case .auto: "Goes ahead by itself, with checks on what's risky"
        case .bypass: "Does everything without asking"
        case .dontAsk: "Does what your settings allow, and nothing else"
        }
    }

    var symbol: String {
        switch self {
        case .manual: "hand.raised"
        case .acceptEdits: "pencil"
        case .plan: "list.bullet.clipboard"
        case .auto: "bolt"
        case .bypass: "exclamationmark.shield"
        case .dontAsk: "lock"
        }
    }
}

/// How freely Claude acts: Claude Code's own modes, the ones Shift-Tab steps through.
private struct ModeMenu: View {
    let mode: PermissionMode
    let compact: Bool
    let choose: (PermissionMode) -> Void

    var body: some View {
        Menu {
            ForEach([PermissionMode.manual, .acceptEdits, .plan, .auto] + ([.bypass, .dontAsk].contains(mode) ? [mode] : []), id: \.self) { one in
                Toggle(isOn: Binding(get: { one == mode }, set: { _ in choose(one) })) {
                    Text(one.title)
                    Text(one.what)
                }
            }
        } label: {
            let label = HStack(spacing: 5) {
                Image(systemName: mode.symbol).font(.system(size: 11))
                if !compact { Text(mode.title).lineLimit(1) }
            }
            // Otherwise in the same quiet ink as the model.
            if mode == .bypass { label.foregroundStyle(Theme.caution) } else { label }
        }
        .modifier(QuietMenu()).help("\(mode.title): \(mode.what). Shift-Tab changes it.").accessibilityLabel("Mode: \(mode.title)")
    }
}

/// How hard Claude thinks before it answers.
private struct EffortMenu: View {
    let level: String
    let run: (String) -> Void
    private static let levels = [("low", "Low", "Quick answers"), ("medium", "Medium", "Day-to-day work"), ("high", "High", "When the details matter"),
                                 ("xhigh", "Extra high", "Thinks longer, uses more"), ("max", "Max", "Hard problems, this session only")]

    var body: some View {
        let name = Self.levels.first { $0.0 == level }?.1 ?? level.capitalized
        Menu {
            ForEach(Self.levels, id: \.0) { key, title, what in
                Toggle(isOn: Binding(get: { key == level }, set: { _ in run("/effort \(key)") })) {
                    Text(title)
                    Text(what)
                }
            }
            Divider()
            Button("More…") { run("/effort") }
        } label: { Text(name).lineLimit(1) }
        .modifier(QuietMenu()).help("How hard Claude thinks. More takes longer and uses more.").accessibilityLabel("Effort: \(name)")
    }
}

/// Files dropped anywhere on a conversation go with the next message.
struct TakesDrops: ViewModifier {
    @Bindable var chat: ChatStore
    @State private var over = false

    func body(content: Content) -> some View {
        content
            .onDrop(of: [.fileURL], isTargeted: $over) { providers in
                WritingBox<EmptyView>.load(providers) { urls in
                    for url in urls where !chat.files.contains(url) { chat.files.append(url) }
                    chat.focusRequests += 1
                }
                return true
            }
            .overlay {
                if over {
                    ZStack {
                        RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).fill(Theme.canvas.opacity(0.86))
                        RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(Theme.accent, lineWidth: 1.5)
                        Text("Drop to add to your message").font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.ink)
                    }
                    .padding(8).allowsHitTesting(false).transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.12), value: over)
    }
}

private extension ChatStore {
    /// What the person has said here, oldest first, for the up arrow in an empty box.
    var sentMessages: [String] {
        let read = entries.compactMap { entry -> String? in
            if case .message(let item) = entry, case .user(let text, _) = item.body, !text.isEmpty { return text } else { return nil }
        }
        return read + pending.map(\.text)
    }
}
