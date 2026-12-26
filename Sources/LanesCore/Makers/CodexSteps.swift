import Foundation

/// Codex's items (what it said, ran, changed, looked up) as the chat's own.
enum CodexSteps {
    /// - Parameters:
    ///   - id: the item's id in the chat. Codex's own repeat from one turn to the next.
    ///   - over: nothing more will come of it: it's from a saved conversation.
    static func items(_ item: CodexJSON, id: String, date: Date?, folder: String, over: Bool = false) -> [ChatItem] {
        func one(_ call: ToolCall) -> [ChatItem] {
            var call = call
            call.state = state(item, over: over)
            call.began = date
            return [ChatItem(id: id, date: date, body: .tool(call), maker: .codex)]
        }
        switch item.text("type") {
        case "agentMessage":
            let text = (item.text("text") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? [] : [ChatItem(id: id, date: date, body: .text(text), maker: .codex)]
        case "plan":
            let text = (item.text("text") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? [] : one(ToolCall(kind: .plan, title: "Codex's plan", detail: text))
        case "commandExecution": return one(command(item, folder: folder))
        case "fileChange": return changes(item, id: id, date: date, folder: folder, over: over)
        case "mcpToolCall": return one(tool(item))
        case "dynamicToolCall":
            var call = step(.other, "Used \(item.text("tool") ?? "a tool")", item.object("arguments")?.lines ?? "")
            call.output = item.list("contentItems").compactMap { $0.text("text") }.joined(separator: "\n")
            return one(call)
        case "webSearch": return one(web(item))
        case "imageView":
            guard let path = item.text("path") else { return [] }
            var call = ToolCall(kind: .read, title: "Looked at \((path as NSString).lastPathComponent)", detail: path)
            (call.verb, call.path, call.picture) = ("Read", path, picture(at: path))
            return one(call)
        case "imageGeneration": return one(made(item))
        // One it sent off long ago; those at work are the translator's.
        case "collabAgentToolCall" where item.text("tool") == "spawnAgent": return one(helper(name: nil, prompt: item.text("prompt")))
        case "contextCompaction": return [ChatItem(id: id, date: date, body: .note(.summarised), maker: .codex)]
        case "userMessage":
            let (text, pictures) = said(item)
            return text.isEmpty && pictures.isEmpty ? [] : [ChatItem(id: id, date: date, body: .user(text: text, images: pictures))]
        default: return []
        }
    }

    private static func state(_ item: CodexJSON, over: Bool) -> ToolCall.State {
        switch item.text("status") {
        case "failed", "declined": return .failed
        case "inProgress": return over ? .failed : .running
        default: return item.flag("success") == false ? .failed : .done
        }
    }

    static func step(_ kind: ToolCall.Kind, _ title: String, _ detail: String = "", verb: String = "", chip: String? = nil) -> ToolCall {
        var call = ToolCall(kind: kind, title: title, detail: detail)
        (call.verb, call.chip) = (verb, chip)
        // Without a verb the row is the plain words.
        if verb.isEmpty { call.words = title }
        return call
    }

    // MARK: Commands

    private static func command(_ item: CodexJSON, folder: String) -> ToolCall {
        let command = plainCommand(item.text("command") ?? ""), actions = item.list("commandActions")
        var call = step(.command, "Ran \(CodexWords.short(command, 48))", command, verb: "Run", chip: CodexWords.short(command, 160))
        if actions.count == 1, let only = actions.first {
            // Looking at the project says more by what it looked at than by the command it used.
            switch only.text("type") {
            case "read":
                let path = whole(only.text("path") ?? only.text("name") ?? "", in: folder)
                if path.hasPrefix("/") {
                    call = step(.read, "Read \((path as NSString).lastPathComponent)", command, verb: "Read")
                    call.path = path
                }
            case "search":
                if let sought = only.text("query"), !sought.isEmpty { call = step(.search, "Searched for “\(CodexWords.short(sought, 40))”", command, verb: "Search", chip: CodexWords.short(sought, 120)) }
            case "listFiles":
                let place = only.text("path").map { ($0 as NSString).lastPathComponent }
                call = step(.search, "Listed the files\(place.map { " in \($0)" } ?? "")", command, verb: "List", chip: only.text("path") ?? "files")
            default: break
            }
        }
        call.output = output(item.text("aggregatedOutput") ?? "", item)
        return call
    }

    /// What a command printed, and how it ended when that wasn't well.
    static func output(_ printed: String, _ item: CodexJSON) -> String {
        let text = ChatTranscript.clip(ChatTranscript.plain(printed))
        if item.text("status") == "declined" { return text.isEmpty ? "It wasn't allowed to run." : text }
        guard let code = item.whole("exitCode"), code != 0 else { return text }
        return text + (text.isEmpty || text.hasSuffix("\n") ? "" : "\n") + "Exit code \(code)"
    }

    /// The command itself, without the shell Codex runs it in: "/bin/zsh -lc 'npm test'" is "npm test". A shell from
    /// anywhere else is part of it: the model can name one, and it can be any program.
    static func plainCommand(_ command: String) -> String {
        guard let match = command.firstMatch(of: #/^(?:(?:/usr)?/bin/|/usr/local/bin/|/opt/homebrew/bin/)?(?:ba|z|da|k)?sh -[lic]*c (.+)$/#.dotMatchesNewlines()) else { return command }
        return word(match.1) ?? command
    }

    /// One shell word without its quotes; nil when there's more than one.
    private static func word(_ text: Substring) -> String? {
        var out = "", quote: Character?, rest = text
        while let next = rest.popFirst() {
            switch (next, quote) {
            case ("'", "'"), ("\"", "\""): quote = nil
            case ("'", nil), ("\"", nil): quote = next
            case ("\\", nil): if let after = rest.popFirst() { out.append(after) }
            case ("\\", "\""):
                if let after = rest.first, "$`\"\\\n".contains(after) { out.append(after); rest.removeFirst() } else { out.append("\\") }
            case (" ", nil), ("\n", nil), ("\t", nil): return nil
            default: out.append(next)
            }
        }
        return quote == nil ? out : nil
    }

    // MARK: Files

    /// One step for each file, since each has its own lines. The first has the item's own id, however many follow:
    /// a change can grow while it's written.
    private static func changes(_ item: CodexJSON, id: String, date: Date?, folder: String, over: Bool) -> [ChatItem] {
        let files = item.list("changes")
        return files.enumerated().map { index, file in
            var call = change(file, folder: folder)
            call.state = state(item, over: over)
            call.began = date
            if item.text("status") == "declined" { call.output = "It wasn't allowed to change this." }
            return ChatItem(id: index == 0 ? id : "\(id)#\(index + 1)", date: date, body: .tool(call), maker: .codex)
        }
    }

    private static func change(_ file: CodexJSON, folder: String) -> ToolCall {
        let from = whole(file.text("path") ?? "", in: folder), sort = file.object("kind")
        let to = sort?.text("move_path").map { whole($0, in: folder) }
        let path = to ?? from, name = (path as NSString).lastPathComponent, before = (from as NSString).lastPathComponent
        let kind: CodexDiff.Kind = switch sort?.text("type") ?? file.text("kind") { case "add": .add; case "delete": .delete; default: .update }
        var call: ToolCall
        switch kind {
        case .add: call = step(.write, "Created \(name)", path, verb: "Write")
        case .delete: call = step(.edit, "Deleted \(name)", path, verb: "Delete")
        case .update:
            call = to == nil ? step(.edit, "Edited \(name)", path, verb: "Edit")
                : step(.edit, before == name ? "Moved \(name)" : "Renamed \(before) to \(name)", path, verb: before == name ? "Move" : "Rename")
            // Its row names where it is now, so where it was goes beside it.
            if to != nil { call.words = "from \(ShortPath.short(from, in: folder))" }
        }
        call.path = path
        call.change = CodexDiff.change(path: path, kind: kind, diff: file.text("diff") ?? "")
        return call
    }

    static func fileChanges(_ item: CodexJSON, folder: String) -> [FileChange] { item.list("changes").compactMap { change($0, folder: folder).change } }

    private static func whole(_ path: String, in folder: String) -> String {
        path.isEmpty || path.hasPrefix("/") ? path : (folder as NSString).appendingPathComponent(path)
    }

    // MARK: Everything else

    private static func tool(_ item: CodexJSON) -> ToolCall {
        func words(_ name: String) -> String { name.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ") }
        let server = item.object("appContext")?.text("appName") ?? words(item.text("server") ?? "a connection")
        let isLanes = item.text("server") == LeadTools.server
        var call = isLanes ? LeadTools.call(item.text("tool") ?? "", item.object("arguments")?.fields ?? [:]) : step(.other, "\(server.prefix(1).uppercased() + server.dropFirst()): \(words(item.text("tool") ?? "a tool"))", String((item.object("arguments")?.lines ?? "").prefix(2_000)))
        call.server = server
        let content = item.object("result")?.list("content") ?? []
        let problem = item.object("error")?.text("message").map { $0 == "user rejected MCP tool call" ? "It wasn't allowed to." : $0 }
        let texts = content.compactMap { $0.text("text") ?? $0.object("resource")?.text("text") } + [problem].compactMap { $0 }
        call.output = ChatTranscript.clip(ChatTranscript.plain(texts.joined(separator: "\n")))
        call.picture = content.first { $0.text("type") == "image" }?.text("data").flatMap(picture(base64:))
        return call
    }

    private static func web(_ item: CodexJSON) -> ToolCall {
        let action = item.object("action"), sought = action?.text("query") ?? item.text("query") ?? ""
        func host(_ address: String?) -> String? {
            address.flatMap { URL(string: $0)?.host }.map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 }
        }
        switch action?.text("type") {
        case "openPage", "findInPage":
            let address = action?.text("url") ?? "", place = host(address) ?? "a web page"
            var call = step(.web, "Read \(place)", address, verb: "Read", chip: place)
            if let pattern = action?.text("pattern"), !pattern.isEmpty { call.words = "for “\(CodexWords.short(pattern))”" }
            return call
        default:
            let all = action?.texts("queries") ?? []
            return sought.isEmpty ? step(.web, "Searched the web") : step(.web, "Searched the web for “\(CodexWords.short(sought, 80))”", all.count > 1 ? all.joined(separator: "\n") : sought)
        }
    }

    private static func made(_ item: CodexJSON) -> ToolCall {
        var call = step(.other, "Made a picture", item.text("revisedPrompt") ?? "")
        call.picture = item.text("result").flatMap(picture(base64:))
        // One it saved is shown in the chat, as a file it hands over.
        if let path = item.text("savedPath"), let size = try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int {
            call.kind = .sent
            call.files = [SentFile(path: path, bytes: size)]
        }
        return call
    }

    /// The person's own words, and the pictures that went with them.
    private static func said(_ item: CodexJSON) -> (String, [Data]) {
        let content = item.list("content")
        let pictures = content.compactMap { part -> Data? in
            switch part.text("type") {
            case "localImage": return part.text("path").flatMap(picture(at:))
            case "image": return part.text("url").flatMap { $0.hasPrefix("data:") ? $0.split(separator: ",", maxSplits: 1).last.map(String.init) : nil }.flatMap(picture(base64:))
            default: return nil
            }
        }
        return (content.compactMap { $0.text("type") == "text" ? $0.text("text") : nil }.joined(separator: "\n"), pictures)
    }

    private static func picture(at path: String) -> Data? {
        let real = GitPlace.real(path)
        guard case .file(let print) = Disk.look(real), print.size < 30_000_000 else { return nil }
        return FileManager.default.contents(atPath: real).flatMap(SeenPicture.small)
    }

    private static func picture(base64 text: String) -> Data? {
        text.utf8.count < 40_000_000 ? Data(base64Encoded: text).flatMap(SeenPicture.small) : nil
    }

    // MARK: Helpers

    /// An agent Codex sent off to help: named after its task.
    static func helper(name: String?, prompt: String?) -> ToolCall {
        let task = name.map { ($0 as NSString).lastPathComponent.replacingOccurrences(of: "_", with: " ") } ?? prompt.map { CodexWords.short($0) } ?? "a side task"
        var call = step(.helper, "Agent: \(task)", prompt ?? "", verb: "Agent")
        call.words = task
        return call
    }
}
