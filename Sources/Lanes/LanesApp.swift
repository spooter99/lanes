import SwiftUI
import AppKit
import LanesCore

@main
struct LanesApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel.shared

    var body: some Scene {
        Window("Lanes", id: "main") {
            MainView()
                .modifier(LanesLook())
                .environment(model)
                .frame(minWidth: model.sidebarShown ? 720 : 440, minHeight: 460)
                .background { BiggerTextKey(model: model) }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1240, height: 780)
        .commands { LanesCommands(model: model) }

        WindowGroup("Session", id: "session", for: UUID.self) { $id in
            if let id {
                SessionWindow(sessionId: id)
                    .modifier(LanesLook())
                    .environment(model)
                    .frame(minWidth: 420, minHeight: 360)
                    .background { BiggerTextKey(model: model) }
            }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1000, height: 680)

        Window("Report a Problem", id: "problem") {
            ProblemReportView()
                .modifier(LanesLook(window: false))
                .environment(model)
        }
        .windowResizability(.contentSize)
        .commandsRemoved()

        MenuBarExtra {
            MenuBarView()
                .modifier(LanesLook(window: false))
                .environment(model)
        } label: {
            MenuBarLabel().environment(model)
        }
        .menuBarExtraStyle(.window)
    }
}

/// ⌘= is ⌘+ without Shift: the menu's own shortcut only hears it with.
private struct BiggerTextKey: View {
    let model: AppModel

    var body: some View {
        Button("Bigger Text") { model.zoom(by: 1) }.keyboardShortcut("=", modifiers: [.command])
            .opacity(0).allowsHitTesting(false).focusable(false).accessibilityHidden(true)
    }
}

/// The menu bar's icon. It's always there, so it's also what can open the main window.
private struct MenuBarLabel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let count = model.waiting.count, onDock = model.preferences.dockBadge ? count : 0
        HStack(spacing: 3) {
            Image(nsImage: MenuBarIcon.image)
            if count > 0 { Text("\(count)").monospacedDigit() }
        }
            .accessibilityLabel(count == 0 ? "Lanes" : "Lanes, \(count) waiting for you")
            .onChange(of: onDock, initial: true) { _, count in NSApp.dockTile.badgeLabel = count == 0 ? nil : "\(count)" }
            .onAppear {
                model.openMainWindow = { openWindow(id: "main") }
                model.openSessionWindow = { openWindow(id: "session", value: $0) }
            }
    }
}

