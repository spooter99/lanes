import SwiftUI
import AppKit
import LanesCore

/// Answers Claude Code's question the way a person would, on its own screen: Lanes' card shows what
/// that screen asks, and a click there becomes the key that picks it. Before any key it looks again:
/// only the question that was on the card can be answered, never one that came up since.
@MainActor
@Observable
final class QuestionDesk {
    /// What's asked, once its screen has settled; nil while it isn't one Lanes can read.
    private(set) var asked: ScreenQuestion?
    /// The screen was looked at: until then neither the card nor the terminal shows, so nothing flickers.
    private(set) var looked = false
    /// A key was sent, and the screen hasn't answered yet.
    private(set) var busy = false
    /// Reads Claude Code's screen as it is now.
    @ObservationIgnored var read: () -> ScreenQuestion? = { nil }
    @ObservationIgnored var send: (String) -> Void = { _ in }
    /// Puts the cursor on Claude Code's screen: the keys that follow go there.
    @ObservationIgnored var takeKeys: () -> Void = {}
    @ObservationIgnored private var last: ScreenQuestion??
    @ObservationIgnored private var turn = 0

    /// What the screen says, a few times a second. Shown once it has said the same twice.
    func see(_ question: ScreenQuestion?) {
        defer { last = .some(question) }
        // The same question with its cursor moved shows at once.
        let moved = asked.flatMap { asked in question.map { $0.isSame(as: asked) } } ?? false
        guard moved || last == .some(question) else { return }
        if !looked { looked = true }
        if asked != question { asked = question; busy = false }
    }

    /// The question is gone.
    func end() {
        (asked, last, looked, busy) = (nil, nil, false, false)
        turn += 1
    }

    func pick(_ index: Int) {
        guard let shown = asked, !busy, shown.options.indices.contains(index) else { return }
        takeKeys()
        guard let now = read(), now.isSame(as: shown) else { return }
        if now.isTyping, now.selected == index { return }
        // A number is the quickest, but where an answer is being typed it would only be typed too.
        if let number = now.options[index].number, number < 10, !now.isTyping {
            begin()
            send("\(number)")
        } else {
            move(to: index, of: shown) { [weak self] in
                guard let self, let now = read(), now.isSame(as: shown) else { return }
                if let number = now.options[index].number, number < 10, !now.isTyping { send("\(number)") } else if !now.isTyping { send("\r") }
            }
        }
    }

    /// "Next" or "Submit", after ticking several.
    func goOn() {
        guard let shown = asked, !busy, shown.goOn != nil else { return }
        takeKeys()
        move(to: shown.options.count, of: shown) { [weak self] in
            if let self, let now = read(), now.isSame(as: shown), now.isOnGoOn { send("\r") }
        }
    }

    func cancel() {
        guard asked != nil, !busy else { return }
        begin()
        send("\u{1b}")
    }

    private func begin() {
        busy = true
        turn += 1
        let turn = turn
        // The screen says the same as before: the key changed nothing, and the card answers again.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in if let self, self.turn == turn { busy = false } }
    }

    /// Moves Claude Code's own cursor to a row, looks that it's there, and only then goes on.
    private func move(to index: Int, of shown: ScreenQuestion, tries: Int = 4, then: @escaping () -> Void) {
        guard let now = read(), now.isSame(as: shown), let at = now.isOnGoOn ? now.options.count : now.selected else { return }
        begin()
        guard at != index else { return then() }
        guard tries > 0 else { return }
        for _ in 0..<abs(index - at) { send(index > at ? "\u{1b}[B" : "\u{1b}[A") }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.move(to: index, of: shown, tries: tries - 1, then: then) }
    }
}

/// What Claude asks, with its answers as buttons: a permission, a question, a plan, or whether to
/// trust a folder. The words are Claude Code's own.
struct QuestionCard: View {
    let desk: QuestionDesk
    let asked: ScreenQuestion
    /// The card's title already says what kind of thing it is.
    let titled: Bool
    /// How tall a command or a change may be before it scrolls.
    let room: CGFloat

    private var heading: [String] { Array(asked.heading.dropFirst(titled ? 1 : 0)) }

