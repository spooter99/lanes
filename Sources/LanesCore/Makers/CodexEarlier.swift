import Foundation

/// Codex's saved conversations: `thread/list`, and `thread/read` with its turns, which leave them as they are.
extension CodexEngine {
    public func earlier(_ program: MakerProgram) async -> [MakerConversation]? {
        await CodexLink(program, MakerStart(folder: NSTemporaryDirectory())).earlier()
    }

    public func past(_ conversation: MakerConversation, _ program: MakerProgram) async -> MakerPast {
        await CodexLink(program, MakerStart(folder: NSTemporaryDirectory())).past(conversation)
    }
}

extension CodexLink {
    /// Those a person began: in a terminal, an editor or the app, by a script, and through an app like Lanes. Not
    /// the ones its helpers work in. The latest 400.
    func earlier() async -> [MakerConversation]? {
        guard await greet() else { return nil }
        var found: [MakerConversation] = [], next: String?, answered = false
        for _ in 0..<4 {
            // Whichever model's company it was with: the person sees one list.
            var params: [String: Any] = ["sourceKinds": ["cli", "vscode", "exec", "appServer"], "modelProviders": [String](), "archived": false, "sortKey": "updated_at", "limit": 100]
            if let next { params["cursor"] = next }
            guard case .result(let page) = await call("thread/list", params) else { break }
            answered = true
            found += page.list("data").compactMap(Self.conversation)
            next = page.text("nextCursor")
            if next == nil { break }
        }
        await close()
        return answered ? found : nil
    }

    static func conversation(_ thread: CodexJSON) -> MakerConversation? {
        guard let id = thread.text("id"), let folder = thread.text("cwd"), thread.flag("ephemeral") != true, thread.text("parentThreadId") == nil,
              !["subagent", "memory_consolidation"].contains(thread.text("threadSource") ?? "") else { return nil }
        let said = thread.text("preview") ?? "", name = thread.text("name")
        // Opened, and nothing was ever said.
        guard !said.isEmpty || name?.isEmpty == false, let date = thread.date("recencyAt") ?? thread.date("updatedAt") ?? thread.date("createdAt") else { return nil }
        return MakerConversation(id: id, title: MakerConversation.title(name, said: said, folder: folder), folder: folder, lastActive: date)
    }

    /// The latest turns of a long one: this many at a time, and no more than so many times.
    private static let page = 25, mostPages = 24

    func past(_ conversation: MakerConversation) async -> MakerPast {
        guard await greet() else { return MakerPast(trouble: .failed(problem ?? "Codex didn't start.")) }
        var past = MakerPast(), turns: [CodexJSON] = [], file: String?
        switch await call("thread/read", ["threadId": conversation.id], patience: 60) {
        case .result(let answer):
            file = answer.object("thread")?.text("path")
            (turns, past.isCut) = await saved(conversation.id)
        case .failed(let words):
            let gone = ["not loaded", "not found", "no rollout"].contains { words.contains($0) }
            past.trouble = gone ? .gone : .failed("Codex couldn't read it: \(CodexWords.short(CodexWords.unwrapped(words), 200))")
        case .silent, .gone: past.trouble = .failed("Codex didn't answer.")
        }
        await close()
        if let file { past.isOpenElsewhere = OpenFile.isOpen(file, by: Maker.codex.command) }
        // From outside, a turn that's still under way looks like one that was broken off.
        if past.isOpenElsewhere == true, let last = turns.last, last.text("status") == "interrupted", last.date("completedAt") == nil {
            turns[turns.count - 1] = CodexJSON(last.fields.merging(["status": "inProgress"]) { $1 })
        }
        past.items = MakerPast.tidy(CodexTranslator(folder: ProjectKey.realPath(URL(fileURLWithPath: conversation.folder)).path).history(turns), of: .codex, at: conversation.lastActive)
        past.shorten()
        return past
    }

    private func saved(_ thread: String) async -> ([CodexJSON], cut: Bool) {
        var turns: [CodexJSON] = [], next: String?
        for number in 0..<Self.mostPages {
            var params: [String: Any] = ["threadId": thread, "itemsView": "full", "sortDirection": "desc", "limit": Self.page]
            if let next { params["cursor"] = next }
            guard case .result(let page) = await call("thread/turns/list", params, patience: 60) else {
                // A version that has no pages gives all of it at once.
                guard number == 0, case .result(let whole) = await call("thread/read", ["threadId": thread, "includeTurns": true], patience: 60) else { return (turns.reversed(), true) }
                return (whole.object("thread")?.list("turns") ?? [], false)
            }
            turns += page.list("data")
            next = page.text("nextCursor")
            if next == nil || page.list("data").isEmpty { return (turns.reversed(), false) }
        }
        return (turns.reversed(), true)
    }
}
