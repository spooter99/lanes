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
        // Another maker's agent picks up where it was by itself, so only its work under way is worth asking about.
        let agents = MainActor.assumeIsolated { let working = Set(model.agentsWorking.map(\.maker)); return Maker.others.filter(working.contains) }
        if running + terminals + agents.count > 0 && !systemIsEndingSession {
            let alert = NSAlert()
            let (message, information) = Self.quitQuestion(sessions: running, terminals: terminals, agents: agents)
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

    /// What quitting asks, for the conversations and terminals that are running, and the other agents at work.
    static func quitQuestion(sessions: Int, terminals: Int, agents: [Maker] = []) -> (message: String, information: String) {
        guard !agents.isEmpty else { return quitQuestion(sessions: sessions, terminals: terminals) }
        let names = agents.map(\.name).formatted(.list(type: .and).locale(Locale(identifier: "en"))), one = agents.count == 1
        let stops = "\(one ? "stops" : "stop") in the middle, and \(one ? "goes" : "go") on from there when you write again."
        guard sessions + terminals > 0 else {
            return ("Quit Lanes while \(names) \(one ? "is" : "are") working?", "\(one ? "It" : "They") \(stops) Closing the window instead keeps \(one ? "it" : "them") working.")
        }
        let rest = quitQuestion(sessions: sessions, terminals: terminals)
        return (rest.message, "\(names) \(one ? "is" : "are") working too: \(one ? "it" : "they") \(stops)\n\n\(rest.information)")
    }

    private static func quitQuestion(sessions: Int, terminals: Int) -> (message: String, information: String) {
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
            Button("New Project…") { model.makeProject() }.keyboardShortcut("n", modifiers: [.command, .option])
            Button("New Chat in This Project") { if let project = model.shownProject { model.newChat(in: project.id) } }
                .keyboardShortcut("n", modifiers: [.command, .control]).disabled(model.shownProject.map { $0.paused || $0.archived } ?? true)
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
            Button("Projects") { openWindow(id: "main"); model.openPage(.projects) }
                .keyboardShortcut("p", modifiers: [.command, .option])
            Button("In This Chat") { model.toggleInside() }
                .keyboardShortcut("i", modifiers: [.command, .option]).disabled(model.focusedSession == nil)
            Button("Project Overview") { if let project = model.shownProject { model.host(of: project).toggleOverview() } }
                .keyboardShortcut("o", modifiers: [.command, .option]).disabled(model.shownProject == nil)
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
            Button("Choose the Agent and Model…") { if let id = model.focusedSession { model.chooseAgent(id) } }
                .keyboardShortcut("m", modifiers: [.command, .option]).disabled(model.settingsPart != nil)
            Button("Compare Results") { if let run = model.togetherShown { if model.together.comparing == run.id { model.showTogether(run.id) } else { model.compare(run.id) } } }
                .keyboardShortcut("c", modifiers: [.command, .control]).disabled(model.settingsPart != nil || model.togetherShown == nil)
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

/// The menu bar's icon: the app's own, in one colour, as a template image so it follows the menu bar's.
/// Three lanes round one window, on whole points so it's sharp on every display.
enum MenuBarIcon {
    static let image: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            /// Everything above and right of a line that comes down, turns and goes off to the right.
            func inside(_ edge: CGFloat, _ radius: CGFloat) -> NSBezierPath {
                let path = NSBezierPath(), far: CGFloat = 40
                path.move(to: NSPoint(x: edge, y: far))
                path.appendArc(from: NSPoint(x: edge, y: edge), to: NSPoint(x: far, y: edge), radius: radius)
                path.line(to: NSPoint(x: far, y: edge))
                path.line(to: NSPoint(x: far, y: far))
                path.close()
                return path
            }
            NSBezierPath(cgPath: RoundedRectangle(cornerRadius: 4, style: .continuous).path(in: CGRect(x: 1, y: 1, width: 16, height: 16)).cgPath).addClip()
            NSColor.black.setFill()
            for (from, to) in [(inside(-20, 1), inside(4, 7.5)), (inside(5, 6.5), inside(7, 4.5)), (inside(8, 3.5), inside(10, 1.8))] {
                from.append(to)
                from.windingRule = .evenOdd
                from.fill()
            }
            inside(11, 1).fill()
            return true
        }
        image.isTemplate = true
        return image
    }()
}
