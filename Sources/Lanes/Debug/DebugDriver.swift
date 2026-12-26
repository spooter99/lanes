import AppKit
import SwiftUI
import LanesCore

/// Drives and inspects the app model for tests, without the screen. OFF unless
/// Lanes starts with these variables (see AGENTS.md):
///
///   LANES_DEBUG_STATE_FILE   Lanes writes its state there as JSON every 1.5 s: accounts, sign-in,
///                            sessions, tabs, banner. No secrets: emails are reduced to their domain.
///   LANES_DEBUG_TERMINAL_TEXT=1  also writes `terminal-<name>.txt` next to it with each terminal's
///                            text (never the sign-in terminal's).
///   LANES_DEBUG_ACTION_FILE  Lanes runs the actions in this file, one per line, then empties it:
///                              addAccount name=Work color=teal folder=new|standard|/path [share=none] [browser=com.apple.Safari]
///                              removeAccount account=Work   (Remove from Lanes: keeps its folder and sign-in)
///                              newSession account=Work folder=/path name=Demo [rc=0] [earlier=1]
///                              newTerminal account=Work folder=/path [name=Demo]   (a terminal, as New session > Terminal)
///                              newSessionPage [account=Work] [earlier=1] [terminal=1]   (opens the page, as the sidebar and menus do)
///                              openShell account=Work   (one of Lanes' own shells, in the home folder)
///                              signIn account=Work
///                              select account=Work | select session=Demo
///                              stop session=Demo | restart session=Demo | forget session=Demo
///                              resume session=Demo   (as its Resume button: only explains if it's open elsewhere)
///                              resumeAll   (the Resume bar's button)
///                              type session=Demo text=hello\r     (\r, \n, \e and \t are understood)
///                              render [folder=/path]   (the Resume sheet shows that folder)
///                              fakeSignIn account=Work [plan=Max] [used5h=38] [used7d=12]   (pictures only)
///                              fakeActivity session=Demo state=working|permission|question|unseen|idle   (pictures only)
///                              fakeElsewhere session=Demo [resumable=1]   (open in another program too; pictures only)
///                              fakeBrowsers account=Work [remote=1] [none=1]   (connected browsers; pictures only)
///                              settings [part=general|…|none] [account=Work]   (Settings, over the main window)
///                              window show=addAccount | editAccount account=Work | signIn account=Work
///                                (that page in a window of its own, for pictures; `window` alone closes it)
///                              press key=escape|return|up|down [with=command+control]   (a key pressed in the main window)
///                              claudeScope [account=Work]   (whose settings Claude Code's parts of Settings show; alone: all accounts')
///                              select session=Demo [beside=1]   (beside: open it next to the others)
///                              sidebar shown=0|1 | fillPane session=Demo | ownWindow session=Demo | banner text=…
///                              away window=closed|hidden|back   (nobody can see it)
///                              stress seconds=50 [seed=1] | stressCheck   (everything changing at once, and whether all that was said is there: DebugStress.swift)
///                              quit   (as the menu does, without asking)
///                              pulse, timed, models times=…, churn   (how light Lanes is: DebugPulse.swift)
///                              click, pick, hover, drag, key, hit, access, use, page, window, real   (the mouse, what VoiceOver reads, true pictures: DebugMouse.swift)
///                              pref settingsSharing=1|0
///                              pref mainFolder=/path|standard   (a refused folder shows in the banner)
///                              pref appearance=system|light|dark|glass|matrix | pref detail=summary|normal|verbose
@MainActor
final class DebugDriver {
    static let shared = DebugDriver()
    weak var model: AppModel?
    private var timer: Timer?
    private var sample: NSWindow?
    private let environment = ProcessInfo.processInfo.environment

    func start(model: AppModel) {
        self.model = model
        let stateFile = environment["LANES_DEBUG_STATE_FILE"]
        let actionFile = environment["LANES_DEBUG_ACTION_FILE"]
        guard stateFile != nil || actionFile != nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { _ in
            MainActor.assumeIsolated {
                if let actionFile { DebugDriver.shared.runActions(file: actionFile) }
                if let stateFile { DebugDriver.shared.writeState(to: stateFile) }
            }
        }
    }

    // MARK: State

