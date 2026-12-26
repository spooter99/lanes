import SwiftUI
import AppKit
import LanesCore

/// What Claude Code asks, on a card over the writing box: with buttons when Lanes can read the
/// question (`QuestionCard`), else, and for its other screens, the real terminal, showing as much
/// as the question takes. Either way what you press goes straight to Claude Code.
struct TerminalDrawer: View {
    @Environment(AppModel.self) private var model
    let chat: ChatStore
    let session: TerminalSession
    let activity: ConversationActivity
    let starting: Bool
    let canHide: Bool
    let hide: () -> Void
    /// The whole screen shows, rather than only the question.
    @State private var whole = false
    @State private var height: CGFloat = 180
    @State private var listening = true

    private var desk: QuestionDesk { chat.desk }

    /// Lanes' own card shows, over a terminal that's there but not seen.
    private var native: ScreenQuestion? { !whole && (activity.needsYou || starting || chat.screen?.command == "/add-dir") ? desk.asked : nil }

    var body: some View {
        let native = native
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 12, weight: .medium))
                    .foregroundStyle(activity.needsYou ? AnyShapeStyle(Theme.caution) : AnyShapeStyle(Theme.inkSecondary)).frame(width: 16)
                Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.ink).lineLimit(1).layoutPriority(1)
                if native == nil, let about { Text(Redaction.text(about)).font(.system(size: 13)).foregroundStyle(Theme.inkSecondary).lineLimit(1).truncationMode(.tail) }
                Spacer(minLength: 8)
                Button { withAnimation(.easeOut(duration: 0.15)) { whole.toggle() } } label: {
                    Image(systemName: whole ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                }
                .buttonStyle(PaneButtonStyle()).help(whole ? "Show only the question" : "Show it in Claude Code's terminal")
                .accessibilityLabel(whole ? "Show only the question" : "Show it in Claude Code's terminal")
                if canHide {
                    Button("Done", action: hide).buttonStyle(PaneButtonStyle()).keyboardShortcut(.escape, modifiers: .command).help("Back to the chat (⌘Escape)")
                }
            }
            .padding(.leading, 12).padding(.trailing, 6).frame(height: 36)
            ZStack(alignment: .top) {
                QuestionTerminal(session: session, whole: whole, desk: desk, field: { [weak chat] in chat?.field }, height: $height, listening: $listening)
                    .id(session.id).frame(height: native == nil ? height : 1)
                    .opacity(native == nil && desk.looked ? 1 : 0).allowsHitTesting(native == nil).accessibilityHidden(native != nil)
                if let native { QuestionCard(desk: desk, asked: named(native), titled: isTitled, room: 190) }
            }
            keys(native).padding(.horizontal, 14).frame(height: 32)
        }
        .background(Theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
        .shadow(color: .black.opacity(0.16), radius: 16, y: 5)
        // The cursor goes back to the writing box, if it was here.
        .onDisappear { if listening { chat.focusRequests += 1 } }
        .accessibilityElement(children: .contain).accessibilityLabel(title)
    }

    /// Which keys answer, or how to get them there while the cursor is somewhere else.
    private func keys(_ asked: ScreenQuestion?) -> some View {
        HStack(spacing: 14) {
            if let asked, asked.isTyping, listening {
                key("return", "send your answer")
                key("esc", "cancel")
            } else if listening {
                key("↑ ↓", "choose")
                key("return", asked?.goOn != nil ? "tick" : activity.needsYou || starting ? "answer" : "open")
                key("esc", activity.needsYou ? "say no" : "leave")
            } else if asked != nil {
                ViewThatFits(in: .horizontal) { Text("Click an answer, or the card to use the keyboard."); Text("Click an answer") }.lineLimit(1)
            } else {
                Text(activity.needsYou ? "Click the question to answer it with the keyboard." : "Click it to use the keyboard there.").lineLimit(1)
            }
            Spacer(minLength: 0)
            if starting { Text("Choose Yes if the files in this folder are yours.").lineLimit(1) }
        }
        .font(.system(size: 11.5)).foregroundStyle(Theme.inkSecondary)
    }

    private func key(_ name: String, _ does: String) -> some View {
        HStack(spacing: 5) {
            Text(name).font(.system(size: 10.5, weight: .medium)).foregroundStyle(Theme.ink)
                .padding(.horizontal, 5).frame(height: 17).background(Theme.bubble, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            Text(does)
        }
        .fixedSize().accessibilityElement(children: .combine)
    }

    /// The step it's asking about, when there's only one it can be.
    private var step: ToolCall? {
        guard case .needsYou("Needs permission") = activity, case .steps(_, let items)? = chat.entries.last else { return nil }
        let waiting = items.compactMap { item -> ToolCall? in if case .tool(let call) = item.body, call.state == .running { return call } else { return nil } }
        return waiting.count == 1 ? waiting[0] : nil
    }

    /// What it's about: as the question itself says, else the step that's waiting.
    /// With the names of a project's chats, where its agent only has their ids.
    private func named(_ asked: ScreenQuestion) -> ScreenQuestion {
        var asked = asked
        asked.heading = asked.heading.map { model.naming($0, in: chat.id) }
        asked.code = asked.code.map { model.naming($0, in: chat.id) }
        return asked
    }

    private var kind: ToolCall.Kind? { native.flatMap { Self.kinds[$0.heading.first ?? ""] } ?? step?.kind }
    private static let kinds: [String: ToolCall.Kind] = ["Bash command": .command, "Edit file": .edit, "Create file": .write, "Overwrite file": .write, "Read file": .read]
    private static let trust = "Trust this folder?", folder = "Add directory to workspace"

    /// The title already says what kind of thing is asked about.
    private var isTitled: Bool { native.map { Self.kinds[$0.heading.first ?? ""] != nil || [Self.trust, Self.folder].contains($0.heading.first) || LeadTools.asked(on: $0.heading) != nil } ?? false }

    private var symbol: String {
        guard case .needsYou(let what) = activity else { return "terminal" }
        return what == "Has a question" ? "questionmark.circle.fill" : "hand.raised.fill"
    }

    private var title: String {
        if native?.heading.first == Self.trust { return "Do you trust this folder?" }
        if native?.heading.first == Self.folder { return "Let Claude use this folder too?" }
        guard case .needsYou(let what) = activity else { return starting ? "Claude Code asks something first" : "Claude Code" }
        switch what {
        case "Needs permission":
            if let wants = native.flatMap({ LeadTools.asked(on: $0.heading) }) { return "Claude wants to " + wants.prefix(1).lowercased() + wants.dropFirst() }
            switch kind {
            case .command: return "Claude wants to run a command"
            case .edit: return "Claude wants to change a file"
            case .write: return "Claude wants to make a file"
            case .read: return "Claude wants to read a file"
            case .web: return "Claude wants to go online"
            case .plan: return "Claude has a plan"
            default: return "Claude needs your permission"
            }
        case "Has a question": return "Claude has a question"
        case "Needs sign-in": return "Claude Code needs you to sign in"
        default: return "Claude is waiting for you"
        }
    }

    private var about: String? {
        guard let step else { return nil }
        switch step.kind {
        case .edit, .write, .read: return step.path.map { ($0 as NSString).lastPathComponent } ?? step.title
        case .plan: return nil
        default: return step.title
        }
    }
}

