import SwiftUI
import AppKit
import WebKit
import LanesCore

/// What another maker's agent waits for the person to decide, with the program's own answers as buttons.
/// The number keys pick one, Return the first, Escape says no.
struct MakerQuestionCard: View {
    @Environment(AppModel.self) private var model
    let chat: ChatStore
    let maker: Maker
    let asked: MakerQuestion
    /// How many more wait after this one.
    let more: Int
    /// For questions in words: the page it's on, and the answers so far.
    @State private var page = 0
    @State private var picked: [String: Set<String>] = [:]
    @State private var written: [String: String] = [:]
    @State private var shown = Date()

    var body: some View {
        // In a small pane what it's about scrolls, and the answers stay in view; in a tiny one all of it scrolls.
        ViewThatFits(in: .vertical) {
            VStack(alignment: .leading, spacing: 10) { about(); choices }
            VStack(alignment: .leading, spacing: 10) {
                FadingScroll { VStack(alignment: .leading, spacing: 10) { about(whole: true) }.frame(maxWidth: .infinity, alignment: .leading) }.frame(minHeight: 72, idealHeight: 72)
                choices
            }
            FadingScroll { VStack(alignment: .leading, spacing: 10) { about(whole: true); choices } }
        }
        .padding(.horizontal, 14).padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
        .background(AnswerKeys { press($0) })
        // The same question can come once more, saying what's missing.
        .onChange(of: asked) { shown = Date() }
        .accessibilityElement(children: .contain).accessibilityLabel("\(maker.name) asks: \(asked.title)")
    }

    @ViewBuilder private var choices: some View {
        if asked.parts.isEmpty { answers(asked.options) { model.answer(asked, .option($0.id), in: chat.id) } } else { parts }
    }

    /// What's asked, why, and what exactly: the command, or the lines that would change. `whole`: it's in something that scrolls already.
    @ViewBuilder private func about(whole: Bool = false) -> some View {
        Group {
            HStack(spacing: 8) {
                MakerMark(maker: maker, size: 14)
                Text(Redaction.text(TextSafety.shown(asked.title))).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(2)
                Spacer(minLength: 8)
                if more > 0 { Text(more == 1 ? "1 more after this" : "\(more) more after this").font(.system(size: 11.5)).foregroundStyle(Theme.inkTertiary) }
            }
            // Where only the first of it is in view, that's the command or the change itself.
            if !whole { why }
            if let detail = asked.detail, !detail.isEmpty { code(model.naming(detail, in: chat.id), whole: whole) }
            if !asked.changes.isEmpty {
                if whole { changes } else { FadingScroll { changes }.frame(maxHeight: 260).fixedSize(horizontal: false, vertical: true) }
            }
            if whole { why }
            if let folder = asked.folder, folder != model.folder(of: chat.id)?.path { Text("In \(model.paths.displayPath(URL(fileURLWithPath: folder)))").font(.system(size: 12)).foregroundStyle(Theme.inkTertiary).lineLimit(1).truncationMode(.middle) }
        }
    }

    @ViewBuilder private var why: some View {
        if let reason = asked.reason, !reason.isEmpty { Text(Redaction.text(TextSafety.shown(reason))).font(.system(size: 13)).foregroundStyle(Theme.inkSecondary).lineLimit(5).textSelection(.enabled) }
    }

