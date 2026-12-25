import SwiftUI
import AppKit
import LanesCore

extension AppModel {
    /// Claude Code's own `/rewind`: it lists the messages, and asks what to bring back. Lanes only says which one to choose.
    func goBack(to words: String, message: String? = nil, in id: UUID) {
        chat(id).goingBackTo = message
        sendCommand("/rewind", to: id, about: Self.choose(words))
    }

    /// A copy of the conversation, on its way back to one of its messages.
    func branchOff(_ id: UUID, from words: String) {
        guard let made = branchOff(id) else { return }
        goBack(to: words, in: made.id)
    }

    private static func choose(_ words: String) -> String {
        let line = words.split(whereSeparator: \.isNewline).first.map(String.init) ?? "that message"
        return "Choose “\(line.count > 60 ? line.prefix(58).trimmingCharacters(in: .whitespaces) + "…" : line)”, then what to bring back."
    }

    /// Something to know that soon isn't true any more: it goes by itself.
    func passingNote(_ words: String) {
        banner = words
        Task {
            try? await Task.sleep(for: .seconds(6))
            if banner == words { banner = nil }
        }
    }

    /// Takes back a message Claude hasn't read. Lanes may still have it; otherwise Claude Code hands
    /// over everything that waits when the up arrow is pressed in its empty prompt, as it says itself.
    func takeBack(_ message: ChatStore.Pending, in id: UUID) {
        let chat = chat(id)
        if let index = chat.outbox.firstIndex(where: { message.isIn([$0]) }) {
            let text = chat.outbox.remove(at: index)
            chat.drop(message)
            chat.takeBack(text)
            chat.focusRequests += 1
            return
        }
        guard activity(of: id) == .working, chat.inPrompt == nil, typedInPrompt(id) == "", let terminal = terminals[id]?.terminal else {
            passingNote("Claude has that message already.")
            return
        }
        let waiting = chat.pending
        Task {
            terminal.send(txt: terminal.terminalInputStateSnapshot()?.applicationCursor == true ? "\u{1b}OA" : "\u{1b}[A")
            var typed = ""
            for _ in 0..<20 where typed.isEmpty {
                try? await Task.sleep(nanoseconds: 60_000_000)
                typed = typedInPrompt(id) ?? ""
            }
            guard !typed.isEmpty else { passingNote("Claude has that message already."); return }
            func key(_ text: String) -> String { String(text.filter { !$0.isWhitespace }.prefix(40)) }
            let all = typed.filter { !$0.isWhitespace }
            // Without anything waiting, the same key brings up the last thing said: then Claude has read it.
            let back = waiting.filter { message in all.contains(key(message.text)) && chat.pending.contains { $0.id == message.id } }
            await clearPrompt(id)
            guard !back.isEmpty else { passingNote("Claude has that message already."); return }
            for message in back { chat.drop(message) }
            flushOutbox(id)
            chat.takeBack(back.map(\.text).joined(separator: "\n\n"))
            chat.focusRequests += 1
        }
    }
}

extension ChatStore {
    /// Puts something said before back in the box, files and pictures too, to change it and send it again.
    func write(again text: String, images: [Data], id: String) {
        let sent = AttachedFiles(text)
        let there = sent.files.filter { FileManager.default.fileExists(atPath: $0) }.map { URL(fileURLWithPath: $0) }
        let pictures = images.indices.compactMap { MessagePicture.file(images[$0], name: "\(id)-\($0)") }
        takeBack(sent.words)
        for file in there + pictures where !files.contains(file) { files.append(file) }
        focusRequests += 1
    }

    func write(again item: ChatItem) {
        if case .user(let text, let images) = item.body { write(again: text, images: images, id: item.id) }
    }
}

/// Under the person's own message, while the pointer is on it: when it was, and what can be done with it.
struct MessageFoot: View {
    @Environment(AppModel.self) private var model
    let id: String
    let text: String
    let images: [Data]
    let date: Date?
    let chat: ChatStore
    static let height: CGFloat = 22

    var body: some View {
        let words = AttachedFiles(text).words
        let working = model.activity(of: chat.id) == .working
        HStack(spacing: 2) {
            if let date {
                Text(ConversationDate.label(for: date)).font(.system(size: 11.5)).monospacedDigit().foregroundStyle(Theme.inkTertiary).padding(.trailing, 4)
                    .help(ConversationDate.full(for: date))
            }
            if !words.isEmpty { CopyIcon(text: words, what: "Copy your message") }
            Button { chat.write(again: text, images: images, id: id) } label: { Image(systemName: "pencil") }
                .help("Put it back in the box, to change it and send it again").accessibilityLabel("Edit")
            Button { model.goBack(to: words, message: id, in: chat.id) } label: { Image(systemName: "arrow.uturn.backward") }.disabled(working)
                .help(working ? "Stop Claude first to go back" : "Go back to here: the conversation, the files, or both").accessibilityLabel("Go back to here")
            Button { model.branchOff(chat.id, from: words) } label: { Image(systemName: "arrow.triangle.branch") }
                .help("Carry on from here in a new conversation. This one stays as it is.").accessibilityLabel("Branch off from here")
        }
        .buttonStyle(RowIconStyle())
        .frame(height: Self.height)
    }
}

/// The same on a right click.
struct MessageMenu: View {
    @Environment(AppModel.self) private var model
    let id: String
    let text: String
    let images: [Data]
    let chat: ChatStore

    var body: some View {
        let words = AttachedFiles(text).words
        Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(words, forType: .string) }.disabled(words.isEmpty)
        Button("Edit") { chat.write(again: text, images: images, id: id) }
        Divider()
        Button("Go Back to Here…") { model.goBack(to: words, message: id, in: chat.id) }.disabled(model.activity(of: chat.id) == .working)
        Button("Branch Off from Here…") { model.branchOff(chat.id, from: words) }
    }
}

/// Under a message Claude hasn't read: why, and the way to take it back.
struct WaitingFoot: View {
    @Environment(AppModel.self) private var model
    let message: ChatStore.Pending
    let chat: ChatStore

    var body: some View {
        let activity = model.activity(of: chat.id), held = message.isIn(chat.outbox)
        HStack(spacing: 8) {
            if held || activity == .working {
                Text(!held ? "Claude reads it at its next step" : activity.needsYou ? "Goes after your answer" : "Goes once Claude Code is ready")
                    .font(.system(size: 11.5)).foregroundStyle(Theme.inkTertiary)
                Button("Take back") { model.takeBack(message, in: chat.id) }.buttonStyle(QuietLinkStyle())
                    .help(!held && chat.pending.count > 1 ? "Put every message that waits back in the box" : "Put it back in the box")
            }
        }
        .frame(height: MessageFoot.height)
    }
}

/// Over Claude Code's own screen: what to do there.
struct ScreenHint: View {
    let words: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.turn.right.down").font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.inkTertiary)
            Text(Redaction.text(words)).font(.system(size: 13)).foregroundStyle(Theme.inkSecondary).lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12)
        .accessibilityElement(children: .combine)
    }
}
