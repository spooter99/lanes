import SwiftUI
import AppKit
import LanesCore

/// A conversation as a chat, over the same Claude Code session its terminal shows. What Claude
/// makes opens beside it. When Claude Code itself asks something, its own terminal comes up over
/// the writing box, so the answer always goes to the real question.
struct ChatView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let sessionId: UUID
    var compact = false
    /// The panel's share of the width, the same for every conversation and kept between launches.
    @AppStorage("panelShare") private var share = Self.usualShare
    /// A project's Overview is a list rather than a page: it needs less.
    @AppStorage("overviewShare") private var overviewShare = Self.usualOverview

    private static let usualShare = 0.5, usualOverview = 0.38
    /// The least that's comfortable: a chat, a panel, and the two side by side.
    private static let leastChat: CGFloat = 380, leastPanel: CGFloat = 340

    var body: some View {
        let chat = model.chat(sessionId), home = model.project(sessionId), ofProject = home != nil || model.projectLed(by: sessionId) != nil
        let share = ofProject ? overviewShare : share
        GeometryReader { geo in
            // Too narrow for both: the panel takes the chat's place until it's closed.
            let beside = geo.size.width >= Self.leastChat + Self.leastPanel
            let panel = chat.panel == .overview && !beside && !chat.overviewOver ? nil : chat.panel
            let open = panel != nil
            let width = beside ? min(geo.size.width - Self.leastChat, max(Self.leastPanel, (geo.size.width * share).rounded())) : geo.size.width
            ZStack(alignment: .trailing) {
                if !open || beside {
                    // The words move once, to where they'll be, while the panel slides in over the space.
                    Group {
                        let narrow = compact || geo.size.width - (open ? width : 0) < 560
                        if let home { ProjectHome(project: home, chat: chat, compact: narrow) } else { ChatColumn(chat: chat, compact: narrow) }
                    }
                        .padding(.trailing, open ? width : 0)
                        .animation(nil, value: open)
                }
                if let panel {
                    SidePanel(chat: chat, content: panel, instead: !beside)
                        .overlay(alignment: .bottom) { if !beside { AskedMeanwhile(chat: chat) } }
                        .padding(.leading, beside ? 0 : 8).padding([.trailing, .bottom], 8)
                        .frame(width: width)
                        .overlay(alignment: .leading) {
                            if beside {
                                PanelEdge(share: ofProject ? $overviewShare : $share, of: geo.size.width, now: width, usual: ofProject ? Self.usualOverview : Self.usualShare).offset(x: -8)
                            }
                        }
                        .background(KeyListener(matches: { $0.keyCode == 53 && $0.modifierFlags.isDisjoint(with: [.command, .control, .option, .shift]) }) { closeOnEscape(chat) })
                        .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .trailing)
            .animation(.easeOut(duration: 0.2), value: open)
            .onChange(of: beside, initial: true) { _, beside in if chat.roomBeside != beside { chat.roomBeside = beside }; if beside { chat.overviewOver = false } }
        }
        .onAppear { if ofProject { chat.becomeProjects() } }
        .background(Theme.canvas)
        // ⌃O, as in Claude Code: more or less of each step.
        .background(KeyListener(matches: { $0.keyCode == 31 && $0.modifierFlags.intersection([.command, .control, .option, .shift]) == .control }) {
            model.showDetail(model.preferences.chatDetail.next)
            return true
        })
        .clipped()
        .environment(\.chatTextSize, model.preferences.chatFontSize)
        .environment(\.projectColor, (home ?? model.projectLed(by: sessionId))?.color)
        .environment(\.openURL, OpenURLAction { url in
            model.openChatLink(url, from: sessionId)
            return .handled
        })
        .task(id: sessionId) {
            await chat.follow({ await model.conversationFile(sessionId) }, shared: { model.sharedPart(sessionId) }, live: model.liveFile(sessionId),
                              working: { model.activity(of: sessionId) == .working },
                              visible: { NSApp.isSeen },
                              opensArtifacts: { !compact })
        }
        .task(id: sessionId) { await model.lookAgain(sessionId) }
        .task(id: sessionId) {
            // The mode can be changed in the terminal too, and Claude Code changes it itself after a plan. While
            // Claude works, its own line says how far it is.
            while !Task.isCancelled {
                let visible = NSApp.isSeen
                if visible { model.readMode(sessionId) }
                try? await Task.sleep(nanoseconds: visible && model.activity(of: sessionId) == .working ? 600_000_000 : 1_500_000_000)
            }
        }
    }

    /// Escape in the writing box means other things first: stop Claude, or drop a half-typed command.
    private func closeOnEscape(_ chat: ChatStore) -> Bool {
        // Something else is being written: a comment, a question on the side.
        if !chat.hasCursor, (chat.window?.firstResponder as? NSTextView)?.isEditable == true { return false }
        if chat.hasCursor, model.activity(of: sessionId) == .working || chat.draft.hasPrefix("/") || chat.field?.hasMarkedText() == true { return false }
        guard chat.panel != nil, chat.finding == nil, !model.showPalette, model.settingsPart == nil else { return false }
        // Beside a project's conversation the Overview stays: Escape goes back to it from what was opened there.
        if chat.hasOverview, chat.roomBeside {
            guard chat.panel != .overview else { return false }
            chat.panel = .overview
        } else { chat.closePanel() }
        return true
    }
}

