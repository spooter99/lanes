import AppKit
import LanesCore

/// Who has a conversation, as every list shows it.
enum Whose: Equatable {
    /// Claude, as this account.
    case account(Account)
    /// Another maker's agent.
    case agent(Maker)
}

/// The other makers' agents outside the chat: in the lists, the menus and the words around a conversation.
extension AppModel {
    // MARK: Whose it is

    /// The agent that has it now, or the Claude account it's with. nil for what's no one's.
    func whose(_ id: UUID) -> Whose? { whose(record(id), shell: terminals[id]) }

    func whose(_ record: SessionRecord?, shell: TerminalSession? = nil) -> Whose? {
        if let record, record.kind == .claude, record.maker != .claude { return .agent(record.maker) }
        return (record?.accountId ?? shell?.accountId).flatMap(whose(lane:))
    }

    /// A group's own: a Claude account's, or another maker's lane.
    func whose(lane id: UUID) -> Whose? { account(id).map(Whose.account) ?? Maker(lane: id).map(Whose.agent) }

    func name(_ whose: Whose?) -> String {
        switch whose {
        case .account(let account): displayName(account)
        case .agent(let maker): maker.name
        case nil: ""
        }
    }

    /// "Codex, in work@…'s conversation": who has it, and whose it stays, when those aren't the same.
    func whoseInFull(_ record: SessionRecord) -> String {
        guard record.maker != .claude, let account = account(record.accountId) else { return name(whose(record)) }
        return "\(record.maker.name) has it now. It belongs to \(displayName(account))"
    }

    // MARK: Starting

    /// Nobody has been added yet: the first page shows how to begin.
    var isNew: Bool { accounts.isEmpty && !records.contains { !$0.hasClaude } }

    /// There's someone to start something with: a Claude account, or another maker's that's ready.
    var hasAnyone: Bool { !accounts.isEmpty || Maker.others.contains { preferences[$0].on && crew.status($0).isReady } }

    /// One click from the sidebar: a conversation with this agent in its last folder, else the New session page for it.
    func quickStart(maker: Maker) {
        guard crew.status(maker).isReady else { openSettings(maker: maker); return }
        var isFolder: ObjCBool = false
        if let folder = maker.lane.flatMap(lastFolder(of:)), FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue {
            startMaker(maker, folder: folder)
        } else {
            openNewSession(accountId: maker.lane)
        }
    }

    // MARK: The agents at work

    /// Conversations another maker's agent works in now: quitting stops them in the middle.
    var agentsWorking: [MakerSession] { crew.open.filter { $0.state == .working && !$0.closing } }

    /// Opens the list of every agent's models under the conversation's box (⌥⌘M).
    func chooseAgent(_ id: UUID) {
        guard record(id)?.kind == .claude else { return }
        if !showsChat(id) { toggleChat(id) }
        guard showsChat(id) else { return }
        chat(id).choosing.toggle()
    }

    /// The one Claude account a conversation can be with, once there is one: its own, or that of a conversation it helps
    /// beside, is helped by, or had the same task as. What's said in one of those comes along to the others, and never goes
    /// from one Claude account to another, also not by way of another agent.
    func claudeHome(_ record: SessionRecord) -> UUID? {
        var seen: Set = [record.id], line = [record]
        while let one = line.popLast() {
            if let theirs = claudeBehind(one.id) { return theirs }
            let near = [one.beside].compactMap { $0 } + records.filter { $0.beside == one.id }.map(\.id) + (together.run(of: one.id)?.seats.map(\.id) ?? [])
            line += near.filter { seen.insert($0).inserted }.compactMap { self.record($0) }
        }
        return nil
    }

    /// Who else could go on with a conversation now, each as it usually starts. A conversation Claude had
    /// goes back to that account only.
    func others(for record: SessionRecord) -> [MakerChoice] {
        let home = claudeHome(record), claude = record.maker == .claude ? [] : signedInAccounts.filter { home == nil || $0.id == home }
        return claude.map { MakerChoice(maker: .claude, account: $0.id) }
            + makersShown.filter { $0 != record.maker && crew.status($0).isReady }.map { MakerChoice(maker: $0, model: preferences[$0].model, effort: preferences[$0].effort) }
    }

    // MARK: A conversation, elsewhere

    /// The agent's own id for the conversation, which its other programs know it by.
    func ownId(_ record: SessionRecord) -> String? {
        let id = record.maker == .claude ? record.conversationId : record.threads[record.maker.rawValue] ?? ""
        return id.isEmpty ? nil : id
    }

    /// Something was said that can go in a document.
    func canSave(_ record: SessionRecord) -> Bool { record.kind == .claude && (record.hasConversation || record.isShared) }

    /// In a window of its own that's in front now.
    func isInFront(_ id: UUID) -> Bool { (terminals[id]?.terminal.window ?? chats[id]?.window)?.isKeyWindow == true }

    /// What was said with another maker's agent is Lanes' own copy: to the Trash, not gone.
    func forgetSharedChat(_ id: UUID) {
        // What's on its way to the file gets there first, or it would make the file again.
        crew.chats[id]?.save()
        crew.sessions[id] = nil
        crew.chats[id] = nil
        let chat = paths.chatsDirectory.appendingPathComponent("\(id.uuidString).jsonl")
        if FileManager.default.fileExists(atPath: chat.path) { try? FileManager.default.trashItem(at: chat, resultingItemURL: nil) }
    }

    /// Takes a conversation with another maker's agent off the list. Its program can be open without
    /// anything going on, which is nobody's concern: it's closed first.
    func removeFromList(_ id: UUID) {
        if isMakingCopy(id) {
            dontBegin(id)
            Task {
                while isMakingCopy(id) { try? await Task.sleep(nanoseconds: 100_000_000) }
                askToRemove(id)
            }
            return
        }
        guard let session = crew.sessions[id], session.isOpen else { forget(id); return }
        Task {
            await session.close()
            crew.sessions[id] = nil
            forget(id)
        }
    }

    /// What a maker's own command was run for has come about, as its program says now.
    func didWork(_ task: MakerTask, _ maker: Maker) -> Bool {
        let status = crew.status(maker)
        return switch task {
        case .install: status.program != nil
        case .signIn: status.check.signedIn == true
        case .signOut: status.check.signedIn == false
        // What it says about the new version is worth reading.
        case .update: false
        }
    }

    // MARK: Turning one on or off

    /// Off: it isn't shown, and nothing of it runs. What was said stays, and shows again once it's on.
    func setMaker(_ maker: Maker, on: Bool) {
        updatePreferences { $0[maker].on = on }
        if on { Task { await findMaker(maker) } } else { for session in crew.open where session.maker == maker { closeMaker(session.id) } }
    }

    /// The program the person picked for it; nil: Lanes finds it.
    func setProgram(_ path: String?, of maker: Maker) {
        updatePreferences { $0[maker].path = path }
        Task { await findMaker(maker) }
    }
}
