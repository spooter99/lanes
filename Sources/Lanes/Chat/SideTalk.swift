import SwiftUI
import AppKit
import LanesCore

/// A question asked on the side, and its answer. Neither is part of the conversation.
struct SideExchange: Identifiable, Equatable {
    enum State: Equatable {
        case asking
        case answered(String)
        /// Too long to read off the screen, or not found there: Claude Code's own screen has it.
        case onScreen
        /// It ended before there was an answer.
        case lost
    }
    let id = UUID()
    let question: String
    var state = State.asking
}

extension AppModel {
    /// Asks with Claude Code's `/btw`, which answers over its prompt while the work goes on. The answer
    /// is read off that screen, which then closes. Without a question, the box to write one opens.
    func askOnTheSide(_ words: String, in id: UUID) {
        let chat = chat(id), question = words.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        chat.sideShown = true
        guard !question.isEmpty else { chat.sideRequests += 1; return }
        guard !chat.side.contains(where: { $0.state == .asking }) else { chat.sideDraft = question; return }
        let exchange = SideExchange(question: question)
        chat.side.append(exchange)
        chat.sideDraft = ""
        let command = "/btw " + question
        sendWhenReady(command, to: id)
        Task { await waitForAnswer(to: exchange, command: command, in: id) }
    }

    private func waitForAnswer(to exchange: SideExchange, command: String, in id: UUID) async {
        guard let chat = chats[id] else { return }
        defer {
            chat.keysTaken = false
            flushOutbox(id)
        }
        func finish(_ state: SideExchange.State) {
            if let index = chat.side.firstIndex(where: { $0.id == exchange.id }) { chat.side[index].state = state }
        }
        func lookYourself() {
            finish(.onScreen)
            chat.open(screen: "/btw", about: exchange.question)
            closeWhenDone(id)
        }
        var looks = 0, last: SideAnswer?, came = false, looking = false
        // Three looks a second, up to two minutes from when it was asked.
        while looks < 360 {
            try? await Task.sleep(nanoseconds: 330_000_000)
            guard chats[id] === chat, !isQuitting else { return }
            // Handed back, because the conversation couldn't be picked up: the window says why.
            if chat.draft.contains(command) {
                chat.draft = chat.draft.replacingOccurrences(of: command, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
                chat.side.removeAll { $0.id == exchange.id }
                chat.sideDraft = exchange.question
                return
            }
            if chat.outbox.contains(command) || chat.inPrompt?.text == command { continue }
            guard terminals[id]?.isRunning == true, !isShellAfterClaude(id) else { finish(.lost); return }
            // They looked at Claude Code's screen, and are done with it.
            if looking, !chat.terminalShown { return }
            looks += 1
            chat.keysTaken = true
            let rows = screen(id).map(\.text), now = SideAnswer.read(rows, question: exchange.question)
            if now != nil { came = true }
            switch now {
            case .answer(let text) where now == last:
                finish(.answered(text))
                if looking { chat.terminalShown = false }
                await closeSideScreen(id)
                return
            case .scrolls: lookYourself(); return
            // Not where it's expected to be, a few seconds on (longer when the question is there): the
            // person looks for themselves. If the answer can be read after all, it still comes here.
            case nil where !came && !looking && looks > (rows.contains { $0.contains("/btw") } ? 40 : 12) && !activity(of: id).needsYou:
                looking = true
                lookYourself()
            // Closed in the terminal by hand.
            case nil where came && !activity(of: id).needsYou: finish(.lost); return
            default: break
            }
            last = now
        }
        lookYourself()
    }

    /// Claude Code's own screen with the answers. A bare `/btw` brings the last one back.
    func showSideScreen(_ id: UUID, about question: String) {
        if !SideAnswer.isOpen(screen(id).map(\.text)), canType(id) { type("/btw", into: id, pasted: false) }
        chat(id).open(screen: "/btw", about: question)
        closeWhenDone(id)
    }

    /// Escape, only while an answer on the side is what it would close. What was waiting goes on then.
    private func closeSideScreen(_ id: UUID) async {
        for _ in 0..<3 {
            guard SideAnswer.isOpen(screen(id).map(\.text)), !activity(of: id).needsYou else { break }
            terminals[id]?.terminal.send(txt: "\u{1b}")
            try? await Task.sleep(nanoseconds: 300_000_000)
        }
    }
}

/// ⌘; or `/btw`: something asked without getting in the way of the work. The questions and answers
/// stay here for as long as Lanes is open.
struct SideTalkCard: View {
    @Environment(AppModel.self) private var model
    @Bindable var chat: ChatStore
    let compact: Bool
    @FocusState private var focused: Bool
    @State private var height: CGFloat = 0