/// The session's terminal at its full size, behind a window just tall enough for what's being
/// asked: as the question grows or shrinks only the window does, and the program never notices.
private struct QuestionTerminal: NSViewRepresentable {
    let session: TerminalSession
    let whole: Bool
    let desk: QuestionDesk
    /// This chat's writing box, which may come up a moment after the question.
    let field: () -> NSTextView?
    @Binding var height: CGFloat
    @Binding var listening: Bool

    func makeNSView(context: Context) -> QuestionView {
        QuestionView(terminal: session.terminal, field: field)
    }

    func updateNSView(_ view: QuestionView, context: Context) {
        view.card = NSColor(Theme.surface.resolve(in: context.environment))
        view.whole = whole
        view.desk = desk
        desk.read = { [weak view] in view?.asked() }
        desk.send = { [weak view] in view?.send($0) }
        desk.takeKeys = { [weak view] in view?.takeKeys() }
        view.changed = { height, listening in
            if abs(self.height - height) > 0.5 { withAnimation(.easeOut(duration: 0.15)) { self.height = height } }
            if self.listening != listening { self.listening = listening }
        }
    }

    static func dismantleNSView(_ view: QuestionView, coordinator: ()) { view.letGo() }
}

private final class QuestionView: NSView {
    private weak var terminal: LanesTerminalView?
    private let field: () -> NSTextView?
    /// Cuts the terminal off at the question's own rows, so nothing of the next one shows (its cursor, say).
    private let cut = NSView()
    var changed: (CGFloat, Bool) -> Void = { _, _ in }
    /// The card's colour, which the terminal wears while it's here.
    var card: NSColor? { didSet { if card != oldValue { dress() } } }
    var whole = false { didSet { if whole != oldValue { look(settled: false) } } }
    weak var desk: QuestionDesk?
    private var timer: Timer?
    private var seen: ClosedRange<Int>?
    /// The rows in view, counted from the screen's top.
    private var rows: ClosedRange<Int> = 0...9
    /// Claude Code leaves a blank column at the left: with it, its words line up with the card's.
    private static let side: CGFloat = 6, margin: CGFloat = 4
    /// The screen Claude Code draws on, tall enough for a long question.
    private static let screen = 34

