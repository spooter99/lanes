import SwiftUI
import AppKit
import LanesCore

extension Preferences.ChatDetail {
    var title: String {
        switch self {
        case .summary: "Summary"
        case .normal: "Normal"
        case .verbose: "Everything"
        }
    }

    var what: String {
        switch self {
        case .summary: "What's said, and what came of it"
        case .normal: "The steps too, a line each"
        case .verbose: "Every step open, with its output"
        }
    }
}

/// How much of Claude's work the chats show, in a conversation's menu. ⌃O goes to the next.
struct ChatDetailMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Menu("Chat Shows") {
            ForEach(Preferences.ChatDetail.allCases, id: \.self) { detail in
                Toggle(isOn: Binding(get: { model.preferences.chatDetail == detail }, set: { _ in model.showDetail(detail) })) {
                    Text(detail.title)
                    Text(detail.what)
                }
            }
            Divider()
            Text("⌃O goes to the next")
        }
    }
}

extension AppModel {
    func showDetail(_ detail: Preferences.ChatDetail) {
        guard detail != preferences.chatDetail else { return }
        // What was opened or closed by hand says nothing about how the rest should look now.
        for chat in chats.values { chat.openSteps = [] }
        updatePreferences { $0.chatDetail = detail }
    }
}

extension ChatStore {
    /// Whether a step shows what it did: one that was clicked is the other way round from the rest.
    func isOpen(_ step: String, _ detail: Preferences.ChatDetail) -> Bool { openSteps.contains(step) != (detail == .verbose) }
}

/// Where each row is on the page, so what's being read can stay put when the rows change their height.
/// Outside the view's state: nothing is drawn again for it.
@MainActor
final class RowPlaces {
    var tops: [String: CGFloat] = [:]
    weak var scroll: NSScrollView?
    private var held: (id: String, below: CGFloat)?

    nonisolated static let space = "chat.page"

    /// Remembers what's at the top of the view.
    func hold(_ ids: [String]) {
        guard let top = scroll?.contentView.bounds.minY else { held = nil; return }
        let known = ids.compactMap { id in tops[id].map { (id: id, below: $0 - top) } }
        // The first row that starts in view, or the one that goes across it.
        held = known.first { $0.below >= 0 } ?? known.last
    }

    /// Puts it back where it was. Rows settle over a pass or two, so this is done again after each.
    func restore() {
        for delay in [0, 0.05, 0.15] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, let held, let top = tops[held.id], let scroll, let page = scroll.documentView else { return }
                let most = max(0, page.frame.height - scroll.contentView.bounds.height), y = min(most, max(0, top - held.below))
                guard abs(y - scroll.contentView.bounds.minY) > 0.5 else { return }
                scroll.contentView.scroll(to: NSPoint(x: scroll.contentView.bounds.minX, y: y))
                scroll.reflectScrolledClipView(scroll.contentView)
            }
        }
    }
}

/// Finds the scroll view a page is in.
struct ScrollFinder: NSViewRepresentable {
    let found: (NSScrollView?) -> Void

    func makeNSView(context: Context) -> Finder { Finder(found) }
    func updateNSView(_ view: Finder, context: Context) {}

    final class Finder: NSView {
        private let found: (NSScrollView?) -> Void
        init(_ found: @escaping (NSScrollView?) -> Void) { self.found = found; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError("not used") }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window != nil { found(enclosingScrollView) } }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