    var body: some View {
        // In a small pane what it's about scrolls, the command or the change first, and the answers stay in view; in a tiny one all of it scrolls.
        ViewThatFits(in: .vertical) {
            VStack(alignment: .leading, spacing: 10) { about; answers }
            if !asked.code.isEmpty || !heading.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    FadingScroll { VStack(alignment: .leading, spacing: 8) { code; words }.frame(maxWidth: .infinity, alignment: .leading) }.frame(minHeight: 36, idealHeight: 36)
                    answers
                }
            }
            FadingScroll { VStack(alignment: .leading, spacing: 10) { about; answers } }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14).padding(.top, 2).padding(.bottom, 6)
        .contentShape(Rectangle()).onTapGesture { desk.takeKeys() }
        .disabled(desk.busy)
    }

    @ViewBuilder private var about: some View { words; code }

    @ViewBuilder private var code: some View { if !asked.code.isEmpty { AskedCode(lines: asked.code, room: room) } }

    @ViewBuilder private var words: some View {
        if !asked.tabs.isEmpty { tabs }
        if !heading.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(heading.enumerated()), id: \.offset) { _, line in Text(Redaction.text(line)).lineLimit(3).textSelection(.enabled) }
            }
            .font(.system(size: 13)).foregroundStyle(Theme.inkSecondary)
        }
    }

    private var answers: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !asked.question.isEmpty {
                // Some only tell you something, under a title that asks.
                let asks = asked.question.last == "?" || !asked.tabs.isEmpty || heading.isEmpty
                Text(Redaction.text(asked.question)).font(.system(size: asks ? 14 : 13, weight: asks ? .medium : .regular)).lineSpacing(2)
                    .foregroundStyle(asks ? AnyShapeStyle(Theme.ink) : AnyShapeStyle(Theme.inkSecondary)).lineLimit(8).textSelection(.enabled)
            }
            VStack(spacing: 2) {
                ForEach(Array(asked.options.enumerated()), id: \.offset) { index, option in
                    AnswerRow(option: option, isOn: asked.selected == index, isTyped: asked.isTyping && asked.selected == index) { desk.pick(index) }
                }
            }
            .padding(.horizontal, -8)
            if let word = asked.goOn {
                HStack {
                    Spacer()
                    Button(word) { desk.goOn() }.buttonStyle(PrimaryButtonStyle())
                }
            }
        }
    }

    /// Questions asked together, and which are answered.
    private var tabs: some View {
        HStack(spacing: 12) {
            ForEach(Array(asked.tabs.dropLast().enumerated()), id: \.offset) { _, tab in
                HStack(spacing: 4) {
                    Image(systemName: tab.isAnswered ? "checkmark.circle.fill" : "circle").font(.system(size: 11))
                    Text(tab.name).lineLimit(1)
                }
                .foregroundStyle(tab.isAnswered ? AnyShapeStyle(Theme.good) : AnyShapeStyle(Theme.inkTertiary))
                .accessibilityElement(children: .ignore).accessibilityLabel("\(tab.name), \(tab.isAnswered ? "answered" : "not answered yet")")
            }
        }
        .font(.system(size: 12))
    }
}

/// One answer. Its number is the key that picks it.
private struct AnswerRow: View {
    let option: ScreenQuestion.Option
    /// Claude Code's cursor is on it: Return picks it.
    let isOn: Bool
    let isTyped: Bool
    let pick: () -> Void
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: pick) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                mark
                VStack(alignment: .leading, spacing: 2) {
                    if isTyped {
                        HStack(spacing: 1) {
                            if option.label != Self.other { Text(Redaction.text(option.label)).lineLimit(4) }
                            Rectangle().fill(Theme.accent).frame(width: 1.5, height: 15)
                            if option.label == Self.other { Text("Type your answer, then press Return").foregroundStyle(Theme.inkTertiary) }
                        }
                    } else { Text(Redaction.text(option.label)).lineLimit(3) }
                    if let detail = option.detail { Text(Redaction.text(detail)).font(.system(size: 12)).foregroundStyle(Theme.inkSecondary).lineLimit(3) }
                }
                Spacer(minLength: 0)
            }
            .font(.system(size: 13)).foregroundStyle(Theme.ink).multilineTextAlignment(.leading)
            .padding(.horizontal, 8).padding(.vertical, 7)
            .background(isOn ? AnyShapeStyle(Theme.selected) : hovering ? AnyShapeStyle(Theme.hover) : AnyShapeStyle(.clear),
                        in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }.opacity(isEnabled ? 1 : 0.6)
        .accessibilityLabel(option.label).accessibilityHint(option.detail ?? "")
        .accessibilityAddTraits(option.isTicked == true ? .isSelected : [])
    }

    static let other = "Type something else"

    @ViewBuilder private var mark: some View {
        if let ticked = option.isTicked {
            Image(systemName: ticked ? "checkmark.square.fill" : "square").font(.system(size: 14))
                .foregroundStyle(ticked ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.inkTertiary)).frame(width: 20)
        } else if let number = option.number {
            Text("\(number)").font(.system(size: 11, weight: .medium)).monospacedDigit().foregroundStyle(Theme.inkSecondary)
                .frame(width: 20, height: 18).background(Theme.bubble, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .accessibilityHidden(true)
        }
    }
}

/// The command, the change or the page it's about, word for word.
private struct AskedCode: View {
    let lines: [String]
    let room: CGFloat
    private static let line: CGFloat = 17

    var body: some View {
        let isChange = lines.contains { $0.contains(#/^\s*\d+\s+[-+]/#) }
        let tall = CGFloat(lines.count) * Self.line + 18
        ScrollView(tall > room ? [.vertical, .horizontal] : .horizontal) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    Text(Redaction.text(line.isEmpty ? " " : line)).foregroundStyle(isChange ? ink(line) : AnyShapeStyle(Theme.ink)).frame(height: Self.line)
                }
            }
            .font(.system(size: 12.5, design: .monospaced)).textSelection(.enabled)
            .padding(.horizontal, 12).padding(.vertical, 9)
        }
        .frame(height: min(tall, room)).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.sunken, in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func ink(_ line: String) -> AnyShapeStyle {
        guard let m = line.firstMatch(of: #/^\s*\d+\s+([-+])/#) else { return AnyShapeStyle(Theme.inkSecondary) }
        return m.1 == "+" ? AnyShapeStyle(Theme.good) : AnyShapeStyle(Theme.danger)
    }
}