/// Starts Lanes once, keeps it running when its windows close, and asks before
/// quitting stops sessions (but never blocks a logout or restart).
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var powerOffNoticeAt: Date?

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Sessions are restored by Lanes itself (Resume); macOS restoring windows would
        // reopen session windows with nothing behind them. Set in Lanes' own defaults, which
        // win over the system-wide "Close windows when quitting an application" choice.
        UserDefaults.standard.set(false, forKey: "NSQuitAlwaysKeepsWindows")
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willPowerOffNotification,
                                                          object: nil, queue: .main) { [weak self] _ in
            self?.powerOffNoticeAt = Date()
        }
    }

    /// True while macOS logs out, restarts or shuts down: then Lanes quits without asking.
    /// The quit event says why. The power-off notice is a fallback that expires, because
    /// another app can cancel the logout.
    private var systemIsEndingSession: Bool {
        if let at = powerOffNoticeAt, Date().timeIntervalSince(at) < 60 { return true }
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventClass == AEEventClass(kCoreEventClass), event.eventID == AEEventID(kAEQuitApplication),
              let reason = event.attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason))?.enumCodeValue else { return false }
        let systemReasons: Set<OSType> = [OSType(kAELogOut), OSType(kAEReallyLogOut), OSType(kAEShowRestartDialog),
                                          OSType(kAEShowShutdownDialog), OSType(kAERestart), OSType(kAEShutDown)]
        return systemReasons.contains(reason)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            let model = AppModel.shared
            // The Dock can go on showing an older version's icon for a long time after an update.
            if let icon = Bundle.main.url(forResource: "AppIcon", withExtension: "icns").flatMap({ NSImage(contentsOf: $0) }) { NSApp.applicationIconImage = icon }
            DebugSupport.shared.start()
            DebugDriver.shared.start(model: model)
            Task { await model.bootstrap() }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let model = MainActor.assumeIsolated { AppModel.shared }
        // Asked again while the sessions are ending: it's on its way.
        if MainActor.assumeIsolated({ model.isQuitting }) { return .terminateLater }
        let kept = MainActor.assumeIsolated { model.runningClaudeSessions.filter(\.isKept).count }
        let running = MainActor.assumeIsolated { model.runningClaudeSessions.count } - kept
        let terminals = MainActor.assumeIsolated { model.runningTerminals.count }
        if running + terminals > 0 && !systemIsEndingSession {
            let alert = NSAlert()
            let (message, information) = Self.quitQuestion(sessions: running, terminals: terminals)
            alert.messageText = message
            alert.informativeText = information
            alert.addButton(withTitle: "Quit")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return .terminateCancel }
        }
        // Kept sessions go on, unless the person holds Option while quitting.
        let stopKept = NSEvent.modifierFlags.contains(.option) && kept > 0
        let limit: TimeInterval = systemIsEndingSession ? 4 : 10
        MainActor.assumeIsolated { model.prepareToQuit(stopKept: stopKept) }
        Task { @MainActor in
            await model.finishQuitting(limit: limit)
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    /// What quitting asks, for the conversations and terminals that are running.
    static func quitQuestion(sessions: Int, terminals: Int) -> (message: String, information: String) {
        let sessionText = sessions == 1 ? "1 session" : "\(sessions) sessions"
        let terminalText = terminals == 1 ? "1 terminal" : "\(terminals) terminals"
        if terminals == 0 {
            return ("Quit Lanes and stop \(sessionText)?",
                    "Claude Code saves each conversation, and Lanes offers to resume them when it opens again. Closing the window instead keeps them running.")
        }
        if sessions == 0 {
            return terminals == 1
                ? ("Quit Lanes and stop 1 terminal?",
                   "Whatever runs in it stops. Next time Lanes opens, it offers to open the terminal again in the same folder. Closing the window instead keeps it running.")
                : ("Quit Lanes and stop \(terminalText)?",
                   "Whatever runs in them stops. Next time Lanes opens, it offers to open them again in the same folders. Closing the window instead keeps them running.")
        }
        return ("Quit Lanes and stop \(sessionText) and \(terminalText)?",
                "Claude Code saves each conversation; whatever runs in the terminals stops. Next time Lanes opens, it offers to resume them all. Closing the window instead keeps them running.")
    }
}

