import AppKit
import Observation
import SwiftTerm
import LanesCore

/// One running program in a Lanes terminal: a Claude Code session, a terminal the person
/// opened, a sign-in, or one of Lanes' own shells. It owns its terminal view, so the program
/// keeps running when no window shows it.
@MainActor
@Observable
final class TerminalSession: Identifiable {
    enum Kind: Equatable {
        /// A Claude Code session Lanes started (saved in sessions.json).
        case claude
        /// A terminal the person opened in a folder for an account (saved in sessions.json too).
        case terminal
        /// `claude auth login` for an account.
        case signIn
        /// One of Lanes' own shells for an account: a checkup, `claude attach`, the installer.
        /// Not saved, and closed when the shell ends cleanly.
        case shell
    }

    enum RunState: Equatable {
        case notStarted
        case running
        case stopping
        case exited(code: Int32?)
    }

    /// What Claude Code itself reports through OSC 7501 (working, waiting for you…).
    struct ProgramStatus: Equatable {
        var state: String      // idle, working, done, blocked, error
        var kind: String?      // permission, question, auth (when blocked)
        var message: String?
    }

    let id: UUID
    let kind: Kind
    let accountId: UUID
    var name: String
    let folder: URL
    /// Someone signs in here: a pasted code can be in it, so no debug aid ever logs or pictures it.
    let isSignIn: Bool
    var runState: RunState = .notStarted
    var programStatus: ProgramStatus?
    var title: String = ""
    /// The program's process id: Claude Code itself, even when a keeper runs it.
    var pid: Int32?
    /// The window onto a kept program (the process in this terminal), when there's a keeper.
    @ObservationIgnored private var windowPid: Int32?
    /// Goes on when Lanes quits.
    var isKept: Bool { windowPid != nil }
    /// The record for a Claude session or a terminal (nil for sign-in and Lanes' own shells).
    var record: SessionRecord?
    /// The claude.ai/code session id, when known.
    var remoteSessionId: String?
    /// Variables the shell put back that Lanes had left out (shells and terminals only).
    var notices: [String] = []
    /// Set when the program couldn't be started at all.
    var startFailure: String?
    /// Lanes stopped it (Stop, Restart, sign-out, quitting), rather than it ending by itself.
    private(set) var stoppedByLanes = false
    /// Claude Code has reported how it's doing at least once since it started.
    private(set) var wasReady = false
    /// It has run for a few seconds without doing so: perhaps it's asking something first.
    private(set) var slowToStart = false

    @ObservationIgnored let terminal: LanesTerminalView
    @ObservationIgnored private var bridge: Bridge?
    @ObservationIgnored var onExit: ((TerminalSession, Int32?) -> Void)?
    @ObservationIgnored var onStatusChange: ((TerminalSession) -> Void)?
    @ObservationIgnored var onTitleChange: ((TerminalSession) -> Void)?
    @ObservationIgnored var onOpenLink: ((TerminalSession, String) -> Void)?
    @ObservationIgnored private var stopTimer: Timer?

    /// - Parameter reusing: the terminal of a program that ended in this pane, so the new one
    ///   carries on below its output (a shell after Claude Code quits).
    init(id: UUID = UUID(), kind: Kind, accountId: UUID, name: String, folder: URL, preferences: Preferences,
         reusing: LanesTerminalView? = nil, signsIn: Bool = false) {
        self.id = id
        isSignIn = signsIn || kind == .signIn
        self.kind = kind
        self.accountId = accountId
        self.name = name
        self.folder = folder
        terminal = reusing ?? LanesTerminalView(theme: preferences.terminalTheme(macIsDark: Theme.macIsDark),
                                                fontSize: preferences.terminalFontSize,
                                                optionAsMeta: preferences.optionAsMeta,
                                                glass: preferences.appearance == .glass)
        let bridge = Bridge(owner: self)
        self.bridge = bridge
        terminal.processDelegate = bridge
        terminal.onOpenLink = { [weak self] link in
            guard let self else { return }
            if let remote = ClaudeSessionFiles.remoteSessionId(inLink: link) { self.remoteSessionId = remote }
            self.onOpenLink?(self, link)
        }
        // Never for sign-ins: the output there can include a pasted sign-in code.
        if !isSignIn, reusing == nil, let logDir = DebugSupport.shared.hostLogDirectory {
            let dir = URL(fileURLWithPath: logDir).appendingPathComponent(id.uuidString).path
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            terminal.setHostLogging(directory: dir)
        }
    }

    var isRunning: Bool { runState == .running || runState == .stopping }

    /// Starts the program through a keeper, or (without `executable`) opens a window onto the one
    /// it already keeps.
    func startKept(by keeper: Keeper, executable: String?, arguments: [String], environment: [String]) {
        let key = id.uuidString
        start(executable: keeper.program, arguments: executable.map { keeper.run(key: key, executable: $0, arguments: arguments) } ?? keeper.attach(key: key),
              environment: environment)
        windowPid = pid
        // Until the keeper has written it down, there's no program to name: never signal the window instead.
        pid = keeper.pid(key: key)
        guard pid == nil else { return }
        Task { [weak self] in
            for _ in 0..<60 {
                try? await Task.sleep(nanoseconds: 50_000_000)
                guard let self, self.isRunning, self.windowPid != nil else { return }
                if let found = keeper.pid(key: key) { self.pid = found; return }
            }
        }
    }

