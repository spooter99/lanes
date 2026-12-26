import SwiftUI
import AppKit
import CoreImage.CIFilterBuiltins
import LanesCore

/// Remote Control of one conversation: whether claude.ai and the Claude app can go on with it.
@MainActor
@Observable
final class RemoteDesk {
    static let shared = RemoteDesk()
    /// Being switched now, to this.
    fileprivate(set) var switching: [UUID: Bool] = [:]
}

extension AppModel {
    /// Its page on claude.ai, while Claude Code says it's connected.
    func remotePage(_ id: UUID) -> URL? {
        guard let session = terminals[id], session.isRunning, record(id)?.remoteControl == true, let remote = session.remoteSessionId else { return nil }
        return ClaudeSessionFiles.remoteURL(sessionId: remote)
    }

    /// Whether it's connected now: it can have been disconnected in the terminal or on claude.ai, or have come back.
    func readRemote(_ id: UUID) {
        guard let session = terminals[id], session.isRunning, record(id)?.remoteControl == true, RemoteDesk.shared.switching[id] == nil else { return }
        let now = connection(session)
        if session.remoteSessionId != now { session.remoteSessionId = now }
    }

    /// Switches it in the running session, through Claude Code's own `/remote-control`, as the person would there. One that
    /// isn't running has it the next time it starts.
    func switchRemote(_ id: UUID, on: Bool) {
        guard let before = record(id), before.maker == .claude, before.remoteControl != on || terminals[id]?.isRunning == true, RemoteDesk.shared.switching[id] == nil else { return }
        guard let session = terminals[id], session.isRunning, !isShellAfterClaude(id) else { setRemoteControl(id, on); return }
        guard canType(id), activity(of: id) != .working else { passingNote("Remote Control can change once Claude is done."); return }
        RemoteDesk.shared.switching[id] = on
        Task {
            defer { RemoteDesk.shared.switching[id] = nil }
            guard on else {
                if await disconnectRemote(id, session) {
                    setRemoteControl(id, false)
                    // Its page isn't live any more.
                    session.remoteSessionId = nil
                } else { banner = "Claude Code didn't disconnect “\(title(of: id))”. Its own way is /remote-control in the chat." }
                return
            }
            setRemoteControl(id, true)
            sendCommand("/remote-control", to: id)
            // The first time in an account it asks whether that's all right: its question comes up over the box, for the
            // person to answer in their own time.
            var quiet = 0
            while quiet < 16 {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard terminals[id] === session, session.isRunning else { return }
                if activity(of: id).needsYou { quiet = 0; continue }
                quiet += 1
                if let remote = connection(session) {
                    session.remoteSessionId = remote
                    updateRecord(id) { $0.remoteSessionId = remote }
                    if chat(id).screen?.command == "/remote-control" { closeScreen(id) }
                    return
                }
            }
            // They said no, or it couldn't: Claude Code says why in the chat.
            setRemoteControl(id, false)
        }
    }

    /// What Claude Code says in its own small file about the session: the id it has on claude.ai while it's connected.
    private func connection(_ session: TerminalSession) -> String? {
        guard let pid = session.pid, let account = account(session.accountId) else { return nil }
        return ClaudeSessionFiles.remoteSessionId(configFolder: account.folder.url(home: paths.home), pid: pid)
    }