/// Keyboard shortcuts in the menu bar.
struct LanesCommands: Commands {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    /// In the file beside the chat when the cursor is there, else in the chat or the terminal.
    private func find(_ action: NSFindPanelAction) {
        if model.settingsPart != nil { model.settingsFinds += 1; return }
        var view = NSApp.keyWindow?.firstResponder as? NSView
        while let current = view {
            if let text = (current as? NSScrollView)?.documentView as? NSTextView, text.usesFindBar {
                let item = NSMenuItem()
                item.tag = Int(action.rawValue)
                text.performFindPanelAction(item)
                return
            }
            view = current.superview
        }
        if let id = model.focusedSession, model.showsChat(id) {
            switch action {
            case .next: model.chat(id).find(1)
            case .previous: model.chat(id).find(-1)
            default: model.chat(id).startFinding()
            }
            return
        }
        model.focusedTerminal?.find(action)
    }

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { model.openSettings() }.keyboardShortcut(",", modifiers: [.command])
        }
        CommandGroup(after: .newItem) {
            Button("New Session…") {
                model.pendingNewSession = true
                openWindow(id: "main")
            }
            .keyboardShortcut("n", modifiers: [.command])
            Button("Add Account…") {
                model.pendingAddAccount = true
                openWindow(id: "main")
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .saveItem) {
            // Settings closes first, then one of several panes (its session goes on), then the window.
            Button("Close") {
                if model.settingsPart != nil, NSApp.keyWindow?.identifier?.rawValue.hasPrefix("main") == true { model.settingsPart = nil } else if let pane = model.paneToClose(in: NSApp.keyWindow) { model.closeTab(pane) } else { NSApp.keyWindow?.performClose(nil) }
            }
            .keyboardShortcut("w", modifiers: [.command])
        }
        CommandGroup(after: .windowArrangement) {
            Button("Show Lanes") { openWindow(id: "main") }
                .keyboardShortcut("0", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .help) {
            Button("Keyboard Shortcuts") { model.openSettings(.keyboard) }.keyboardShortcut("/", modifiers: [.command])
            Button("Report a Problem…") { openWindow(id: "problem") }
            Button("What Lanes Touches, and Never Does") { NSWorkspace.shared.open(URL(string: "https://github.com/\(AppModel.repository)/blob/main/docs/TRUST.md")!) }
        }
        CommandGroup(after: .textEditing) {
            Divider()
            Button("Find…") { find(.showFindPanel) }
                .keyboardShortcut("f", modifiers: [.command])
            Button("Find Next") { find(.next) }
                .keyboardShortcut("g", modifiers: [.command])
            Button("Find Previous") { find(.previous) }
                .keyboardShortcut("g", modifiers: [.command, .shift])
        }
        CommandGroup(before: .toolbar) {
            Button(model.sidebarShown ? "Hide Sidebar" : "Show Sidebar") { withAnimation(.easeOut(duration: 0.18)) { model.sidebarShown.toggle() } }
                .keyboardShortcut("s", modifiers: [.command, .control])
            Button("Go To Anything…") { openWindow(id: "main"); model.showPalette.toggle() }
                .keyboardShortcut("k", modifiers: [.command])
            Button("Next That Needs You") { model.openNextWaiting() }
                .keyboardShortcut("j", modifiers: [.command])
            Button("Previous Conversation") { model.openNeighbour(-1) }
                .keyboardShortcut(.upArrow, modifiers: [.command, .option])
            Button("Next Conversation") { model.openNeighbour(1) }
                .keyboardShortcut(.downArrow, modifiers: [.command, .option])
            Button("Last Used Conversation") { Switcher.shared.step(1, model); Switcher.shared.finish(model) }
                .keyboardShortcut(.tab, modifiers: [.control])
            Menu("Group and Sort Conversations") { ArrangementChoices(model: model) }
            Menu("Go to Pane") {
                ForEach(1...8, id: \.self) { n in
                    Button("Pane \(n)") { model.focusPane(n - 1) }.keyboardShortcut(KeyEquivalent(Character("\(n)")), modifiers: [.command])
                }
            }
            Divider()
            Button("Conversation Details") { if let id = model.focusedSession { BarState.shared.details = BarState.shared.details == id ? nil : id } }
                .keyboardShortcut("i", modifiers: [.command])
            Button("Switch Between Chat and Terminal") { if let id = model.focusedSession { model.toggleChat(id) } }
                .keyboardShortcut("t", modifiers: [.command, .option]).disabled(model.settingsPart != nil)
            Button("Ask on the Side…") { if let id = model.focusedSession, model.showsChat(id) { model.askOnTheSide("", in: id) } }
                .keyboardShortcut(";", modifiers: [.command])
            Divider()
            Button("Bigger Text") { model.zoom(by: 1) }
                .keyboardShortcut("+", modifiers: [.command])
            Button("Smaller Text") { model.zoom(by: -1) }
                .keyboardShortcut("-", modifiers: [.command])
            Button("Usual Text Size") { model.zoom(by: nil) }
                .keyboardShortcut("0", modifiers: [.command])
            Divider()
        }
    }
}

/// The menu-bar icon: three lanes, drawn as a template image so it follows the menu bar's colour.
enum MenuBarIcon {
    static let image: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            let path = NSBezierPath()
            let bottom: CGFloat = 2.5, top: CGFloat = 15.5
            let bottomEdges: [CGFloat] = [2, 6.6, 11.4, 16]
            let topEdges: [CGFloat] = [7.4, 8.8, 9.2, 10.6]
            for i in 0..<3 {
                let gapB: CGFloat = 0.7, gapT: CGFloat = 0.25
                path.move(to: NSPoint(x: bottomEdges[i] + gapB, y: bottom))
                path.line(to: NSPoint(x: bottomEdges[i + 1] - gapB, y: bottom))
                path.line(to: NSPoint(x: topEdges[i + 1] - gapT, y: top))
                path.line(to: NSPoint(x: topEdges[i] + gapT, y: top))
                path.close()
            }
            NSColor.black.setFill()
            path.fill()
            return true
        }
        image.isTemplate = true
        return image
    }()
}