    private var changes: some View {
        VStack(alignment: .leading, spacing: 8) { ForEach(asked.changes, id: \.path) { change in
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(ShortPath.short(change.path, in: model.folder(of: chat.id)?.path)).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
                    LineCounts(added: change.added, removed: change.removed)
                }
                DiffView(change: change, limit: 14)
                if change.lines.count >= 2_000 { Text("Only its first 2,000 lines are here.").font(.system(size: 11.5)).foregroundStyle(Theme.inkTertiary) }
            }
        } }
    }

    /// All of what it's about, in lines that fit: the end of a long command never sits out of sight without a sign of it.
    private func code(_ text: String, whole: Bool) -> some View {
        let words = TextSafety.shown(text), lines = words.split(separator: "\n", omittingEmptySubsequences: false).count, isLong = lines > 9 || words.count > 700
        let block = Text(Redaction.text(words)).font(.system(size: 12.5, design: .monospaced)).foregroundStyle(Theme.ink).textSelection(.enabled).multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 9)
        return VStack(alignment: .leading, spacing: 5) {
            Group { if whole { block } else { ScrollView { block }.frame(maxHeight: 170).fixedSize(horizontal: false, vertical: true) } }
                .background(Theme.sunken, in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
            if isLong { Text(lines > 9 ? "\(lines) lines. Scroll to see all of it." : "It's a long one. Scroll to see all of it.").font(.system(size: 11.5)).foregroundStyle(Theme.inkTertiary) }
        }
    }

    private func answers(_ options: [MakerQuestion.Option], isOn: @escaping (MakerQuestion.Option) -> Bool? = { _ in nil }, pick: @escaping (MakerQuestion.Option) -> Void) -> some View {
        VStack(spacing: 2) {
            ForEach(Array(options.enumerated()), id: \.element.id) { index, option in
                MakerAnswerRow(number: index + 1, option: option, ticked: isOn(option)) { if settled(0.5) { pick(option) } }
            }
        }
        .padding(.horizontal, -8)
    }

    /// A card that has just come up isn't answered by a click or a key meant for something else.
    private func settled(_ seconds: TimeInterval) -> Bool { Date().timeIntervalSince(shown) > seconds }

    // MARK: Questions in words

    @ViewBuilder private var parts: some View {
        let part = asked.parts[min(page, asked.parts.count - 1)], last = page >= asked.parts.count - 1
        if !part.title.isEmpty || asked.parts.count > 1 {
            Text([part.title, asked.parts.count > 1 ? "\(page + 1) of \(asked.parts.count)" : ""].filter { !$0.isEmpty }.joined(separator: " · ")).font(.system(size: 12)).foregroundStyle(Theme.inkTertiary)
        }
        Text(Redaction.text(part.text)).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.ink).lineLimit(8).textSelection(.enabled)
        answers(part.options, isOn: { part.several ? picked[part.id, default: []].contains($0.id) : nil }) { option in
            if part.several { if picked[part.id, default: []].remove(option.id) == nil { picked[part.id, default: []].insert(option.id) } } else { picked[part.id] = [option.id]; written[part.id] = nil; goOn(last) }
        }
        if part.takesWords {
            let words = Binding(get: { written[part.id] ?? "" }, set: { written[part.id] = $0 })
            Group { if part.secret { SecureField("", text: words) } else { TextField("", text: words) } }
                .prompt(part.options.isEmpty || part.secret ? "Your answer" : "Or write your own", shown: words.wrappedValue.isEmpty)
                .textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(Theme.ink).padding(.horizontal, 10).frame(height: 32)
                .background(Theme.bubble, in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
                .onSubmit { if !(written[part.id] ?? "").isEmpty { goOn(last) } }
        }
        HStack(spacing: 8) {
            Button("Skip") { model.answer(asked, .cancel, in: chat.id) }.buttonStyle(QuietButtonStyle(compact: true)).help("Goes on without an answer (Escape)")
            Spacer()
            if page > 0 { Button("Back") { page -= 1 }.buttonStyle(QuietButtonStyle(compact: true)) }
            if part.several || part.takesWords { Button(last ? "Send" : "Next") { goOn(last) }.buttonStyle(PrimaryButtonStyle()).disabled(picked[part.id, default: []].isEmpty && (written[part.id] ?? "").isEmpty) }
        }
    }

    private func goOn(_ last: Bool) {
        guard last else { page += 1; shown = Date(); return }
        var answers: [String: [String]] = [:]
        for part in asked.parts {
            let words = (written[part.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            answers[part.id] = part.options.filter { picked[part.id, default: []].contains($0.id) }.map(\.name) + (words.isEmpty ? [] : [words])
        }
        model.answer(asked, .parts(answers), in: chat.id)
    }

    /// A key while nothing's being written: in the box, digits and Return are the message's.
    private func press(_ key: AnswerKeys.Key) -> Bool {
        guard settled(0.8), chat.draft.isEmpty, model.keysAnswer(chat.id, cursor: chat.window?.firstResponder) else { return false }
        let part = asked.parts.isEmpty ? nil : asked.parts[min(page, asked.parts.count - 1)]
        let options = part?.options ?? asked.options
        switch key {
        case .no:
            if let no = asked.options.first(where: { $0.kind == .rejectOnce }) { model.answer(asked, .option(no.id), in: chat.id) } else { model.answer(asked, .cancel, in: chat.id) }
        case .number(let n):
            guard options.indices.contains(n - 1) else { return false }
            if let part {
                let option = options[n - 1]
                if part.several { if picked[part.id, default: []].remove(option.id) == nil { picked[part.id, default: []].insert(option.id) } } else { picked[part.id] = [option.id]; goOn(page >= asked.parts.count - 1) }
            } else { model.answer(asked, .option(options[n - 1].id), in: chat.id) }
        }
        return true
    }
}

extension AppModel {
    /// Whether a digit or Escape in the window is an answer to this conversation's question: the cursor is in its own box, or
    /// in none at all and it's the one in front. In another box, a search or a terminal, it's what's being written there.
    func keysAnswer(_ id: UUID, cursor: NSResponder?) -> Bool {
        if let cursor, chats[id]?.field === cursor { return true }
        guard (cursor as? NSText)?.isEditable != true, !(cursor is LanesTerminalView), !(cursor is WKWebView) else { return false }
        return poppedOut.contains(id) || (selectedSessions.contains(id) && (selectedSessions.count == 1 || focusedPane == id))
    }
}

private struct MakerAnswerRow: View {
    let number: Int
    let option: MakerQuestion.Option
    let ticked: Bool?
    let pick: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: pick) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                if let ticked {
                    Image(systemName: ticked ? "checkmark.square.fill" : "square").font(.system(size: 14)).foregroundStyle(ticked ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.inkTertiary)).frame(width: 20)
                } else {
                    Text("\(number)").font(.system(size: 11, weight: .medium)).monospacedDigit().foregroundStyle(Theme.inkSecondary)
                        .frame(width: 20, height: 18).background(Theme.bubble, in: RoundedRectangle(cornerRadius: 5, style: .continuous)).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(Redaction.text(option.name)).lineLimit(3)
                    if let what = option.what, !what.isEmpty { Text(Redaction.text(what)).font(.system(size: 12)).foregroundStyle(Theme.inkSecondary).lineLimit(3) }
                }
                Spacer(minLength: 0)
            }
            .font(.system(size: 13)).foregroundStyle(Theme.ink).multilineTextAlignment(.leading)
            .padding(.horizontal, 8).padding(.vertical, 7)
            .background(hovering ? AnyShapeStyle(Theme.hover) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
        .accessibilityLabel(option.name).accessibilityHint(option.what ?? "").accessibilityAddTraits(ticked == true ? .isSelected : [])
    }
}