    /// Opens Claude Code's panel, goes to "Disconnect this session" and picks it. Before each key it looks again: only that
    /// panel ever gets one.
    private func disconnectRemote(_ id: UUID, _ session: TerminalSession) async -> Bool {
        let chat = chat(id)
        chat.keysTaken = true
        defer { chat.keysTaken = false }
        func panel() -> RemotePanel? { terminals[id] === session && session.isRunning ? RemotePanel.read(screen: screen(id).map(\.text)) : nil }
        func wait(_ tries: Int, _ done: () -> Bool) async -> Bool {
            for _ in 0..<tries { if done() { return true }; try? await Task.sleep(nanoseconds: 80_000_000) }
            return done()
        }
        // Words half-written in its prompt would go with the command.
        await clearPrompt(id)
        session.terminal.send(txt: "/remote-control")
        try? await Task.sleep(nanoseconds: 350_000_000)
        // On a busy Mac it can take the words and Return for one paste, and go on waiting for a Return.
        for _ in 0..<3 where panel() == nil {
            // It can have asked something in the meantime, and Return would be the answer.
            guard terminals[id] === session, session.isRunning, !activity(of: id).needsYou else { return false }
            session.terminal.send(txt: "\r")
            _ = await wait(25) { panel() != nil }
        }
        guard panel() != nil else { return false }
        for _ in 0..<6 {
            guard let now = panel() else { return false }
            if now.toDisconnect == 0 {
                session.terminal.send(txt: "\r")
                return await wait(50) { panel() == nil }
            }
            session.terminal.send(txt: now.toDisconnect < 0 ? "\u{1b}[A" : "\u{1b}[B")
            _ = await wait(15) { panel().map { $0 != now } ?? true }
        }
        return false
    }
}

/// The switch, its link, and a code to scan with a phone.
struct RemoteCard: View {
    @Environment(AppModel.self) private var model
    let id: UUID
    @State private var code = false

    var body: some View {
        let on = RemoteDesk.shared.switching[id] ?? model.record(id)?.remoteControl == true, changing = RemoteDesk.shared.switching[id] != nil
        let running = model.isRunning(id) && !model.isShellAfterClaude(id), page = model.remotePage(id), busy = running && !changing && !model.isQuiet(id)
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: Binding(get: { on }, set: { model.switchRemote(id, on: $0) })) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("Remote Control").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.ink)
                        if page != nil, !changing { Circle().fill(Theme.good).frame(width: 6, height: 6).accessibilityHidden(true) }
                    }
                    Text(words(on, changing, running, page != nil, busy)).font(.system(size: 12)).foregroundStyle(Theme.inkSecondary).lineLimit(3)
                }
            }
            .toggleStyle(QuietToggleStyle()).disabled(changing || busy)
            if let page, on, !changing {
                HStack(spacing: 8) {
                    Button("Open on claude.ai") { model.openRemote(id) }.help("In this account's browser")
                    CopyButton(text: page.absoluteString, label: "Copy link")
                    Button(code ? "Hide code" : "Phone…") { withAnimation(.easeOut(duration: 0.15)) { code.toggle() } }.help("A code to scan with your phone")
                }
                .buttonStyle(QuietButtonStyle(compact: true))
                if code, let picture = QRCode.picture(page.absoluteString) {
                    HStack(alignment: .center, spacing: 14) {
                        Image(nsImage: picture).resizable().interpolation(.none).frame(width: 116, height: 116).padding(8)
                            .background(Color.white, in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous)).accessibilityLabel("A code that opens this conversation")
                        Text("Scan it with your phone's camera. The phone has to be signed in to the same Claude account.").font(.system(size: 12)).foregroundStyle(Theme.inkSecondary).lineLimit(5)
                    }
                }
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.bubble, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .task(id: id) {
            while !Task.isCancelled {
                if NSApp.isSeen { model.readRemote(id) }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    private func words(_ on: Bool, _ changing: Bool, _ running: Bool, _ connected: Bool, _ busy: Bool) -> String {
        if changing { return on ? model.activity(of: id).needsYou ? "Claude Code asks first: answer in the chat." : "Connecting…" : "Disconnecting…" }
        if busy { return on ? "On. It can change once Claude is done." : "Off. It can change once Claude is done." }
        if !running { return on ? "On once this chat runs again." : "Off" }
        return on ? connected ? "On. claude.ai and the Claude app can go on with this chat." : "On. Claude Code is connecting." : "Only on this Mac."
    }
}

enum QRCode {
    static func picture(_ text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let made = filter.outputImage, let drawn = CIContext().createCGImage(made, from: made.extent) else { return nil }
        return NSImage(cgImage: drawn, size: made.extent.size)
    }
}
