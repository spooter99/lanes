import AppKit
import SwiftUI
import LanesCore

/// The chat's side of the model: what it shows, and sending what's written. Everything goes
/// through the session's own terminal, typed as the person would.
extension AppModel {
    func chat(_ id: UUID) -> ChatStore {
        if let known = chats[id] { return known }
        let made = ChatStore(id: id)
        drafts.open(made)
        made.onNewsBack = { [weak self] in self?.newsCameBack(id) }
        chats[id] = made
        return made
    }

    /// Whether the pane shows the chat: for Claude's conversations, unless the terminal was chosen.
    func showsChat(_ id: UUID) -> Bool {
        // The others have no screen of their own.
        if maker(of: id) != .claude { return true }
        return canChat(id) && (viewChoice[id] ?? preferences.openAsChat)
    }

    /// Claude Code the person started by hand in a terminal stays there: Lanes doesn't know which
    /// conversation it has, and typing to it goes through that terminal.
    func canChat(_ id: UUID) -> Bool {
        guard showsClaude(id) else { return false }
        return terminals[id].map { !$0.isRunning || $0.kind == .claude } ?? true
    }

    func toggleChat(_ id: UUID) {
        guard canChat(id), maker(of: id) == .claude else { return }
        viewChoice[id] = !showsChat(id)
        chats[id]?.terminalShown = false
    }

    func folder(of id: UUID) -> URL? {
        ownCopy(of: id) ?? terminals[id]?.folder ?? records.first { $0.id == id }.map { URL(fileURLWithPath: $0.folder, isDirectory: true) }
    }

    func accountColor(of id: UUID) -> Color {
        (terminals[id]?.accountId ?? records.first { $0.id == id }?.accountId).flatMap(account)?.color.color ?? .gray
    }

    /// Where Claude Code keeps this conversation, once it has saved something.
    func conversationFile(_ id: UUID) async -> URL? {
        guard let record = record(id), record.maker == .claude else { return nil }
        return await claudeFile(record)
    }

    /// The same, for one another agent has now too.
    func claudeFile(_ record: SessionRecord) async -> URL? {
        guard record.hasConversation, let account = account(record.accountId) else { return nil }
        if let known = transcriptPath(record.conversationId) { return known }
        let folder = account.folder.url(home: paths.home), conversation = record.conversationId, original = record.branchOf
        return await Task.detached {
            // A branch shows what it was made from until Claude Code has saved it as its own.
            ClaudeSessionFiles.transcript(configFolder: folder, conversationId: conversation)
                ?? original.flatMap { ClaudeSessionFiles.transcript(configFolder: folder, conversationId: $0) }
        }.value
    }

    /// Claude Code runs but hasn't said it's ready: it may be asking something first (its theme,
    /// whether to trust the folder), which only its terminal shows.
    func isStartingUp(_ id: UUID) -> Bool {
        guard let session = terminals[id], session.kind == .claude, session.runState == .running else { return false }
        return session.programStatus == nil && !session.wasReady && session.slowToStart
    }

    /// Sends a message, or keeps it until Claude Code can take it: a stopped conversation is
    /// resumed first, and one that's asking something gets it after the answer.
    func sendMessage(_ text: String, to id: UUID) {
        personSpoke(in: id)
        // It was waiting for its turn: the person doesn't.
        startNow(id)
        passMessage(text, to: id, fromPerson: true)
    }