    /// Starts the program. `environment` must already be Lanes' clean environment.
    func start(executable: String, arguments: [String], environment: [String]) {
        windowPid = nil
        runState = .running
        programStatus = nil
        wasReady = false
        slowToStart = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in self?.slowToStart = true }
        terminal.startProcess(executable: executable, args: arguments, environment: environment,
                              execName: nil, currentDirectory: folder.path)
        let pid = terminal.process.shellPid
        self.pid = pid > 0 ? pid : nil
    }

    /// Stops it the way closing a Terminal window does (hang-up), then more firmly.
    func stop() {
        guard isRunning, let pid, pid > 0 else { return }
        runState = .stopping
        stoppedByLanes = true
        kill(pid, SIGHUP)
        var step = 0
        stopTimer?.invalidate()
        stopTimer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, self.isRunning, let pid = self.pid else { timer.invalidate(); return }
                step += 1
                kill(pid, step == 1 ? SIGTERM : SIGKILL)
                if step >= 2 { timer.invalidate() }
            }
        }
    }

    /// Sends hang-up and doesn't wait (used when Lanes quits).
    func hangUp(evenKept: Bool = false) {
        // A kept program only loses its window.
        guard isRunning, let pid = evenKept ? pid : windowPid ?? pid, pid > 0 else { return }
        runState = .stopping
        stoppedByLanes = true
        kill(pid, SIGHUP)
    }

    fileprivate func processEnded(exitCode: Int32?) {
        stopTimer?.invalidate()
        runState = .exited(code: exitCode)
        programStatus = nil
        onExit?(self, exitCode)
    }

    /// The program in the foreground of this terminal's shell, when it isn't the shell itself
    /// (`tcgetpgrp` on the terminal, as Terminal and iTerm do for their tab names).
    var foregroundJob: Int32? {
        guard isRunning, let pid else { return nil }
        let fd = terminal.process.childfd
        guard fd >= 0 else { return nil }
        let group = tcgetpgrp(fd)
        return group > 0 && group != pid ? group : nil
    }

    /// Before a shell starts where Claude Code was: switch off what it may have left on (Kitty
    /// keys, mouse reporting, bracketed paste, the other screen), and say what happened.
    func prepareForShell(note: String) {
        let reset = "\u{1b}[?1049l\u{1b}[=0;1u\u{1b}[<16u\u{1b}[?2004l\u{1b}[?1004l\u{1b}[?1000l\u{1b}[?1002l"
            + "\u{1b}[?1003l\u{1b}[?1006l\u{1b}[?25h\u{1b}[0m"
        terminal.feed(text: reset + "\r\n\u{1b}[2m" + note + "\u{1b}[0m\r\n")
    }

    fileprivate func statusChanged(_ records: [TerminalProgramStatus]) {
        // The root record (empty id) is the program's own status.
        guard let root = records.first(where: { $0.id.isEmpty }) ?? records.last else {
            programStatus = nil
            onStatusChange?(self)
            return
        }
        programStatus = ProgramStatus(state: root.state.rawValue, kind: root.kind?.rawValue,
                                      message: root.message.map(TextSafety.clean))
        if root.state.rawValue != "blocked" { wasReady = true }
        onStatusChange?(self)
    }

    fileprivate func titleChanged(_ newTitle: String) {
        let clean = TextSafety.clean(newTitle)
        guard clean != title else { return }
        title = clean
        onTitleChange?(self)
    }

    /// SwiftTerm's delegate, kept separate so the session can stay `@MainActor`.
    private final class Bridge: LocalProcessTerminalViewDelegate {
        weak var owner: TerminalSession?
        init(owner: TerminalSession) { self.owner = owner }

        func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}

        func setTerminalTitle(source: LocalProcessTerminalView, title: String) {
            MainActor.assumeIsolated { owner?.titleChanged(title) }
        }

        func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}

        func processTerminated(source: TerminalView, exitCode: Int32?) {
            MainActor.assumeIsolated { owner?.processEnded(exitCode: exitCode) }
        }

        func programStatusChanged(source: TerminalView, records: [TerminalProgramStatus]) {
            MainActor.assumeIsolated { owner?.statusChanged(records) }
        }

        func processFailedToStart(source: TerminalView, error: LocalProcessError) {
            MainActor.assumeIsolated {
                owner?.startFailure = "The program couldn't start (\(error))."
                owner?.processEnded(exitCode: nil)
            }
        }
    }
}

/// Text from a program shown outside its terminal: no control or direction-override characters.
enum TextSafety {
    /// What the person is asked to allow, with every character that hides or turns text round shown by its number
    /// ("⟨202E⟩"): a command has to read as what it is.
    static func shown(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: isUnseen) else { return text }
        return text.unicodeScalars.reduce(into: "") { out, scalar in
            if isUnseen(scalar) { out += "⟨" + String(scalar.value, radix: 16, uppercase: true) + "⟩" } else { out.unicodeScalars.append(scalar) }
        }
    }

    private static func isUnseen(_ scalar: Unicode.Scalar) -> Bool {
        // The joiners that Persian, Hindi and emoji are written with stay.
        scalar != "\n" && scalar != "\t" && scalar != "\u{200C}" && scalar != "\u{200D}" && CharacterSet.controlCharacters.contains(scalar)
    }

    static func clean(_ text: String) -> String {
        let banned = CharacterSet.controlCharacters
            .union(CharacterSet(charactersIn: "\u{202A}\u{202B}\u{202C}\u{202D}\u{202E}\u{2066}\u{2067}\u{2068}\u{2069}\u{200E}\u{200F}"))
        let scalars = text.unicodeScalars.filter { !banned.contains($0) }
        return String(String.UnicodeScalarView(scalars)).trimmingCharacters(in: .whitespaces)
    }
}
