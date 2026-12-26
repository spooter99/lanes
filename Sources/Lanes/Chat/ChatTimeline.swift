import SwiftUI
import AppKit
import LanesCore

/// The messages, then the writing box.
struct ChatColumn: View {
    @Environment(AppModel.self) private var model
    @Bindable var chat: ChatStore
    let compact: Bool
    static let width: CGFloat = 740
    /// The newest message stays in view as the conversation grows.
    @State private var follows = true
    @State private var places = RowPlaces()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let id = chat.id
        let activity = model.activity(of: id)
        let session = model.terminals[id]
        let other = model.maker(of: id) != .claude, open = other ? model.crew.sessions[id] : nil
        let live = other ? model.isRunning(id) : session?.isRunning == true && model.showsClaude(id)
        let asks = live && !other && (activity.needsYou || model.isStartingUp(id))
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                if chat.isEmpty {
                    Greeting(chat: chat, loading: !chat.loaded || model.isOnlyRead(id)).frame(maxHeight: .infinity)
                } else {
                    messages(live: live, activity: activity).modifier(TakesDrops(chat: chat))
                        .accessibilityElement(children: .contain).accessibilityLabel("Messages")
                }
                VStack(spacing: 8) {
                    // While an answer is on Claude Code's own screen, that's the one card.
                    if chat.sideShown, !(chat.terminalShown && chat.screen?.command == "/btw") { SideTalkCard(chat: chat, compact: compact).transition(.opacity) }
                    if let open, let asked = open.asked.first {
                        MakerQuestionCard(chat: chat, maker: open.maker, asked: asked, more: open.asked.count - 1).id(asked.id).transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    } else if let session, live, !other, asks || chat.terminalShown {
                        if !asks, let about = chat.screen?.about { ScreenHint(words: about) }
                        TerminalDrawer(chat: chat, session: session, activity: activity, starting: model.isStartingUp(id), canHide: !asks) { model.closeScreen(id) }
                            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    } else { UnderWayCard(chat: chat, since: live ? model.startedAt(id) : nil, working: live && activity == .working, compact: compact) }
                    if let project = model.projectLed(by: id) {
                        if project.paused { ProjectPausedNote(project: project) }
                        LimitNote(chat: chat)
                    }
                    Composer(chat: chat, compact: compact)
                }
                .frame(maxWidth: Self.width)
                .padding(.horizontal, compact ? 12 : 24)
                .padding(.bottom, 8)
                .accessibilityElement(children: .contain).accessibilityLabel("Your message")
                // What Claude asks takes the room its words need, before the messages do.
                .layoutPriority(chat.isEmpty ? 0 : 1)
            }
        }
        .animation(.easeOut(duration: 0.18), value: asks || chat.terminalShown || open?.asked.isEmpty == false)
        .animation(.easeOut(duration: 0.15), value: chat.sideShown)
    }

    private func messages(live: Bool, activity: ConversationActivity) -> some View {
        let working = live && activity == .working
        let recent = chat.shownEntries, writing = chat.isWriting
        let detail = model.preferences.chatDetail
        // While it waits for an answer of yours it isn't done either.
        let rows = ChatRow.rows(recent, working: working || activity.needsYou || !chat.pending.isEmpty || writing)
        let folder = model.folder(of: chat.id)?.path
        let back = chat.wentBackTo.flatMap { id in rows.firstIndex { $0.id == id } }
        // After the person's own message there's the room for its actions already.
        let afterMessage = !chat.pending.isEmpty || rows.last?.entry.isMessage == true, afterClaude = rows.last?.entry.opensTurn == false
        return ScrollViewReader { proxy in
            ScrollView {
                PageStack(count: recent.count) {
                    if chat.shown < chat.entries.count {
                        Button("Show earlier messages") { chat.shown += ChatStore.page }
                            .buttonStyle(QuietLinkStyle()).frame(maxWidth: .infinity).padding(.bottom, 20)
                    }
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        VStack(alignment: .leading, spacing: 0) {
                            if index == back { WentBack().padding(.top, index == 0 ? 0 : 20) }
                            EntryRow(row: row, chat: chat, folder: folder, newest: row.id == rows.last?.id, detail: detail).equatable()
                                .modifier(Arrives(id: row.id, chat: chat))
                                .background { FoundMark(id: row.id, chat: chat) }
                                .opacity(back.map { index >= $0 } == true ? 0.45 : 1)
                        }
                        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(RowPlaces.space)).minY } action: { places.tops[row.id] = $0 }
                    }
                    ForEach(chat.pending) { message in
                        VStack(alignment: .trailing, spacing: 2) {
                            UserBubble(text: message.text, images: [], date: nil, waiting: true, chat: chat)
                            WaitingFoot(message: message, chat: chat)
                        }
                        .padding(.top, 14)
                    }
                    if writing {
                        LiveReply(chat: chat).padding(.top, afterMessage ? 4 : afterClaude ? 10 : 16)
                            .accessibilityHidden(true)
                    }
                    if working {
                        WorkingRow(since: askedAt, writing: writing, doing: detail == .summary ? ChatEntry.doing(recent) : nil, chat: chat,
                                   maker: model.maker(of: chat.id), says: model.crew.handing.contains(chat.id) ? "Handing over" : model.crew.sessions[chat.id]?.doing)
                            .padding(.top, writing || !afterMessage && afterClaude ? 8 : afterMessage ? 2 : 14)
                    }
                    Color.clear.frame(height: 24).id("end")
                }
                .background { ScrollFinder { places.scroll = $0 }.frame(width: 0, height: 0) }
                .coordinateSpace(.named(RowPlaces.space))
                .frame(maxWidth: Self.width, alignment: .leading)
                .padding(.horizontal, compact ? 12 : 24)
                .padding(.top, 16)
                .frame(maxWidth: .infinity)
            }
            .environment(\.proseFolder, folder)
            .environment(chat)
            .overlay(alignment: .bottom) { fade }
            // What scrolls away under the bar fades out too.
            .overlay(alignment: .top) { Fade(color: Theme.canvas, height: 14) }
            // Earlier messages appear above without moving what's being read.
            .onChange(of: chat.shown) { before, _ in
                guard let place = chat.goTo ?? chat.entries.suffix(before).first?.id else { return }
                chat.goTo = nil
                DispatchQueue.main.async { proxy.scrollTo(place, anchor: .top) }
            }
            .onChange(of: chat.goTo) { _, id in
                guard let id, let index = chat.entries.firstIndex(where: { $0.id == id }) else { return }
                follows = false
                if index < chat.entries.count - chat.shown { chat.shown = chat.entries.count - index + 10; return }
                chat.goTo = nil
                proxy.scrollTo(id, anchor: .top)
            }
            .overlay(alignment: .topLeading) { ticks }
            .overlay(alignment: .topTrailing) { if chat.finding != nil { FindBar(chat: chat).padding(.top, 8).padding(.trailing, 16) } }
            .modifier(StayAtEnd(chat: chat, follows: $follows) { animated in
                proxy.scrollTo("end", anchor: .bottom)
            })
            // More or less of each step shows: what's being read stays where it is.
            .onChange(of: detail) {
                guard !follows else { return }
                places.hold(rows.map(\.id))
                chat.staysPutUntil = Date().addingTimeInterval(0.4)
                places.restore()
            }
            .onChange(of: chat.pending.count) { old, new in
                if new > old { follows = true; proxy.scrollTo("end", anchor: .bottom) }
            }
        }
    }

    /// Text slips away under the writing box instead of being cut off by it.
    private var fade: some View {
        Rectangle().fill(Theme.canvas).mask(LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom))
            .frame(height: 28).allowsHitTesting(false)
    }

    /// Only where there's room beside the words, and enough messages to look for one.
    private var ticks: some View {
        let count = chat.entries.lazy.filter(\.isMessage).count
        return GeometryReader { geo in
            if count >= 4, geo.size.width >= Self.width + 2 * 56 { MessageTicks(chat: chat, count: count).padding(12) }
        }
    }

    /// When the person last wrote: Claude has been at it since then.
    private var askedAt: Date? {
        if let sent = chat.pending.last { return sent.date }
        for entry in chat.entries.reversed() where entry.opensTurn {
            if case .message(let item) = entry { return item.date }
        }
        return nil
    }
}