    /// The same for words that aren't the person's own: a project's agent writes to its chats. They go to whoever has
    /// the conversation: only the person's own next message gives it to the agent they chose.
    func passMessage(_ text: String, to id: UUID, fromPerson: Bool = false) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        // There's more to do in it after all.
        if record(id)?.resolved == true { setResolved(id, false) }
        if maker(of: id) != .claude || (fromPerson && chats[id]?.next != nil) || crew.handing.contains(id) { sendToMaker(text, in: id, fromPerson: fromPerson); return }
        if Self.isCommand(text), !text.contains(" ") || text.hasPrefix("/btw ") {
            // One that can't run now goes back in the box.
            if !sendCommand(text, to: id) { chat(id).takeBack(text) }
            return
        }
        if menuIsOpen(id), chats[id]?.keysTaken != true {
            // Left open under the chat ("/model", then Done): it comes back up, and the words wait in the box.
            chat(id).takeBack(text)
            chat(id).open(screen: chat(id).screen?.command ?? "")
            return
        }
        if chats[id]?.isEmpty != false { remember(text, asFirstOf: id) }
        let words = fromItsCopy(text, id)
        chat(id).sent(words)
        pass(words, toClaudeIn: id)
    }

    /// Sends it now, or keeps it for Claude Code and picks the conversation up again if it isn't running.
    func sendWhenReady(_ text: String, to id: UUID) {
        chat(id).outbox.append(text)
        drafts.save()
        flushOutbox(id)
        // It goes with its first one, once its copy is there.
        guard !isMakingCopy(id) else { return }
        guard terminals[id]?.isRunning != true || isShellAfterClaude(id) else {
            // Stopping, or on its way to sleep: it carries on as soon as it has ended.
            if terminals[id]?.runState == .stopping { continueAfterExit(id) }
            return
        }
        guard let record = records.first(where: { $0.id == id }) else { return }
        if isEmpty(record) || knowsWhatsOpen(record.accountId) { pickUp(id); return }
        // Another program may have it open: ask Claude Code before starting a second copy.
        Task {
            await refreshSessions(record.accountId)
            pickUp(id)
        }
    }

    private func pickUp(_ id: UUID) {
        guard !crew.handing.contains(id), terminals[id]?.isRunning != true || isShellAfterClaude(id), let record = records.first(where: { $0.id == id }) else { return }
        if isEmpty(record) { startFresh(id) } else { resumeUnlessOpen(record) }
        takeBackUnsent(id)
    }

    /// It couldn't start (its folder is gone, or it's open somewhere else), and the window says
    /// why: the words go back in the box instead of waiting out of sight.
    func takeBackUnsent(_ id: UUID) {
        if terminals[id]?.isRunning != true, !isMakingCopy(id), !crew.handing.contains(id) { chats[id]?.takeBackAll() }
    }

    /// Runs one of Claude Code's commands. Those with a screen of their own bring the terminal up, with
    /// `about` over it. False when it can't run now, and the window says why.
    @discardableResult
    func sendCommand(_ command: String, to id: UUID, about: String? = nil) -> Bool {
        let name = command.split(separator: " ").first.map(String.init) ?? command
        if crew.handing.contains(id) {
            passingNote("This conversation is changing hands. Try \(name) again in a moment.")
            return false
        }
        if name == "/btw" {
            askOnTheSide(String(command.dropFirst(name.count)), in: id)
            return true
        }
        guard canType(id) else {
            guard terminals[id]?.isRunning != true || terminals[id]?.wasReady == false || isShellAfterClaude(id) else {
                passingNote("Claude Code isn't ready for \(name) yet. Try again in a moment.")
                return false
            }
            // It waits for Claude Code to start, as a message does. By its name, as Claude Code writes
            // it down: that's how the chat knows it arrived.
            chat(id).sent(name)
            aboutNext[id] = about
            sendWhenReady(command, to: id)
            return true
        }
        type(command, into: id, pasted: false)
        opened(command, in: id, about: about)
        return true
    }

    /// What a command does to the chat once it's typed.
    private func opened(_ command: String, in id: UUID, about: String?) {
        if CommandHint.needsTerminal(command) {
            // Its screen is the answer; nothing of it comes into the conversation.
            chat(id).dropCommand(command)
            chat(id).open(screen: command, about: about)
            closeWhenDone(id)
        } else { showTerminalIfAsked(id) }
    }

    /// Closes the card once the person has finished on Claude Code's screen: it was away from its
    /// prompt for a moment, and is back at it. One that shows its answer above the prompt stays until Done.
    func closeWhenDone(_ id: UUID) {
        guard let opened = chats[id]?.screen else { return }
        Task {
            var away = 0.0, back = 0, looked = Date()
            while let chat = chats[id], chat.terminalShown, chat.screen == opened {
                try? await Task.sleep(nanoseconds: 200_000_000)
                // By the clock, not by how often it was looked at: on a busy Mac that can be once a second.
                let since = Date().timeIntervalSince(looked)
                looked = Date()
                guard terminals[id]?.isRunning == true else { return }
                if activity(of: id).needsYou { back = 0; continue }
                let atPrompt = PermissionMode.read(screen: screen(id).map(\.text)) != nil
                if atPrompt { back += 1 } else { away += since; back = 0 }
                if away > 0.5, back >= 2 { closeScreen(id); return }
            }
        }
    }

    /// Claude Code is back at its prompt, or the person is done with its screen. A message it put back
    /// in its own prompt to be changed (/rewind does) goes in Lanes' box instead.
    func closeScreen(_ id: UUID) {
        let chat = chat(id), command = chat.screen?.command
        chat.terminalShown = false
        guard command == "/rewind", let typed = typedInPrompt(id), !typed.isEmpty else { return }
        func key(_ text: String) -> String { text.filter { !$0.isWhitespace } }
        let same = chat.entries.filter { entry in
            guard case .message(let item) = entry, case .user(let text, _) = item.body else { return false }
            return key(text).hasPrefix(key(typed)) || key(typed).hasPrefix(key(text))
        }
        // "Continue" can have been said more than once: the one that was asked for, if it's among them.
        guard case .message(let item)? = same.first(where: { $0.id == chat.goingBackTo }) ?? same.last else { return }
        if chat.draft.isEmpty { chat.write(again: item) }
        chat.wentBackTo = item.id
        chat.focusRequests += 1
        Task {
            await clearPrompt(id)
            flushOutbox(id)
        }
    }

    /// A command that usually just does its job can ask something first ("Switch models now?").
    /// Only the terminal shows that, so it comes up when a choice is on its screen.
    private func showTerminalIfAsked(_ id: UUID) {
        for delay in [0.9, 2.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, activity(of: id) != .working else { return }
                let text = screen(id).map(\.text).joined(separator: "\n")
                if text.range(of: #"❯ 1\. .*\n\s+2\. |(?i:enter to confirm)"#, options: .regularExpression) != nil { chat(id).open(screen: "") }
            }
        }
    }

    func canType(_ id: UUID) -> Bool {
        guard let session = terminals[id], session.kind == .claude, session.runState == .running, session.wasReady else { return false }
        return !activity(of: id).needsYou && chats[id]?.inPrompt == nil && chats[id]?.keysTaken != true && !menuIsOpen(id)
    }

    /// One of Claude Code's own menus is on its screen instead of the prompt.
    private func menuIsOpen(_ id: UUID) -> Bool {
        guard let session = terminals[id], session.kind == .claude, session.runState == .running, session.wasReady, !activity(of: id).needsYou else { return false }
        return PermissionMode.menuIsOpen(screen: screen(id).map(\.text))
    }

    /// Claude Code's screen now, row by row.
    func screen(_ id: UUID) -> [ScreenRow] {
        terminals[id]?.terminal.terminalContentSnapshot(region: .viewport)?.rows.map { row in
            let written = row.cells.dropFirst().filter { !$0.isBlank && $0.text.contains { !$0.isWhitespace } }
            return ScreenRow(row.text, isFaint: !written.isEmpty && written.allSatisfy { $0.attribute.style.contains(.dim) })
        } ?? []
    }

    /// What's written in Claude Code's own prompt; nil while something else is on its screen.
    func typedInPrompt(_ id: UUID) -> String? {
        guard let session = terminals[id], session.kind == .claude, session.runState == .running, session.wasReady, !activity(of: id).needsYou else { return nil }
        return PromptLine.typed(in: screen(id))
    }

    /// Empties Claude Code's prompt with Control-U, which takes one line at a time and does nothing to an empty one.
    func clearPrompt(_ id: UUID) async {
        guard let typed = typedInPrompt(id), !typed.isEmpty, let terminal = terminals[id]?.terminal, let chat = chats[id] else { return }
        chat.keysTaken = true
        defer { chat.keysTaken = false }
        for _ in 0..<min(80, typed.split(separator: "\n", omittingEmptySubsequences: false).count * 2 + 1) {
            guard terminals[id]?.terminal === terminal, !activity(of: id).needsYou else { return }
            terminal.send(txt: "\u{15}")
            try? await Task.sleep(nanoseconds: 12_000_000)
        }
    }

    /// Typed into Claude Code's prompt, then Return on its own: Return inside a paste is only a new line.
    func type(_ text: String, into id: UUID, pasted: Bool = true) {
        guard let session = terminals[id] else { return }
        var clean = PromptText.typed(text)
        // A file's name at the very end leaves Claude Code's own list of files open, and Return would pick from it; after a
        // backslash, Return is only a new line. A space takes care of both.
        let last = clean.split(whereSeparator: \.isWhitespace).last
        if (pasted && clean.last == "\"") || last?.hasPrefix("@") == true || clean.last == "\\" { clean += " " }
        let keys = pasted ? "\u{1b}[200~\(clean)\u{1b}[201~" : clean, wait = min(1.2, 0.25 + Double(clean.count) / 20_000)
        let words = ChatStore.InPrompt(text: text, session: session)
        chat(id).inPrompt = words
        func write() {
            session.terminal.send(txt: keys)
            // Long text takes Claude Code a little longer to take in.
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
                words.returnDue = true
                self?.flushOutbox(id)
            }
        }
        // Something is in the prompt already (half-written in the terminal, or put there by /rewind):
        // the two would go as one message.
        guard typedInPrompt(id)?.isEmpty == false else { write(); return }
        Task {
            await clearPrompt(id)
            guard chats[id]?.inPrompt === words else { return }
            // A question came up meanwhile, or it ended: these words aren't in the prompt, so they wait their turn.
            guard terminals[id] === session, session.runState == .running, !activity(of: id).needsYou else {
                chats[id]?.inPrompt = nil
                chats[id]?.outbox.insert(text, at: 0)
                return
            }
            write()
        }
    }

    /// Sends what's in Claude Code's prompt. If it asked something since the words went in, Return
    /// would be the answer: it's pressed once that's answered.
    private func pressReturn(_ id: UUID, for words: ChatStore.InPrompt) {
        guard words.returnDue, let session = words.session, terminals[id] === session, session.runState == .running, !activity(of: id).needsYou else { return }
        session.terminal.send(txt: "\r")
        // Its answer comes up over the prompt, where letters are keys: what's next waits for it.
        if words.text.hasPrefix("/btw "), chats[id]?.side.contains(where: { $0.state == .asking }) == true { chats[id]?.keysTaken = true }
        chats[id]?.inPrompt = nil
        // The next one, as a message of its own.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.flushOutbox(id) }
    }

    /// When this conversation's Claude Code was started: what it ran in the background before that is over.
    func startedAt(_ id: UUID) -> Date? { records.first { $0.id == id }?.lastStartedAt }

    /// Where `lanes-live-text` keeps the reply a session is writing.
    func liveFile(_ id: UUID) -> URL { paths.liveDirectory.appendingPathComponent("\(id.uuidString).jsonl") }

    /// Files of sessions that ended while Lanes was closed.
    func cleanLiveFiles() {
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: paths.liveDirectory.path)) ?? [] {
            guard let id = UUID(uuidString: (name as NSString).deletingPathExtension), terminals[id]?.isRunning != true else { continue }
            try? fm.removeItem(at: paths.liveDirectory.appendingPathComponent(name))
        }
    }

    // MARK: How freely it acts

    /// The mode Claude Code's screen shows now; nil while something else is on it.
    private func modeOnScreen(_ id: UUID, _ rows: [String]? = nil) -> PermissionMode? {
        guard let session = terminals[id], session.kind == .claude, session.runState == .running, !isShellAfterClaude(id), !activity(of: id).needsYou else { return nil }
        let rows = rows ?? screen(id).map(\.text)
        return rows.isEmpty ? nil : PermissionMode.read(screen: rows)
    }

    func readMode(_ id: UUID) {
        guard let chat = chats[id] else { return }
        let rows = screen(id).map(\.text)
        let line = activity(of: id) == .working ? WorkingLine.read(screen: rows) : nil
        if chat.line != line { chat.line = line }
        if let mode = modeOnScreen(id, rows), chat.mode != mode { chat.mode = mode }
    }

    /// Changes the mode the way a person does, with Shift-Tab, one step at a time: only while
    /// Claude Code's own line names the mode. In a question, the same keys would be an answer.
    func setMode(_ wanted: PermissionMode?, of id: UUID) {
        guard let start = modeOnScreen(id), start != wanted, let terminal = terminals[id]?.terminal else { return }
        Task {
            var now = start
            for _ in 0..<PermissionMode.allCases.count {
                guard modeOnScreen(id) == now else { return }
                terminal.send(txt: "\u{1b}[Z")
                var next: PermissionMode?
                for _ in 0..<16 where next == nil {
                    try? await Task.sleep(nanoseconds: 50_000_000)
                    if let seen = modeOnScreen(id), seen != now { next = seen }
                }
                guard let next else { break }
                now = next
                chats[id]?.mode = now
                if wanted == nil || now == wanted { return }
                if now == start { break }
            }
            if let wanted, now != wanted { banner = "Claude Code doesn't offer “\(wanted.title)” in this conversation." }
        }
    }

    /// Escape: Claude stops what it's doing.
    func interrupt(_ id: UUID) {
        if maker(of: id) != .claude || crew.handing.contains(id) || isMakingCopy(id) { interruptMaker(id); return }
        // Once is enough: a second Escape, just after it stopped, begins Claude Code's rewind.
        guard activity(of: id) == .working, Date().timeIntervalSince(chat(id).interruptedAt) > 1 else { return }
        chat(id).interruptedAt = Date()
        terminals[id]?.terminal.send(txt: "\u{1b}")
    }

    /// Claude Code became ready, or answered: what was waiting goes now.
    func flushOutbox(_ id: UUID) {
        guard let chat = chats[id] else { return }
        if let words = chat.inPrompt {
            if let session = words.session, terminals[id] === session, session.isRunning { pressReturn(id, for: words); return }
            // It ended before they were sent, and they went with it: they go to the next one.
            chat.inPrompt = nil
            chat.outbox.insert(words.text, at: 0)
        }
        guard !chat.outbox.isEmpty, canType(id) else { return }
        let next = chat.outbox.removeFirst()
        type(next, into: id, pasted: !Self.isCommand(next))
        if Self.isCommand(next), !next.hasPrefix("/btw ") { opened(next, in: id, about: aboutNext.removeValue(forKey: id)) }
    }

    /// "/name" and maybe words after it, on one line. "/Users/sam/x.png" is a message.
    nonisolated static func isCommand(_ text: String) -> Bool {
        text.range(of: #"^/[A-Za-z][\w:.-]*( [^\n\t]*)?$"#, options: .regularExpression) != nil
    }

    /// A link clicked in the chat: files open beside it, web pages in the account's browser (or the Mac's).
    func openChatLink(_ url: URL, from id: UUID) {
        if url.scheme == nil || url.isFileURL {
            var path = url.isFileURL ? url.path : (url.path.removingPercentEncoding ?? url.path)
            path = path.replacingOccurrences(of: #":\d+(:\d+)?$"#, with: "", options: .regularExpression)
            let file = path.hasPrefix("/") ? URL(fileURLWithPath: path) : folder(of: id)?.appendingPathComponent(path)
            if let file, FileManager.default.fileExists(atPath: file.path) {
                chat(id).panel = .file(ArtifactLink(title: file.lastPathComponent, path: file.standardizedFileURL.path))
            }
            return
        }
        if LocalSite.isLocal(url) { chat(id).panel = .site(url); return }
        // Before a project's conversation begins, whoever will lead it.
        func lead(_ project: LanesProject?) -> UUID? { project.flatMap { account(for: $0.lead, in: $0) } }
        let mine: UUID? = terminals[id]?.accountId ?? records.first { $0.id == id }?.accountId ?? lead(project(id))
        let whose: Account? = mine.flatMap(account) ?? lead(project(id) ?? project(record(id)?.project)).flatMap(account)
        Browsers.openClickedLink(url.absoluteString, with: whose?.browser ?? .systemDefault)
    }
}