    init(terminal: LanesTerminalView, field: @escaping () -> NSTextView?) {
        self.terminal = terminal
        self.field = field
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = true
        cut.wantsLayer = true
        cut.clipsToBounds = true
        addSubview(cut)
        terminal.removeFromSuperview()
        cut.addSubview(terminal)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func asked() -> ScreenQuestion? { holds.flatMap { ScreenQuestion.read($0.visibleRowsText(0..<Self.screen)) } }

    func send(_ keys: String) { holds?.send(txt: keys) }

    func takeKeys() { if let terminal = holds { window?.makeFirstResponder(terminal) } }

    private var holds: LanesTerminalView? { terminal.flatMap { $0.superview === cut ? $0 : nil } }

    private var line: CGFloat {
        guard let terminal else { return 16 }
        let count = terminal.terminalInputStateSnapshot()?.dimensions.rows ?? 0
        return count > 0 ? terminal.getOptimalFrameSize().height / CGFloat(count) : 16
    }

    private func dress() { if let terminal = holds { terminal.setCard(card) } }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        timer?.invalidate()
        timer = nil
        guard let window else { return }
        dress()
        // And again: opening the conversation puts the cursor in its writing box just after this, or
        // the last key may have been too recent.
        for wait in [0, 0.25, 0.8, 1.6] {
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
                if let self, self.window === window, let terminal = self.holds, self.mayTakeKeys(in: window) { window.makeFirstResponder(terminal) }
            }
        }
        // A question changes as it's answered: look again a few times a second while it's up.
        timer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { if let self, NSApp.isSeen { self.look(settled: true) } }
        }
    }

    /// Not while something is being written, here or in another pane, or a key was pressed only just now (Return, twice):
    /// the next one would answer a question nobody has read.
    private func mayTakeKeys(in window: NSWindow) -> Bool {
        if let text = window.firstResponder as? NSTextView, text.isEditable {
            return text === field() && text.string.isEmpty && Date().timeIntervalSince(MessageField.FieldView.lastKey) > 0.6
        }
        return !(window.firstResponder is LanesTerminalView)
    }

    func letGo() {
        timer?.invalidate()
        desk?.end()
        holds?.setCard(nil)
    }

    override func layout() {
        super.layout()
        place()
    }

    private func place() {
        guard let terminal = holds, bounds.width > 0, bounds.height > 2 * Self.margin else { return }
        let line = line
        let tall = (CGFloat(Self.screen) * line).rounded(.up) + 1
        let below = CGFloat(Self.screen - 1 - rows.upperBound) * line
        cut.frame = bounds.insetBy(dx: 0, dy: Self.margin)
        // The rows are drawn from the top: what rounding added is under the last one.
        let spare = tall - CGFloat(Self.screen) * line
        terminal.frame = NSRect(x: Self.side, y: -below - spare, width: max(100, bounds.width - Self.side * 2), height: tall)
    }

    /// Which rows hold the question: from the line Claude Code draws over it, or its first words, to
    /// its last. `settled`: only once it has stopped changing.
    private func look(settled: Bool) {
        guard let terminal = holds else { return }
        let text = terminal.visibleRowsText(0..<Self.screen)
        desk?.see(ScreenQuestion.read(text))
        guard let asked = QuestionRows.find(in: text) else { return }
        let last = asked.upperBound
        var found = whole ? 0...max(last, 12) : asked
        // Never the whole pane: the chat and the writing box keep their place. The last lines count
        // most, since the answers are there.
        let room = Int(((window?.contentView?.bounds.height ?? 700) - 270) / line)
        let most = max(6, min(room, whole ? Self.screen : 22))
        if found.count > most { found = (last - most + 1)...last }
        defer { seen = found }
        guard !settled || seen == found else { return }
        if rows != found {
            rows = found
            place()
        }
        let height = CGFloat(max(3, rows.count)) * line + Self.margin * 2
        changed(height.rounded(), window?.firstResponder === terminal)
    }

    override func mouseDown(with event: NSEvent) { takeKeys() }
}