/// Where the person went back to: what's under it is still in the file until they write again.
private struct WentBack: View {
    var body: some View {
        HStack(spacing: 12) {
            Rectangle().fill(Theme.line).frame(height: 1)
            Text("You went back to here. Your next message goes on from this point.").font(.system(size: 12)).foregroundStyle(Theme.inkSecondary).lineLimit(1).layoutPriority(1)
            Rectangle().fill(Theme.line).frame(height: 1)
        }
        .padding(.bottom, 14)
    }
}

/// The rows of a page, one under another, all of them laid out. A lazy stack guesses the height of
/// what's out of view, and with a panel opening beside it that left the chat's end empty. Only
/// someone who went very far back gets one.
struct PageStack<Content: View>: View {
    let count: Int
    @ViewBuilder let content: Content

    var body: some View {
        if count > 240 { LazyVStack(alignment: .leading, spacing: 0) { content } } else { VStack(alignment: .leading, spacing: 0) { content } }
    }
}

/// Keeps the newest message in view as the conversation grows, unless you've scrolled away to
/// read; then a button brings you back.
private struct StayAtEnd: ViewModifier {
    let chat: ChatStore
    @Binding var follows: Bool
    /// Goes to the end; true: smoothly.
    let go: (Bool) -> Void
    @State private var away = false