/// The panel's edge: drag it to share the width differently; a double click shares it evenly.
private struct PanelEdge: View {
    @Binding var share: Double
    let of: CGFloat
    let now: CGFloat
    let usual: Double
    @State private var start: CGFloat?
    @State private var hovering = false

    var body: some View {
        Capsule().fill(Theme.inkTertiary).frame(width: 3, height: 40)
            .opacity(start != nil ? 1 : hovering ? 0.6 : 0)
            .frame(width: 8).frame(maxHeight: .infinity)
            .contentShape(Rectangle().inset(by: -3))
            .animation(.easeOut(duration: 0.12), value: hovering)
            .onHover { hovering = $0 }
            .resizePointer(columns: true)
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global).onChanged { drag in
                let from = start ?? now
                start = from
                share = min(0.75, max(0.2, (from - drag.translation.width) / of))
            }.onEnded { _ in start = nil })
            .simultaneousGesture(TapGesture(count: 2).onEnded { share = usual })
            .help("Drag to resize")
            .accessibilityElement().accessibilityLabel("Panel width")
            .accessibilityAdjustableAction { share = min(0.75, max(0.2, share + ($0 == .increment ? 0.05 : -0.05))) }
    }
}

/// Claude asked something while the panel covers the chat: the way back to it.
private struct AskedMeanwhile: View {
    @Environment(AppModel.self) private var model
    let chat: ChatStore

    var body: some View {
        if case .needsYou(let what) = model.activity(of: chat.id) {
            Button { chat.closePanel() } label: {
                HStack(spacing: 8) {
                    Image(systemName: "hand.raised.fill").font(.system(size: 11)).foregroundStyle(Theme.caution)
                    Text("\(model.maker(of: chat.id).name) " + (what == "Has a question" ? "has a question" : "needs you")).foregroundStyle(Theme.ink)
                    Text("Back to the chat").foregroundStyle(Theme.inkSecondary)
                }
                .font(.system(size: 12.5, weight: .medium)).padding(.horizontal, 12).frame(height: 32)
                .background(Theme.bubble, in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
                .shadow(color: .black.opacity(0.25), radius: 12, y: 4)
            }
            .buttonStyle(.plain).padding(.bottom, 14)
        }
    }
}

/// A key, wherever the cursor is in this window, except in a terminal: there it's the program's.
private struct KeyListener: NSViewRepresentable {
    let matches: (NSEvent) -> Bool
    /// Does what the key does here; false when it wasn't for this.
    let act: () -> Bool

    func makeNSView(context: Context) -> Listener { Listener(matches) }
    func updateNSView(_ view: Listener, context: Context) { view.act = act }

    final class Listener: NSView {
        var act: () -> Bool = { false }
        private let matches: (NSEvent) -> Bool
        private var monitor: Any?

        init(_ matches: @escaping (NSEvent) -> Bool) { self.matches = matches; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError("not used") }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, self.matches(event),
                      let window = self.window, event.window === window, window.attachedSheet == nil,
                      !(window.firstResponder is LanesTerminalView) else { return event }
                return self.act() ? nil : event
            }
        }
    }
}
