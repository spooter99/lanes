import SwiftUI
import AppKit

extension EnvironmentValues {
    /// The room a bar leaves at its start for the window's buttons (and the sidebar's), when it's
    /// the one beside them.
    @Entry var barInset: CGFloat = 0
}

/// The window has no title bar (`.windowStyle(.hiddenTitleBar)`): the bars along the top of the
/// sidebar and of the panes take its place. This puts the window's red, yellow and green buttons
/// level with them, and keeps them there: macOS moves them back whenever it lays the window out.
struct WindowChrome: NSViewRepresentable {
    /// Full screen has no such buttons, so the bars start at the edge.
    @Binding var fullScreen: Bool

    /// The room the buttons take, from the window's edge.
    static let buttonsWidth: CGFloat = 78
    static let buttonsStart: CGFloat = 13

    func makeNSView(context: Context) -> NSView { Keeper(chrome: self) }
    func updateNSView(_ view: NSView, context: Context) { (view as? Keeper)?.chrome = self }

    private final class Keeper: NSView {
        var chrome: WindowChrome
        private var watches: [NSObjectProtocol] = []
        private var placing = false
        private var checkingAgain = false

        init(chrome: WindowChrome) {
            self.chrome = chrome
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { fatalError("not used") }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            watches.forEach(NotificationCenter.default.removeObserver)
            watches = []
            guard let window else { return }
            window.titlebarSeparatorStyle = .none
            window.isMovableByWindowBackground = false
            func watch(_ name: Notification.Name, _ object: Any?, _ run: @escaping @MainActor () -> Void) {
                watches.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: nil) { _ in
                    MainActor.assumeIsolated { run() }
                })
            }
            for button in buttons {
                button.postsFrameChangedNotifications = true
                watch(NSView.frameDidChangeNotification, button) { [weak self] in self?.place() }
            }
            watch(NSWindow.didResizeNotification, window) { [weak self] in self?.place() }
            watch(NSWindow.didUpdateNotification, window) { [weak self] in self?.place() }
            watch(NSWindow.willEnterFullScreenNotification, window) { [weak self] in self?.chrome.fullScreen = true }
            watch(NSWindow.willExitFullScreenNotification, window) { [weak self] in self?.chrome.fullScreen = false }
            watch(NSWindow.didExitFullScreenNotification, window) { [weak self] in self?.place() }
            place()
        }

        private var buttons: [NSButton] {
            [.closeButton, .miniaturizeButton, .zoomButton].compactMap { window?.standardWindowButton($0) }
        }

        private func place() {
            guard !placing, let window, !window.styleMask.contains(.fullScreen) else { return }
            placing = true
            defer { placing = false }
            for (index, button) in buttons.enumerated() {
                guard let bar = button.superview else { continue }
                let y = bar.isFlipped ? Theme.barHeight / 2 - button.frame.height / 2
                    : bar.bounds.height - Theme.barHeight / 2 - button.frame.height / 2
                let origin = NSPoint(x: WindowChrome.buttonsStart + CGFloat(index) * 20, y: y)
                guard button.frame.origin != origin else { continue }
                button.setFrameOrigin(origin)
                // macOS may be in the middle of moving this very button: look again when it's done.
                guard !checkingAgain else { continue }
                checkingAgain = true
                DispatchQueue.main.async { [weak self] in self?.checkingAgain = false; self?.place() }
            }
        }
    }
}

/// The empty parts of a bar: drag them to move the window. A double click does what it does on any
/// title bar (System Settings > Desktop & Dock), unless the bar has a use of its own for it.
struct WindowDragArea: NSViewRepresentable {
    var onClick: (() -> Void)?
    var onDoubleClick: (() -> Void)?

    func makeNSView(context: Context) -> NSView { Area(self) }
    func updateNSView(_ view: NSView, context: Context) { (view as? Area)?.area = self }

    private final class Area: NSView {
        var area: WindowDragArea

        init(_ area: WindowDragArea) {
            self.area = area
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { fatalError("not used") }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                if let double = area.onDoubleClick { double() } else { titleBarDoubleClick() }
                return
            }
            area.onClick?()
            window?.performDrag(with: event)
        }

        private func titleBarDoubleClick() {
            switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
            case "None": break
            case "Minimize": window?.performMiniaturize(nil)
            default: window?.performZoom(nil)
            }
        }
    }
}

/// A surface's colour fading to nothing, downwards, over what scrolls away under it.
struct Fade: View {
    let color: Theme.Adaptive
    let height: CGFloat
    @Environment(\.self) private var environment

    var body: some View {
        let solid = color.resolve(in: environment)
        LinearGradient(colors: [solid, solid.opacity(0)], startPoint: .top, endPoint: .bottom)
            .frame(height: height).allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// A small icon button in a bar: quiet until the pointer is on it, filled while what it opens is open.
struct BarButtonStyle: ButtonStyle {
    var on = false
    var size = CGSize(width: 28, height: 28)

    func makeBody(configuration: Configuration) -> some View { Styled(configuration: configuration, on: on, size: size) }

    private struct Styled: View {
        let configuration: Configuration
        let on: Bool
        let size: CGSize
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        var body: some View {
            configuration.label
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(hovering || on ? AnyShapeStyle(Theme.ink) : AnyShapeStyle(Theme.inkSecondary))
                .padding(.horizontal, 6)
                .frame(minWidth: size.width, minHeight: size.height, maxHeight: size.height)
                .background(on ? AnyShapeStyle(Theme.selected) : hovering && isEnabled ? AnyShapeStyle(Theme.hover) : AnyShapeStyle(.clear),
                            in: RoundedRectangle(cornerRadius: size.height > 24 ? Theme.smallRadius : 6, style: .continuous))
                .opacity(isEnabled ? configuration.isPressed ? 0.7 : 1 : 0.4)
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
        }
    }
}

/// Knows while one of Lanes' menus is open.
@MainActor
private final class MenuWatch {
    static let shared = MenuWatch()
    private(set) var isOpen = false
    private var waiting: [() -> Void] = []

    private init() {
        let center = NotificationCenter.default
        _ = center.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { _ in
            MainActor.assumeIsolated { MenuWatch.shared.isOpen = true }
        }
        _ = center.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: nil) { _ in
            // A moment later: the choice is carried out after the menu closes.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                MenuWatch.shared.isOpen = false
                let waiting = MenuWatch.shared.waiting
                MenuWatch.shared.waiting = []
                waiting.forEach { $0() }
            }
        }
    }

    func whenClosed(_ run: @escaping () -> Void) { if isOpen { waiting.append(run) } else { run() } }
}

extension View {
    /// Like `onHover`, but it holds while a menu is open: buttons that show under the pointer
    /// mustn't go away under the menu they opened.
    func onHoverHoldingMenus(_ hovering: Binding<Bool>) -> some View {
        onHover { inside in
            if inside { _ = MenuWatch.shared; hovering.wrappedValue = true } else { MenuWatch.shared.whenClosed { hovering.wrappedValue = false } }
        }
    }

    /// The pointer for dragging an edge.
    @ViewBuilder func resizePointer(columns: Bool) -> some View {
        if #available(macOS 15, *) {
            pointerStyle(columns ? .columnResize : .rowResize)
        } else {
            onHover { $0 ? (columns ? NSCursor.resizeLeftRight : .resizeUpDown).push() : NSCursor.pop() }
        }
    }
}
