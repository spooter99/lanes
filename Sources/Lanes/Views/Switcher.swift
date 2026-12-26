import SwiftUI
import AppKit
import LanesCore

/// ⌃Tab: goes back to the conversation used before this one, and further with each press while ⌃ is
/// held, as ⌘Tab does with apps. A quick press only goes there; held, a small list says where to.
@MainActor
@Observable
final class Switcher {
    static let shared = Switcher()
    /// The conversations to step through, and the one it's on.
    private(set) var ids: [UUID] = []
    private(set) var at = 0
    /// The list shows.
    private(set) var isShown = false
    @ObservationIgnored private var used = RecentlyUsed()
    @ObservationIgnored private var showing: Task<Void, Never>?
    /// The list holds this many. Anything older is quicker to find with ⌘K.
    static let most = 9

    var isStepping: Bool { !ids.isEmpty }

    /// Notes what's open now, and that it has been looked at.
    func follow(_ model: AppModel) {
        guard let id = current(model) else { return }
        used.visit(id)
    }

    private func current(_ model: AppModel) -> UUID? {
        model.selectedSessions.first { $0 == model.filledPane } ?? model.selectedSessions.first { $0 == model.focusedPane } ?? model.selectedSessions.last
    }

    func step(_ by: Int, _ model: AppModel) {
        if ids.isEmpty {
            let all = model.records.filter { model.whose($0) != nil }.sorted { model.lastActive($0) > model.lastActive($1) }.map(\.id)
            let open = current(model)
            // Several panes: the others come right after this one.
            let order = used.order(all).filter { $0 != open }
            ids = Array(((open.map { [$0] } ?? []) + order).prefix(Self.most))
            guard ids.count > (open == nil ? 0 : 1) else { ids = []; return }
            at = open == nil && by > 0 ? -1 : 0
            showing = Task {
                try? await Task.sleep(nanoseconds: 160_000_000)
                if !Task.isCancelled { isShown = true }
            }
        }
        at = ((at + by) % ids.count + ids.count) % ids.count
    }

    /// ⌃ was let go, or one was clicked.
    func finish(_ model: AppModel, choosing id: UUID? = nil) {
        let chosen = id ?? (ids.indices.contains(at) ? ids[at] : nil)
        cancel()
        if let chosen, chosen != current(model) || model.settingsPart != nil { model.goTo(chosen) }
    }

    func cancel() {
        showing?.cancel()
        ids = []
        at = 0
        isShown = false
    }
}

/// Follows what's opened in the main window, listens for ⌃Tab, and shows its list.
struct SwitcherLayer: ViewModifier {
    @Environment(AppModel.self) private var model
    @State private var switcher = Switcher.shared

    func body(content: Content) -> some View {
        content
            .overlay { if switcher.isShown { SwitcherList().transition(.identity) } }
            .background(SwitcherKeys())
            .onChange(of: model.selectedSessions, initial: true) { old, new in
                model.opened(new.filter { !old.contains($0) })
                switcher.follow(model)
            }
            .onChange(of: model.focusedPane) { _, _ in switcher.follow(model) }
            .onChange(of: model.filledPane) { _, _ in switcher.follow(model) }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in switcher.cancel() }
    }
}

private struct SwitcherList: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.lanesGlass) private var glass
    @State private var switcher = Switcher.shared

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        VStack(spacing: 0) {
            ForEach(Array(switcher.ids.enumerated()), id: \.element) { index, id in
                let record = model.record(id), mark = model.mark(id, record: record), on = index == switcher.at
                let folder = record.map { model.placeName($0.folder) } ?? "", title = model.title(of: id)
                HStack(spacing: 10) {
                    if let whose = model.whose(record) { WhoseSign(whose: whose).frame(width: model.makersShown.isEmpty ? nil : 12) }
                    if model.isTerminal(id) { Image(systemName: "apple.terminal").font(.system(size: 11)).foregroundStyle(Theme.inkTertiary) }
                    Text(title).foregroundStyle(Theme.ink).truncationMode(.tail)
                    if folder != title { Text(StartCopyMenu.short(folder)).foregroundStyle(Theme.inkTertiary).fixedSize() }
                    Spacer(minLength: 8)
                    if mark != .none { MarkIcon(mark: mark, maker: model.maker(of: id)) }
                }
                .font(.system(size: 13)).lineLimit(1)
                .padding(.horizontal, 12).frame(height: 34)
                .background(on ? AnyShapeStyle(Theme.selected) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
                .contentShape(Rectangle())
                .onTapGesture { switcher.finish(model, choosing: id) }
                .accessibilityElement(children: .combine).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
            }
        }
        .padding(8)
        .background(Theme.surface)
        .background { if glass { Rectangle().fill(.regularMaterial) } }
        .clipShape(shape)
        .overlay(shape.strokeBorder(Theme.line, lineWidth: 1))
        .background { shape.fill(.black.opacity(0.4)).shadow(color: .black.opacity(colorScheme == .dark ? 0.6 : 0.22), radius: 32, y: 14) }
        .frame(maxWidth: 440).padding(24)
        .accessibilityElement(children: .contain).accessibilityLabel("Recent conversations")
    }
}

/// ⌃Tab and ⌃⇧Tab (and ⇧⌘[ and ⇧⌘], as in Claude's app), before a terminal or a text field takes them.
private struct SwitcherKeys: NSViewRepresentable {
    @Environment(AppModel.self) private var model

    func makeNSView(context: Context) -> Listener { Listener(model) }
    func updateNSView(_ view: Listener, context: Context) {}

    final class Listener: NSView {
        private let model: AppModel
        private var monitor: Any?

        init(_ model: AppModel) {
            self.model = model
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { fatalError("not used") }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in self?.take(event) == true ? nil : event }
        }

        /// True when the key was for this.
        private func take(_ event: NSEvent) -> Bool {
            let switcher = Switcher.shared, held = event.modifierFlags.intersection([.command, .control, .option, .shift])
            if event.type == .flagsChanged {
                if switcher.isStepping, !held.contains(.control) { switcher.finish(model) }
                return false
            }
            guard let window, event.window === window, window.attachedSheet == nil, !model.showPalette, model.settingsPart == nil else { return false }
            // By place on the keyboard, so it's the same in every language.
            switch (event.keyCode, held) {
            case (48, [.control]): switcher.step(1, model)
            case (48, [.control, .shift]): switcher.step(-1, model)
            case (53, _) where switcher.isStepping: switcher.cancel()
            case (33, [.command, .shift]): model.openNeighbour(-1)
            case (30, [.command, .shift]): model.openNeighbour(1)
            default: return false
            }
            return true
        }
    }
}