    private func writeState(to file: String) {
        guard let model else { return }
        func scrub(_ email: String?) -> String? { email.map { "…@" + ($0.split(separator: "@").last.map(String.init) ?? "") } }
        var claude: String
        switch model.claude {
        case .found(let i): claude = "found \(i.version)"
        case .tooOld(let i): claude = "tooOld \(i.version)"
        case .notFound: claude = "notFound"
        case nil: claude = "looking"
        }
        let accounts: [[String: Any]] = model.accounts.map { account in
            let status = model.status(account.id)
            return [
                "name": Redaction.scrub(account.name), "color": account.color.rawValue,
                "folder": model.paths.displayPath(account.folder.url(home: model.paths.home)),
                "summary": signInSummary(status).text,
                "loggedIn": status.auth?.loggedIn ?? NSNull(), "authMethod": status.auth?.authMethod ?? NSNull(),
                "plan": status.auth?.planName ?? NSNull(), "email": scrub(status.auth?.email) ?? NSNull(),
                "authError": status.authError ?? NSNull(),
                "sessionsListed": status.agents.count, "external": model.externalSessions(account.id).count,
                "sharingWaiting": model.sharingWaiting.contains(account.id),
                // Why "Remove, Sign Out and Move Folder to Trash" isn't offered, if it isn't.
                "trashBlocker": model.trashBlocker(account) ?? NSNull(),
                "sharingConflicts": model.sharingReports[account.id]?.conflicts ?? [],
                "usage5h": status.usage?.fiveHour?.usedPercent ?? NSNull(),
                "usage7d": status.usage?.sevenDay?.usedPercent ?? NSNull(),
                "browser": account.browser.displayName, "browserControl": account.browserControl,
                "leftOut": model.launchEnvironment(for: account).leftOut.map(\.name),
            ]
        }
        let terminals: [[String: Any]] = model.terminals.values.sorted { $0.name < $1.name }.map { session in
            var runState = "\(session.runState)"
            if case .exited(let code) = session.runState { runState = "exited(\(code.map(String.init) ?? "nil"))" }
            return [
                "name": session.name, "kind": "\(session.kind)",
                "account": Redaction.scrub(model.account(session.accountId)?.name ?? "-"),
                "runState": runState, "programStatus": session.programStatus?.state ?? NSNull(),
                "statusKind": session.programStatus?.kind ?? NSNull(), "pid": session.pid ?? 0,
                // Claude Code titles terminals after the conversation, which can mention an email.
                "remote": session.remoteSessionId != nil, "title": Redaction.scrub(session.title),
                // What the pane shows now: a terminal turns into a Claude session and back.
                "shows": model.isTerminal(session.id) ? "terminal" : model.showsClaude(session.id) ? "claude" : "-",
                "shellAfterClaude": model.isShellAfterClaude(session.id),
            ]
        }
        let records: [[String: Any]] = model.records.map {
            ["name": $0.name, "kind": $0.kind.rawValue, "running": $0.running, "rc": $0.remoteControl,
             "account": Redaction.scrub(model.account($0.accountId)?.name ?? "-"), "folder": model.paths.displayPath($0.folder)]
        }
        var selection = "none"
        switch model.page {
        case .home: selection = "home"
        case .newSession: selection = "newSession"
        case .schedules: selection = "schedules"
        case .remote: selection = "remote"
        case .history: selection = "history"
        case .projects: selection = "projects"
        case .project(let id): selection = "project:\(model.project(id)?.name ?? "?")"
        case .account(let id): selection = "account:\(model.account(id)?.name ?? "?")"
        }
        let state: [String: Any] = [
            "claude": claude, "shellReadFailed": model.shellReadFailed,
            "banner": model.banner.map { $0.replacingOccurrences(of: "[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+", with: "…@…",
                                                                  options: .regularExpression) } ?? NSNull(),
            "accounts": accounts, "terminals": terminals, "records": records,
            "open": model.selectedSessions.map { Redaction.scrub(model.title(of: $0)) }, "selection": selection,
            // A list, not a dictionary: two conversations can have the same name.
            "activity": model.records.map { ["title": Redaction.scrub(model.title(of: $0.id)), "state": "\(model.activity(of: $0.id))"] },
            "resumable": model.resumable.map(\.name), "loadError": model.loadError ?? NSNull(),
            "openElsewhere": model.records.filter(model.openElsewhere).map(\.name),
        ]
        if let data = try? JSONSerialization.data(withJSONObject: state, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: URL(fileURLWithPath: file), options: .atomic)
        }
        // Terminal text only with its own opt-in, and never for sign-ins (a pasted code could be there).
        guard environment["LANES_DEBUG_TERMINAL_TEXT"] == "1" else { return }
        let dir = URL(fileURLWithPath: file).deletingLastPathComponent()
        for session in model.terminals.values where !session.isSignIn {
            session.terminal.selectAll()
            let text = session.terminal.getSelection() ?? ""
            session.terminal.selectNone()
            let safeName = session.name.replacingOccurrences(of: "/", with: "-")
            try? Redaction.scrub(text).write(to: dir.appendingPathComponent("terminal-\(safeName).txt"),
                                             atomically: true, encoding: .utf8)
        }
    }

    // MARK: Rendering screens to pictures

    /// Draws the main screens with SwiftUI's ImageRenderer into `render-*.png` next to the
    /// state file, for reviewing the UI without screen recording. AppKit-backed controls
    /// (pickers, menus) may come out simplified.
    private func renderScreens(folder: URL? = nil) {
        guard let model, let stateFile = environment["LANES_DEBUG_STATE_FILE"] else { return }
        let dir = URL(fileURLWithPath: stateFile).deletingLastPathComponent()
        func render<V: View>(_ view: V, _ name: String, width: CGFloat, height: CGFloat, dark: Bool = false) {
            // In the chosen theme (Matrix shows; Glass's blur can't be drawn off screen).
            let renderer = ImageRenderer(content: view.frame(width: width, height: height).background(Theme.canvas)
                .modifier(LanesLook(window: false)).environment(model)
                .environment(\.colorScheme, dark ? .dark : .light))
            renderer.scale = 2
            if let image = renderer.nsImage, let tiff = image.tiffRepresentation,
               let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                try? png.write(to: dir.appendingPathComponent("render-\(name).png"))
            }
        }
        render(WelcomePage(onAddAccount: {}), "welcome", width: 900, height: 700)
        render(WelcomePage(onAddAccount: {}), "welcome-dark", width: 900, height: 700, dark: true)
        // First run on a Mac where Claude Code is already signed in, in Terminal (a made-up address).
        let terminalJSON = #"{"loggedIn":true,"authMethod":"claude.ai","apiProvider":"firstParty","email":"you@example.com"}"#
        if model.accounts.isEmpty, let sample = try? AuthStatus.parse(Data(terminalJSON.utf8)) {
            render(WelcomePage(onAddAccount: {}, terminalAccount: sample), "welcome-terminal", width: 900, height: 700)
            render(WelcomePage(onAddAccount: {}, terminalAccount: sample), "welcome-terminal-dark", width: 900, height: 700, dark: true)
        }
        render(MenuBarView().fixedSize(), "menubar", width: 340, height: 620)
        render(MenuBarView().fixedSize(), "menubar-dark", width: 340, height: 620, dark: true)
        for (index, account) in model.accounts.enumerated() {
            render(AccountPage(accountId: account.id, onNewSession: {}, onResumeEarlier: {}, onEdit: {}, onSignIn: {}, onRemove: {}),
                   "account-\(index + 1)", width: 900, height: 1450)
            render(AccountPage(accountId: account.id, onNewSession: {}, onResumeEarlier: {}, onEdit: {}, onSignIn: {}, onRemove: {}),
                   "account-\(index + 1)-dark", width: 900, height: 1450, dark: true)
        }
        // The first account's page again with its Settings open.
        if let first = model.accounts.first {
            render(AccountPage(accountId: first.id, onNewSession: {}, onResumeEarlier: {}, onEdit: {}, onSignIn: {}, onRemove: {},
                               settingsOpen: true), "account-1-settings", width: 900, height: 2300)
            render(AccountPage(accountId: first.id, onNewSession: {}, onResumeEarlier: {}, onEdit: {}, onSignIn: {}, onRemove: {},
                               settingsOpen: true), "account-1-settings-dark", width: 900, height: 2300, dark: true)
        }
        if let first = model.accounts.first {
            let recent = model.records.filter { $0.accountId == first.id }.max { $0.lastStartedAt < $1.lastStartedAt }
                .map { URL(fileURLWithPath: $0.folder, isDirectory: true) }
            render(NewSessionForm(accountId: first.id, folder: recent), "new-session", width: 900, height: 900)
            render(NewSessionForm(accountId: first.id, folder: recent), "new-session-dark", width: 900, height: 900, dark: true)
            // With More Options open, and resuming an earlier conversation.
            render(NewSessionForm(accountId: first.id, folder: recent, expanded: true), "new-session-options-dark",
                   width: 900, height: 1300, dark: true)
            render(NewSessionForm(accountId: first.id, folder: recent, expanded: true, earlier: true), "new-session-earlier",
                   width: 900, height: 1300)
            // Switched to Terminal: the recent folders, and More Options.
            render(NewSessionForm(accountId: first.id, folder: recent, kind: .terminal), "new-terminal", width: 900, height: 900)
            render(NewSessionForm(accountId: first.id, folder: recent, kind: .terminal), "new-terminal-dark",
                   width: 900, height: 900, dark: true)
            render(NewSessionForm(accountId: first.id, folder: recent, expanded: true, kind: .terminal), "new-terminal-options",
                   width: 900, height: 1100)
            // The sign-in sheet once its terminal has closed (no terminal is drawn).
            render(SignInSheet(accountId: first.id, sessionId: UUID()), "sign-in", width: 640, height: 420)
            render(SignInSheet(accountId: first.id, sessionId: UUID()), "sign-in-dark", width: 640, height: 420, dark: true)
        }
        render(AddAccountSheet(), "add-account", width: 560, height: 820)
        render(AddAccountSheet(), "add-account-dark", width: 560, height: 820, dark: true)
        if !model.resumable.isEmpty {
            render(ResumeBar(), "resume-bar", width: 900, height: 90)
            render(ResumeBar(), "resume-bar-dark", width: 900, height: 90, dark: true)
        }
        // The open conversations (terminals themselves show as placeholders here).
        if !model.selectedSessions.isEmpty {
            render(SessionGrid(), "grid", width: 1100, height: 700)
            render(SessionGrid(), "grid-dark", width: 1100, height: 700, dark: true)
        }
        // The connected browsers list (a conversation's More menu), for accounts that have one.
        for (index, account) in model.accounts.enumerated() where model.status(account.id).browsers != nil {
            render(ConnectedBrowsersList(accountId: account.id), "browsers-\(index + 1)", width: 364, height: 360)
            render(ConnectedBrowsersList(accountId: account.id), "browsers-\(index + 1)-dark", width: 364, height: 360, dark: true)
        }
        // The sidebar, laid out without its List (a List doesn't draw here).
        render(SidebarSnapshot(), "sidebar", width: 272, height: 620)
        render(SidebarSnapshot(), "sidebar-dark", width: 272, height: 620, dark: true)
    }

    // MARK: Actions

    private func runActions(file: String) {
        guard let data = FileManager.default.contents(atPath: file), !data.isEmpty,
              let text = String(data: data, encoding: .utf8) else { return }
        try? Data().write(to: URL(fileURLWithPath: file))
        // A blank line (spaces only) has no verb: skip it rather than crash.
        for line in text.split(separator: "\n") where !line.allSatisfy(\.isWhitespace) { run(String(line)) }
    }

    /// A picture is being taken further up a chat: it doesn't go back to the newest message.
    static var holdsChatScroll = false

    /// Scrolls up a frame's worth at a time and writes how long each one held the app up.
    private static func measure(_ scroll: NSScrollView, into folder: String?) {
        var times: [Double] = [], y = scroll.documentView?.bounds.height ?? 0
        while y > 0, times.count < 4_000 {
            y = min(y, scroll.contentView.bounds.minY) - 80
            let start = CACurrentMediaTime()
            scroll.contentView.scroll(to: NSPoint(x: 0, y: max(0, y)))
            scroll.reflectScrolledClipView(scroll.contentView)
            RunLoop.main.run(mode: .default, before: Date())
            scroll.window?.contentView?.layoutSubtreeIfNeeded()
            scroll.window?.displayIfNeeded()
            CATransaction.flush()
            times.append((CACurrentMediaTime() - start) * 1_000)
        }
        let sorted = times.sorted(), slow = times.filter { $0 > 16.7 }.count
        guard let folder, !sorted.isEmpty else { return }
        let text = String(format: "%d frames, middle %.1f ms, 95%% %.1f ms, worst %.1f ms, over one frame %d, height %.0f\n", times.count, sorted[sorted.count / 2],
                          sorted[sorted.count * 95 / 100], sorted.last!, slow, scroll.documentView?.bounds.height ?? 0)
        try? text.write(toFile: folder + "/chat-scroll.txt", atomically: true, encoding: .utf8)
    }

    /// The scroll view with the most in it.
    private static func chatScroll(in view: NSView) -> NSScrollView? {
        var found: [NSScrollView] = []
        func look(_ view: NSView) { if let scroll = view as? NSScrollView { found.append(scroll) } else { view.subviews.forEach(look) } }
        look(view)
        return found.max { ($0.documentView?.bounds.height ?? 0) < ($1.documentView?.bounds.height ?? 0) }
    }

    private func arguments(_ line: String) -> (String, [String: String]) {
        var parts = line.split(separator: " ", maxSplits: 1).map(String.init)
        let verb = parts.removeFirst()
        var args: [String: String] = [:]
        var rest = parts.first ?? ""
        // `text=` is always last and taken literally, so it may contain "x=y".
        if let range = rest.range(of: "text=") {
            args["text"] = String(rest[range.upperBound...])
            rest = String(rest[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
        }
        // key=value pairs; the value runs until the next " key=" (so paths may contain spaces).
        let pattern = try! NSRegularExpression(pattern: "(\\w+)=(.*?)(?= \\w+=|$)")
        for match in pattern.matches(in: rest, range: NSRange(rest.startIndex..., in: rest)) {
            if let k = Range(match.range(at: 1), in: rest), let v = Range(match.range(at: 2), in: rest) {
                args[String(rest[k])] = String(rest[v])
            }
        }
        return (verb, args)
    }

    private func run(_ line: String) {
        guard let model else { return }
        let (verb, args) = arguments(line)
        let account = args["account"].flatMap { name in
            model.accounts.first { $0.name == name || model.displayName($0) == name }
        }
        // By the name it was given, its folder's, or its id.
        let recordId = args["session"].flatMap { name in (model.records.first { $0.customTitle == name || $0.id.uuidString == name } ?? model.records.first { $0.name == name })?.id }
        let session = recordId.flatMap { model.terminals[$0] } ?? args["session"].flatMap { name in model.terminals.values.first { $0.name == name } }
        switch verb {
        case "addAccount":
            let name = args["name"] ?? "Test"
            let folder: ConfigFolder
            switch args["folder"] ?? "new" {
            case "standard": folder = .standard
            case "new":
                let url = model.paths.accountsRoot.appendingPathComponent(Account.folderSlug(for: name))
                try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                folder = .custom(path: url.path)
            case let path: folder = .custom(path: path)
            }
            let color = AccountColor(rawValue: args["color"] ?? "") ?? AccountColor.firstUnused(among: model.accounts.map(\.color))
            var browser = BrowserChoice.systemDefault
            if let id = args["browser"] {
                let name = Browsers.installed().first { $0.bundleIdentifier == id }?.name ?? id
                browser = BrowserChoice(bundleIdentifier: id, displayName: name)
            }
            model.addAccount(Account(name: name, color: color, folder: folder, browser: browser,
                                     sharing: args["share"] == "none" ? .none : .all))
        case "removeAccount":
            if let account { Task { await model.removeAccount(account, signOutAndTrash: false) } }
        case "newSessionPage":
            model.openNewSession(accountId: account?.id ?? args["maker"].flatMap(Mention.maker(named:))?.lane, earlier: args["earlier"] == "1",
                                 kind: args["terminal"] == "1" ? .terminal : .claude)
        case "newSession":
            guard let account, let path = args["folder"] else { return }
            model.startSession(accountId: account.id, folder: URL(fileURLWithPath: path, isDirectory: true),
                               name: args["name"],
                               remoteControl: args["rc"] != "0", earlier: args["earlier"] == "1")
        case "newTerminal":
            guard let account, let path = args["folder"] else { return }
            model.startTerminal(accountId: account.id, folder: URL(fileURLWithPath: path, isDirectory: true), name: args["name"])
        case "fakeActivity":
            // Pictures only: show a conversation as working, needing you, or finished unseen.
            guard let session else { return }
            switch args["state"] {
            case "working": session.programStatus = .init(state: "working", kind: nil, message: nil)
            case "permission", "question": session.programStatus = .init(state: "blocked", kind: args["state"], message: nil)
            case "unseen": session.programStatus = .init(state: "idle", kind: nil, message: nil); model.debugMarkUnseen(session.id)
            default: session.programStatus = .init(state: "idle", kind: nil, message: nil)
            }
        case "fakeElsewhere":
            // Pictures only: show a conversation as open in another program too, as `claude agents`
            // reports the Claude app's. Its next real answer, seconds later, replaces this.
            // resumable=1 also offers it in the Resume bar.
            guard let id = recordId, let record = model.records.first(where: { $0.id == id }) else { return }
            let other = AgentSession(pid: 99_999, cwd: record.folder, kind: .interactive,
                                     sessionId: record.conversationId, status: "idle")
            model.statuses[record.accountId, default: AccountStatus()].agents.append(other)
            model.statuses[record.accountId, default: AccountStatus()].agentsCheckedAt = Date()
            if args["resumable"] == "1", !model.resumable.contains(where: { $0.id == id }) {
                model.resumable.append(record)
            }
        case "fakeSignIn":
            // Pictures only: show the account as signed in, with sample usage. The next real
            // status check (every few minutes) replaces it.
            guard let account else { return }
            let plan = args["plan"] ?? "Max"
            let json = #"{"loggedIn":true,"authMethod":"claude.ai","apiProvider":"firstParty","subscriptionType":"max"}"#
            if var auth = try? AuthStatus.parse(Data(json.utf8)) {
                auth.planLabel = plan
                model.statuses[account.id, default: AccountStatus()].auth = auth
            }
            let now = Date().timeIntervalSince1970
            let five = Double(args["used5h"] ?? "38") ?? 38, week = Double(args["used7d"] ?? "12") ?? 12
            let report = #"{"rate_limits":{"five_hour":{"used_percentage":\#(five),"resets_at":\#(now + 7800)},"seven_day":{"used_percentage":\#(week),"resets_at":\#(now + 280000)}}}"#
            model.statuses[account.id, default: AccountStatus()].usage = UsageReport.parse(Data(report.utf8), modifiedAt: Date())
        case "fakeBrowsers":
            // Pictures only: the account's connected browsers, as a check would find them. With
            // remote=1 one is on another computer; none=1 shows none connected.
            guard let account else { return }
            var list = [ConnectedBrowser(deviceId: "debug-browser-1", name: "Browser 1", osPlatform: "macOS",
                                         connectedAt: Date().addingTimeInterval(-3600), isLocal: true, inUse: true),
                        ConnectedBrowser(deviceId: "debug-browser-2", name: "Browser 2", osPlatform: "macOS",
                                         connectedAt: Date().addingTimeInterval(-7200), isLocal: true)]
            if args["remote"] == "1" {
                list.append(ConnectedBrowser(deviceId: "debug-browser-3", name: "Browser 3", osPlatform: "Windows",
                                             connectedAt: Date().addingTimeInterval(-600), isLocal: false))
            }
            model.statuses[account.id, default: AccountStatus()].browsers = args["none"] == "1" ? [] : list
            model.statuses[account.id, default: AccountStatus()].browsersCheckedAt = Date()
        case "compose":
            // Writes in a conversation's box, or the New session page's without session=: text=… is typed at the
            // cursor (comment=3 [of=cart.ts]: a comment on that changed line; back=2, branch=2: under the person's second message). file=/path adds a file, key=up|down|tab|return|escape presses a key, usage=1 opens the ring, clear=1 empties it.
            ComposeDebug.run(args, chat: recordId.map(model.chat))
        case "openShell":
            if let account { model.openShell(account.id) }
        case "signIn":
            if let account { model.signIn(account.id) }
        case "select":
            if let account { model.openPage(.account(account.id)) }
            if let id = session?.id ?? recordId {
                if args["beside"] == "1" { model.showBeside(id) } else { model.show(id) }
            }
        case "stop":
            if let id = session?.id ?? recordId { model.stop(id) }
        case "restart":
            if let id = session?.id ?? recordId { model.restart(id) }
        case "forget":
            if let id = recordId { model.forget(id) }
        case "resume":
            if let record = recordId.flatMap({ id in model.records.first { $0.id == id } }) { model.requestResume(record) }
        case "resumeAll":
            Task { await model.resumeAll() }
        case "render":
            renderScreens(folder: args["folder"].map { URL(fileURLWithPath: $0, isDirectory: true) })
        case "openRemote":
            if let id = session?.id ?? recordId { model.openRemote(id) }
        case "pref":
            if let value = args["settingsSharing"] {
                model.updatePreferences { $0.settingsSharingVerified = value == "1" }
                for account in model.accounts { model.applySharingIfSafe(account.id) }
            }
            if let value = args["mainFolder"] {
                if let problem = model.changeShareSource(to: value == "standard" ? nil : value) { model.banner = problem }
            }
            if let value = args["detail"], let detail = Preferences.ChatDetail(rawValue: value) {
                // And how long the window took to lay itself out again, in chat-detail.txt.
                let start = CACurrentMediaTime()
                model.showDetail(detail)
                RunLoop.main.run(mode: .default, before: Date())
                for window in NSApp.windows where window.isVisible { window.contentView?.layoutSubtreeIfNeeded(); window.displayIfNeeded() }
                CATransaction.flush()
                if let folder = environment["LANES_DEBUG_SNAPSHOT_DIR"] { try? "\(value): \(Int((CACurrentMediaTime() - start) * 1_000)) ms\n".write(toFile: folder + "/chat-detail.txt", atomically: true, encoding: .utf8) }
            }
            if let value = args["keepSessions"] { model.updatePreferences { $0.keepSessions = value == "1" } }
            if let value = args["palette"], let palette = Preferences.Palette(rawValue: value) { model.updatePreferences { $0.palette = palette } }
            if let value = args["appearance"], let appearance = Preferences.Appearance(rawValue: value) {
                model.updatePreferences { $0.appearance = appearance }
            }
        case "zoom": model.zoom(by: Double(args["by"] ?? ""))
        case "closePane":
            // As ⌘W, for the main window.
            let window = NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true }
            if let pane = model.paneToClose(in: window) { model.closeTab(pane) }
        case "chatSend":
            if let id = recordId, let text = args["text"] { model.sendMessage(text, to: id) }
        case "answer":
            // option=2 | goOn=1 | cancel=1: what a click on the question's card does.
            guard let id = recordId else { return }
            let desk = model.chat(id).desk
            if let n = Int(args["option"] ?? "") { desk.pick(n - 1) }
            if args["goOn"] == "1" { desk.goOn() }
            if args["cancel"] == "1" { desk.cancel() }
        case "chatPanel":
            // file=/path | changes=1 | read=1 | close=1; steps=1 opens every step, step=2 only the second from the end; earlier=1 shows earlier messages;
            // message=3 goes to the person's third.
            guard let id = recordId else { return }
            let chat = model.chat(id)
            if let path = args["file"] { chat.panel = .file(ArtifactLink(title: (path as NSString).lastPathComponent, path: path)) }
            if args["changes"] == "1" { chat.panel = .changes(nil) }
            if args["close"] == "1" { chat.panel = nil }
            if args["read"] == "1", let last = chat.entries.last(where: { if case .message(let i) = $0, case .text = i.body { return true } else { return false } }),
               case .message(let item) = last, case .text(let text) = item.body { chat.panel = .reading(id: item.id, text) }
            if let n = Int(args["step"] ?? "") {
                let steps = chat.entries.flatMap { if case .steps(_, let items) = $0 { return items.filter { if case .tool = $0.body { return true } else { return false } } } else { return [] } }
                if n >= 1, n <= steps.count { chat.toggleStep(steps[steps.count - n].id) }
            }
            // list=todos|tasks|none opens what's above the writing box, task=1 the newest background task, mode=plan steps to a mode.
            if let list = args["list"] { chat.openList = list == "todos" ? .todos : list == "tasks" ? .tasks : nil }
            if let n = Int(args["task"] ?? ""), let task = chat.tasks.dropLast(max(0, n - 1)).last { chat.panel = .task(id: task.id, title: task.paneTitle) }
            if args["site"] == "1", let site = chat.sites.values.first { chat.panel = .site(site) }
            if let mode = args["mode"].flatMap(PermissionMode.init) { model.setMode(mode, of: id) }
            if let n = Int(args["message"] ?? "") { chat.goTo = chat.entries.filter(\.isMessage).dropFirst(max(0, n - 1)).first?.id }
            if args["earlier"] == "1" { chat.shown += ChatStore.page }
            if args["steps"] == "1" { for entry in chat.entries { if case .steps(let id, let items) = entry { chat.openSteps.insert(id); for i in items { chat.openSteps.insert(i.id) } } } }
        case "chatScroll":
            // at=0…1: that far down the open chat, and it stays there; by=600: that many points further;
            // end=1 follows the newest again; measure=1 times a scroll from the end to the top (chat-scroll.txt).
            Self.holdsChatScroll = args["end"] != "1"
            guard let scroll = NSApp.windows.compactMap({ $0.contentView.flatMap(Self.chatScroll) }).first, let document = scroll.documentView else { return }
            let most = max(0, document.bounds.height - scroll.contentView.bounds.height)
            if args["measure"] == "1" { Self.measure(scroll, into: environment["LANES_DEBUG_SNAPSHOT_DIR"]); return }
            let y = args["end"] == "1" ? most : args["by"].flatMap(Double.init).map { scroll.contentView.bounds.minY + $0 } ?? most * (Double(args["at"] ?? "") ?? 0)
            scroll.contentView.scroll(to: NSPoint(x: 0, y: min(most, max(0, y))))
            scroll.reflectScrolledClipView(scroll.contentView)
        case "palette":
            // off=1 closes it: its Escape needs a window that has the keyboard.
            model.showPalette = false
            if args["off"] != "1" { DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { model.paletteText = args["text"] ?? ""; model.showPalette = true } }
        case "schedules": model.openPage(.schedules)
        case "remote":
            // The page of other computers; link=… [name=…] saves a session for the account.
            if let link = args["link"], let id = account?.id { model.saveRemoteSession(link, name: args["name"] ?? "", accountId: id) }
            model.openPage(.remote)
        case "settings":
            // Settings, over the main window: part=… (SettingsPart), or one account's; part=none closes it.
            if args["part"] == "none" { model.settingsPart = nil } else if let account, ["accounts", nil].contains(args["part"]) { model.openSettings(account: account.id) } else { model.openSettings(args["part"].flatMap(SettingsPart.init)) }
        case "history": model.openPage(.history(account?.id ?? args["maker"].flatMap(Mention.maker(named:))?.lane))
        case "claudeScope": model.claudeScope = account?.id
        case "chatToggle":
            if let id = recordId { model.toggleChat(id) }
        case "window":
            // Pictures only: show=addAccount [more=1] | editAccount account=… | signIn account=… | menuBar | schedule maker=…
            // in a plain window of its own (sheets are never pictured). Alone, it closes that window.
            sample?.close()
            sample = nil
            let page: AnyView? = switch args["show"] {
            case "addAccount": AnyView(AddAccountSheet(showMore: args["more"] == "1"))
            case "editAccount": account.map { AnyView(EditAccountSheet(account: $0)) }
            case "schedule": AnyView(ScheduleSheet(schedule: Schedule(accountId: args["maker"].flatMap(Mention.maker(named:))?.lane ?? account?.id ?? UUID(), folder: args["folder"] ?? "/", message: args["text"] ?? "")))
            case "menuBar": AnyView(MenuBarView().fixedSize())
            // Once its terminal has closed: a sign-in's terminal is never drawn.
            case "signIn": account.map { AnyView(SignInSheet(accountId: $0.id, sessionId: UUID())) }
            default: nil
            }
            if let page {
                let window = NSWindow(contentViewController: NSHostingController(rootView: page.modifier(LanesLook(window: false)).environment(model)))
                window.isReleasedWhenClosed = false
                window.title = "Sample"
                window.orderFront(nil)
                sample = window
            }
        case "press":
            // key=escape|up|down|return|o|; [with=command+control]: a key pressed in the main window.
            let keys: [String: (UInt16, String)] = ["o": (31, "o"), ";": (41, ";"), "escape": (53, "\u{1b}"), "up": (126, "\u{F700}"), "down": (125, "\u{F701}"), "return": (36, "\r")]
            guard let (code, characters) = keys[args["key"] ?? ""], let window = NSApp.windows.first(where: { $0.isVisible && $0.frame.width > 400 }) else { return }
            var flags: NSEvent.ModifierFlags = []
            if args["with"]?.contains("command") == true { flags.insert(.command) }
            if args["with"]?.contains("control") == true { flags.insert(.control) }
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters,
                                               isARepeat: false, keyCode: code) else { return }
            if !flags.contains(.command) { NSApp.postEvent(event, atStart: false) } else if !window.performKeyEquivalent(with: event) { NSApp.mainMenu?.performKeyEquivalent(with: event) }
        case "windowSize":
            if let w = Double(args["w"] ?? ""), let h = Double(args["h"] ?? "") {
                NSApp.windows.first { $0.isVisible && $0.contentView != nil && $0.frame.width > 400 }?.setContentSize(NSSize(width: w, height: h))
            }
        case "away":
            // window=closed | window=hidden | window=back: what Lanes does while nobody can see it.
            let main = NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true }
            NSApplication.seenAnyway = environment["LANES_DEBUG_OFFSCREEN"] == "1" && args["window"] == "back"
            switch args["window"] { case "closed": main?.performClose(nil); case "hidden": NSApp.hide(nil); default: NSApp.unhideWithoutActivation(); model.openMainWindow?() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                let seen = NSApp.windows.filter { $0.occlusionState.contains(.visible) }.map { String(describing: type(of: $0)) }
                log.notice("Away: the app counts as visible \(NSApp.isSeen), windows \(seen, privacy: .public), main visible \(main?.isVisible == true)")
            }
        case "sidebar":
            model.sidebarShown = args["shown"] != "0"
        case "fillPane":
            model.filledPane = recordId
        case "ownWindow":
            if let id = recordId { model.poppedOut.insert(id); model.openSessionWindow?(id) }
        case "banner":
            model.banner = args["text"]
        case "stress":
            DebugStress.run(args, model: model, log: environment["LANES_DEBUG_STATE_FILE"] ?? environment["LANES_DEBUG_ACTION_FILE"])
        case "stressCheck":
            guard let folder = (environment["LANES_DEBUG_STATE_FILE"] ?? environment["LANES_DEBUG_ACTION_FILE"]).map({ URL(fileURLWithPath: $0).deletingLastPathComponent() }) else { return }
            StressAgents.begin(in: folder)
            Task { try? (await StressAgents.check(model) + "\n").write(to: folder.appendingPathComponent("check.txt"), atomically: true, encoding: .utf8) }
        case "quit":
            model.prepareToQuit()
            Task { await model.finishQuitting(limit: 10); exit(0) }
        case "click", "pick", "hover", "drag", "key", "hit", "access", "use", "page", "windows", "real":
            DebugMouse.run(verb, args, log: environment["LANES_DEBUG_STATE_FILE"])
        case "type":
            guard let session, let text = args["text"] else { return }
            let decoded = text.replacingOccurrences(of: "\\r", with: "\r").replacingOccurrences(of: "\\n", with: "\n")
                .replacingOccurrences(of: "\\e", with: "\u{1b}").replacingOccurrences(of: "\\t", with: "\t")
            session.terminal.send(txt: decoded)
        default:
            if DebugPulse.run(verb, args, id: session?.id ?? recordId, model: model, file: environment["LANES_DEBUG_ACTION_FILE"]) { return }
            if ProjectsDebug.run(verb, args, model: model) { return }
            if SessionsDebug.run(verb, args, id: session?.id ?? recordId, model: model, folder: environment["LANES_DEBUG_SNAPSHOT_DIR"]) { return }
            if MakersDebug.run(verb, args, id: session?.id ?? recordId, model: model) { return }
            if LeadDebug.run(verb, args, model: model) { return }
            log.notice("Unknown debug action")
        }
    }
}