/// The digits and Escape for a question, wherever the cursor is in its window. Return isn't one: it's
/// pressed to send, a moment too late, far too easily.
private struct AnswerKeys: NSViewRepresentable {
    enum Key { case number(Int), no }
    let act: (Key) -> Bool

    func makeNSView(context: Context) -> Listener { Listener() }
    func updateNSView(_ view: Listener, context: Context) { view.act = act }

    final class Listener: NSView {
        var act: (Key) -> Bool = { _ in false }
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window, event.window === window, window.attachedSheet == nil, event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { return event }
                if event.keyCode == 53 { return act(.no) ? nil : event }
                guard let digit = event.charactersIgnoringModifiers.flatMap(Int.init), (1...9).contains(digit) else { return event }
                return act(.number(digit)) ? nil : event
            }
        }
    }
}

/// Another maker's program can't go on by itself: it's signed out, or it ended. What to do about it.
struct MakerTrouble: View {
    @Environment(AppModel.self) private var model
    let session: MakerSession

    var body: some View {
        if session.needsSignIn {
            row("person.crop.circle.badge.exclamationmark", "\(session.maker.program) is signed out. Sign in with your own \(session.maker.company) account, in your browser.") {
                Button("Sign in…") { model.runMaker(session.maker, .signIn) }.buttonStyle(PrimaryButtonStyle())
            }
        } else if let problem = session.problem, !isSaid(problem) {
            // What went wrong in the middle of an answer is said there, with a way to try again.
            row("exclamationmark.triangle", problem) { Button("Open again") { model.restart(session.id) }.buttonStyle(QuietButtonStyle(compact: true)) }
        }
    }

    private func isSaid(_ problem: String) -> Bool { if case .note(.error(let said))? = session.chat.items.last?.body { said.contains(problem) } else { false } }

    private func row(_ symbol: String, _ words: String, @ViewBuilder button: () -> some View) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: symbol).font(.system(size: 13)).foregroundStyle(Theme.caution)
            Text(Redaction.text(words)).font(.system(size: 13)).foregroundStyle(Theme.ink).lineLimit(4).textSelection(.enabled)
            Spacer(minLength: 8)
            button().fixedSize()
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
    }
}