    /// The person's hand is on it (or it's still gliding from it).
    @State private var byHand = false
    @State private var now = Now()

    /// How far the end is. Kept outside the view's state, so scrolling doesn't draw it again.
    private final class Now {
        var left: CGFloat = 0
        var queued = false
        /// Corrections in a row that haven't reached the end.
        var tries = 0
    }

    /// Goes to the end after this layout pass, never during it: a scroll view moved from inside its
    /// own layout asks for another pass, and macOS ends the app if that goes on. A page that can't
    /// reach its end after a few tries is left alone until it does, or the person scrolls.
    private func catchUp() {
        guard !now.queued, now.tries < 6 else { return }
        now.queued = true
        DispatchQueue.main.async {
            now.queued = false
            guard follows, !byHand, now.left > 2 else { return }
            now.tries += 1
            go(false)
        }
    }

    func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content
                .defaultScrollAnchor(.bottom, for: .initialOffset)
                .defaultScrollAnchor(.top, for: .sizeChanges)
                .onChange(of: chat.openSteps) { settle() }
                .onChange(of: chat.entries.count) { now.tries = 0; if follows { catchUp() } }
                .onScrollPhaseChange { _, phase in byHand = [.tracking, .interacting, .decelerating].contains(phase) }
                .onScrollGeometryChange(for: CGFloat.self) { ($0.contentSize.height - $0.visibleRect.maxY).rounded() } action: { _, left in
                    now.left = left
                    if left <= 2 || byHand { now.tries = 0 }
                    guard !DebugDriver.holdsChatScroll, Date() > chat.staysPutUntil else { return }
                    // Only the person's own scrolling decides whether to follow; anything else that
                    // moves the end away (new rows, a row settling into its real height) is caught up with.
                    if byHand { follows = left < 40 } else if follows, left > 2 { catchUp() }
                    away = !follows && left > 240
                }
                .overlay(alignment: .bottom) {
                    if away {
                        Button { follows = true; go(true) } label: {
                            Image(systemName: "arrow.down").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.inkSecondary)
                                .frame(width: 30, height: 30).background(Theme.bubble, in: Circle())
                                .overlay(Circle().strokeBorder(Theme.line, lineWidth: 1)).contentShape(Circle())
                        }
                        .buttonStyle(.plain).padding(.bottom, 12).help("Newest message").accessibilityLabel("Go to the newest message")
                        .transition(.opacity)
                    }
                }
                .animation(.easeOut(duration: 0.15), value: away)
        } else {
            content.defaultScrollAnchor(.bottom).onChange(of: chat.entries.count) { _, _ in if follows { go(true) } }
        }
    }

    /// Opening a step makes the page longer, and what was clicked stays where it is. Afterwards,
    /// still at the end or not decides whether to go on following.
    private func settle() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            guard Date() > chat.staysPutUntil else { return }
            follows = now.left < 40
            away = !follows && now.left > 240
        }
    }
}