    var body: some View {
        let asking = chat.side.contains { $0.state == .asking }
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("On the side").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.ink)
                if !compact { Text("Not added to the conversation").font(.system(size: 12)).foregroundStyle(Theme.inkTertiary).lineLimit(1) }
                Spacer(minLength: 8)
                if !chat.side.isEmpty, !asking {
                    Button("Clear") { chat.side = []; focused = true }.buttonStyle(PaneButtonStyle()).help("Take these questions off this card")
                }
                Button(action: close) { Image(systemName: "xmark") }
                    .buttonStyle(PaneButtonStyle()).help("Close (Escape)").accessibilityLabel("Close")
            }
            .padding(.leading, 14).padding(.trailing, 6).frame(height: 36)
            if !chat.side.isEmpty {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            ForEach(chat.side) { SideRow(exchange: $0, chat: chat).id($0.id) }
                        }
                        .padding(.horizontal, 14).padding(.top, 2).padding(.bottom, 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
                    }
                    .frame(height: min(max(height, 40), compact ? 180 : 280))
                    // The newest question from its top, once its answer has its height.
                    .onChange(of: chat.side.last, initial: true) { _, last in
                        guard let last else { return }
                        DispatchQueue.main.async { proxy.scrollTo(last.id, anchor: .top) }
                    }
                }
            }
            HStack(alignment: .bottom, spacing: 8) {
                TextField("", text: $chat.sideDraft, axis: .vertical).textFieldStyle(.plain).lineLimit(1...4)
                    .font(.system(size: 13.5)).foregroundStyle(Theme.ink).focused($focused)
                    .prompt(chat.side.isEmpty ? "Ask about what Claude knows already" : "Ask something else", shown: chat.sideDraft.isEmpty)
                    .onSubmit(ask)
                    .onKeyPress(.escape) { close(); return .handled }
                    .padding(.vertical, 5)
                Button(action: ask) { Image(systemName: "arrow.up").font(.system(size: 12, weight: .semibold)) }
                    .buttonStyle(SendButtonStyle(ready: canAsk)).disabled(!canAsk)
                    .help(asking ? "Claude is still answering the last one" : "Ask (Return)").accessibilityLabel("Ask")
            }
            .padding(.leading, 12).padding(.trailing, 5).padding(.vertical, 4)
            .background(Theme.bubble, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding(.horizontal, 8).padding(.bottom, 8)
        }
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
        .onAppear { focused = true }
        .onChange(of: chat.sideRequests) { focused = true }
        .accessibilityElement(children: .contain).accessibilityLabel("On the side")
    }

    private var canAsk: Bool { !chat.sideDraft.allSatisfy(\.isWhitespace) && !chat.side.contains { $0.state == .asking } }
    private func ask() { if canAsk { model.askOnTheSide(chat.sideDraft, in: chat.id); focused = true } }

    private func close() {
        chat.sideShown = false
        chat.focusRequests += 1
    }
}

private struct SideRow: View {
    @Environment(AppModel.self) private var model
    let exchange: SideExchange
    let chat: ChatStore
    @State private var hovering = false

    var body: some View {
        let rtl = TextDirection.isRightToLeft(exchange.question)
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(Redaction.text(exchange.question)).font(.system(size: 13, weight: .medium)).lineSpacing(3).foregroundStyle(Theme.ink).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
                if case .answered(let answer) = exchange.state { CopyIcon(text: answer, what: "Copy this answer").opacity(hovering ? 1 : 0) }
            }
            switch exchange.state {
            case .asking:
                HStack(spacing: 8) {
                    Spinner(size: 11, quiet: true)
                    Text("Answering").font(.system(size: 13)).foregroundStyle(Theme.inkTertiary)
                }
                .frame(height: 20)
            case .answered(let answer): MarkdownView(text: answer, size: 13.5).equatable()
            case .onScreen:
                HStack(spacing: 8) {
                    Text("The answer is on Claude Code's own screen.").font(.system(size: 13)).foregroundStyle(Theme.inkTertiary)
                    if !chat.terminalShown { Button("Show it") { model.showSideScreen(chat.id, about: exchange.question) }.buttonStyle(QuietLinkStyle()) }
                }
            case .lost: Text("Claude Code closed before it answered.").font(.system(size: 13)).foregroundStyle(Theme.inkTertiary)
            }
        }
        .onHover { hovering = $0 }
    }
}
