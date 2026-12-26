import Foundation

/// One tool call of an agent, as much of it as it has said so far.
struct ACPStep {
    var item: String
    var began: Date
    var name: String?
    var kind = "other"
    var title = ""
    var input: ACPObject = [:]
    var places: [ACPObject] = []
    var content: [ACPObject] = []
    var rawOutput: Any?
    var status = "pending"
    /// What the chat was told last.
    var told: ToolCall?
    /// It went on in the background: over only when that is.
    var goesOn = false
    /// Its turn is over. What still comes about it is its end, late.
    var isOver = false
    var isDone: Bool { !goesOn && ["completed", "failed"].contains(status) }
    /// The person said no, or it may only look.
    var refused: String?

    /// An update names only what changed.
    mutating func take(_ update: ACPObject, _ dialect: ACPDialect) {
        if let title = update.text("title") { self.title = title }
        if let named = update.text("name") ?? dialect.toolName(update) { name = named }
        // Before it says more, some give the tool's name as the title.
        if name == nil, dialect.tools[title] != nil { name = title }
        if let kind = update.text("kind") { self.kind = kind }
        if let input = update.object("rawInput") { self.input = input }
        if update["locations"] is [Any] { places = update.objects("locations") }
        if update["content"] is [Any] { content = update.objects("content") }
        if let raw = update["rawOutput"], !(raw is NSNull) { rawOutput = raw }
        if let status = update.text("status") { self.status = status }
    }
}

/// Says what an agent's steps did, in the words the chat has for Claude's.
struct ACPSteps {
    let dialect: ACPDialect
    let folder: String
    let files: ACPFiles

    /// The step as the chat shows it, and the other files the same step changed.
    func call(_ step: ACPStep) -> (call: ToolCall, others: [FileChange]) {
        var call = words(step)
        call.began = step.began
        call.path = call.path.map(absolute)
        switch step.status {
        case "completed": call.state = step.goesOn ? .running : .done
        case "failed": call.state = .failed
        default: call.state = .running
        }
        let raw = step.rawOutput as? ACPObject
        let changes = step.content.filter { $0.text("type") == "diff" }.compactMap { change($0, done: step.status == "completed") }
        if let first = changes.first {
            call.change = first
            if ![.edit, .write].contains(call.kind) || (call.kind == .write) != first.isNew {
                let made = ToolWords.call(first.isNew ? "Write" : "Edit", ["file_path": first.path])
                (call.kind, call.verb, call.path, call.detail) = (made.kind, made.verb, first.path, first.path)
                call.title = first.isNew ? "Created \((first.path as NSString).lastPathComponent)" : made.title
            }
        }
        if call.kind == .command, step.status == "completed", let code = raw?.whole("exit_code") ?? raw?.whole("exitCode"), code != 0 { call.state = .failed }
        // Before a step runs, some only repeat there what it's for.
        if step.status != "pending" { call.output = output(step, raw, call) }
        if let refused = step.refused { (call.state, call.output) = (.failed, refused) }
        if call.kind == .helper, let raw { call.spent = spent(raw) }
        if let block = step.content.compactMap({ $0.object("content") }).first(where: { $0.text("type") == "image" }) {
            call.picture = block.text("data").flatMap { Data(base64Encoded: $0) }.flatMap(SeenPicture.small)
        } else if call.kind == .read, call.state == .done, step.told?.picture == nil, let path = call.path, ArtifactLink.isPicture(path) {
            call.picture = files.picture(path)
        } else {
            call.picture = step.told?.picture
        }
        if call.picture != nil { call.output = "" }
        return (call, Array(changes.dropFirst()))
    }

    private func spent(_ raw: ACPObject) -> Spent? {
        guard let time = raw.whole("duration_ms") else { return nil }
        return Spent(seconds: max(1, time / 1000), tokens: raw.whole("tokens_used"), steps: raw.whole("tool_calls"))
    }

    // MARK: Words

    private func words(_ step: ACPStep) -> ToolCall {
        let tool = step.name.flatMap { dialect.tools[$0] }
        if let words = tool?.words { return other(words, details(step.input)) }
        guard let tool else { return plain(step) }
        var input = step.input
        for (theirs, ours) in tool.fields { if let value = step.input[theirs] { input[ours] = value } }
        switch tool.name {
        case "LS":
            let path = absolute(input.text("path") ?? folder)
            var call = ToolCall(kind: .search, title: path == folder ? "Looked in the folder" : "Looked in \((path as NSString).lastPathComponent)", detail: path)
            call.words = call.title
            return call
        case "MCP": return connection(server: input.text("server"), tool: input.text("tool") ?? step.title, input.object("input") ?? [:])
        case "TodoWrite": input["todos"] = Self.todos(input.objects("todos")).map { ["content": $0.text, "status": $0.state == .done ? "completed" : "pending"] }
        case "AskUserQuestion":
            var call = ToolCall(kind: .question, title: "\(dialect.maker.name) asked", detail: "")
            call.questions = input.objects("questions").compactMap { asked in
                asked.text("question").map { .init(text: $0, options: asked.objects("options").compactMap { $0.text("label") } + (asked["options"] as? [Any] ?? []).compactMap { $0 as? String }) }
            }
            // What was answered comes with the answer.
            for (index, question) in (step.told?.questions ?? []).enumerated() where call.questions.indices.contains(index) { call.questions[index].answer = question.answer }
            return call
        case "ExitPlanMode":
            return ToolCall(kind: .plan, title: "\(dialect.maker.name)'s plan", detail: input.text("plan") ?? step.told?.detail ?? "")
        default: break
        }
        return ToolWords.call(tool.name, input)
    }

    /// A tool only its kind is known of.
    private func plain(_ step: ACPStep) -> ToolCall {
        let input = step.input, title = step.title.replacingOccurrences(of: "`", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        let path = step.places.first?.text("path") ?? input.text(["path", "file_path", "filePath", "file", "Path"])
        if let name = step.name, name.contains("__") { return connection(server: nil, tool: name, input) }
        switch step.kind {
        case "execute":
            guard let command = input.text(["command", "cmd", "script"]) ?? title.nonEmpty else { break }
            return ToolWords.call("Bash", ["command": command, "description": input.text("description") ?? ""])
        case "read": if let path { return ToolWords.call("Read", ["file_path": path]) }
        case "edit": if let path { return ToolWords.call("Edit", ["file_path": path]) }
        case "delete", "move":
            guard let path else { break }
            let name = (path as NSString).lastPathComponent
            return other(step.kind == "delete" ? "Deleted \(name)" : title.nonEmpty ?? "Moved \(name)", path)
        case "search": if let sought = input.text(["pattern", "query"]) { return ToolWords.call("Grep", ["pattern": sought, "path": path ?? ""]) }
        case "fetch":
            if let url = input.text(["url", "uri"]) { return ToolWords.call("WebFetch", ["url": url]) }
            if let query = input.text("query") { return ToolWords.call("WebSearch", ["query": query]) }
        default: break
        }
        return other(title.nonEmpty ?? step.name.map { "Used \($0)" } ?? "Used a tool", details(input))
    }

    private func other(_ words: String, _ detail: String) -> ToolCall {
        var call = ToolCall(kind: .other, title: words, detail: detail)
        call.words = words
        return call
    }

    /// A tool of a connection (MCP): "notes" and "find_note", or both in one name.
    private func connection(server: String?, tool: String, _ input: ACPObject) -> ToolCall {
        guard let used = Self.names(server, tool) else { return other(tool, details(input)) }
        return ToolWords.call("mcp__\(used.server)__\(used.tool)", input)
    }

    private static func names(_ server: String?, _ tool: String) -> (server: String, tool: String)? {
        if let server { return (server, tool) }
        var parts = tool.components(separatedBy: "__").filter { !$0.isEmpty }
        if parts.first == "mcp" { parts.removeFirst() }
        return parts.count > 1 ? (parts[0], parts.dropFirst().joined(separator: "__")) : nil
    }

    /// What it gives that tool.
    func given(_ step: ACPStep) -> ACPObject {
        guard let field = step.name.flatMap({ dialect.tools[$0] })?.fields.first(where: { $0.value == "input" })?.key else { return step.input }
        return step.input.object(field) ?? [:]
    }

    /// Which connection's tool a step uses, if it does.
    func used(_ step: ACPStep) -> (server: String, tool: String)? {
        guard let name = step.name else { return nil }
        guard let tool = dialect.tools[name] else { return Self.names(nil, name) }
        guard tool.name == "MCP" else { return nil }
        func field(_ ours: String) -> String? { tool.fields.first { $0.value == ours }.flatMap { step.input.text($0.key) } }
        return field("tool").flatMap { Self.names(field("server"), $0) }
    }

    private func details(_ input: ACPObject) -> String {
        guard !input.isEmpty, let data = try? JSONSerialization.data(withJSONObject: input, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else { return "" }
        return ToolWords.cut(String(decoding: data, as: UTF8.self), 8_000)
    }

    /// Its to-dos, from the protocol's plan or from the tool that writes them.
    static func todos(_ entries: [ACPObject]) -> [TodoItem] {
        entries.enumerated().compactMap { index, entry in
            guard let text = entry.text(["content", "title"]) else { return nil }
            let state: TodoItem.State = switch entry.text("status") {
            case "completed", "done", "skipped", "failed": .done
            case "in_progress": .doing
            default: .waiting
            }
            return TodoItem(id: "\(index)", text: text, state: state)
        }
    }

    // MARK: What came back

    private func output(_ step: ACPStep, _ raw: ACPObject?, _ call: ToolCall) -> String {
        if [.question, .plan, .todos].contains(call.kind) || (call.kind == .edit || call.kind == .write) && step.status != "failed" { return "" }
        // A helper's answer, without what's added for the agent that asked it. Before that, it only says it has started.
        if call.kind == .helper, step.goesOn { return "" }
        if call.kind == .helper, step.status == "completed", let said = raw?.text("output") { return ChatTranscript.clip(said) }
        let blocks = step.content.filter { $0.text("type") == "content" }.compactMap { $0.object("content") }.compactMap(Self.text)
        var text = blocks.joined(separator: "\n")
        if text.isEmpty { text = raw.flatMap(dialect.output) ?? step.rawOutput as? String ?? "" }
        text = text.own
        if text.contains(byte: 0x0D) { text = text.replacingOccurrences(of: "\r\n", with: "\n").own }
        text = ChatTranscript.plain(text)
        if call.kind == .command, let preamble = dialect.outputPreamble { text = text.replacingOccurrences(of: preamble, with: "", options: .regularExpression) }
        return ChatTranscript.clip(text)
    }

    /// The words in a piece of content.
    static func text(_ block: ACPObject) -> String? {
        switch block.text("type") {
        case "text": block.text("text")
        case "resource": block.object("resource")?.text("text")
        case "resource_link": block.text("uri").map { "[\(block.text(["title", "name"]) ?? $0)](\($0))" }
        default: nil
        }
    }

    // MARK: Edits

    private func change(_ diff: ACPObject, done: Bool) -> FileChange? {
        guard let path = diff.text("path").map(absolute), let new = diff.text("newText") else { return nil }
        let old = diff.text("oldText"), meta = diff.object("_meta")
        if dialect.sendsWholeFiles || old == nil { return ACPDiff.change(path: path, old: old, new: new) }
        // Where the piece is in the file: it says so itself, or the file does.
        if let spots = meta?.objects("details"), !spots.isEmpty {
            let parts = spots.map { spot in
                ACPDiff.change(path: path, old: spot.text("old_string") ?? "", new: spot.text("new_string") ?? "",
                               place: .init(old: spot.whole("old_line") ?? 1, new: spot.whole("new_line") ?? 1, before: spot.text("context_before") ?? "", after: spot.text("context_after") ?? "", prefix: spot.text("line_prefix") ?? ""))
            }
            return FileChange(path: path, isNew: parts.count == 1 && parts[0].isNew, lines: Array(parts.map(\.lines).joined(separator: [.init(.gap, "")])))
        }
        if let line = meta?.whole("new_line") { return ACPDiff.change(path: path, old: old, new: new, place: .init(old: meta?.whole("old_line") ?? line, new: line)) }
        let piece = done ? new : old ?? "", whole = files.text(path)
        if whole == piece || (piece.isEmpty && !done) { return ACPDiff.change(path: path, old: old, new: new) }
        guard !piece.isEmpty, let whole, let place = Self.place(of: piece, in: whole) else { return ACPDiff.change(path: path, old: old, new: new, numbered: false) }
        return ACPDiff.change(path: path, old: old, new: new, place: place)
    }

    /// Where a piece is in a file, if it's there once.
    static func place(of piece: String, in whole: String) -> ACPDiff.Place? {
        guard let range = whole.range(of: piece), whole.range(of: piece, range: range.upperBound..<whole.endIndex) == nil else { return nil }
        let head = whole[..<range.lowerBound], start = head.lastIndex(of: "\n").map { head.index(after: $0) } ?? head.startIndex
        let above = head[..<start], line = above.utf8.lazy.filter { $0 == 0x0A }.count + 1
        let before = above.split(separator: "\n", omittingEmptySubsequences: false).suffix(4).joined(separator: "\n")
        let tail = whole[range.upperBound...].split(separator: "\n", maxSplits: 4, omittingEmptySubsequences: false).map(String.init)
        return .init(old: line, new: line, before: before, after: tail.dropFirst().prefix(3).joined(separator: "\n"), prefix: String(head[start...]), suffix: tail[0])
    }

    /// Agents give whole paths, addresses of files, or paths from the folder.
    func absolute(_ path: String) -> String {
        if path.hasPrefix("file://"), let url = URL(string: path) { return url.path }
        return path.hasPrefix("/") || path.isEmpty ? path : folder + "/" + (path == "." ? "" : path)
    }
}

/// What the engine reads from this Mac; tests have their own.
struct ACPFiles: Sendable {
    /// A text file that's being changed.
    var text: @Sendable (String) -> String?
    /// A picture an agent looked at, small.
    var picture: @Sendable (String) -> Data?

    static let disk = ACPFiles(
        text: { path in
            guard let size = try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int, size < 2_000_000 else { return nil }
            return try? String(contentsOfFile: path, encoding: .utf8)
        },
        picture: { path in
            guard let size = try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int, size < 40_000_000 else { return nil }
            return (try? Data(contentsOf: URL(fileURLWithPath: path))).flatMap(SeenPicture.small)
        })
    static let none = ACPFiles(text: { _ in nil }, picture: { _ in nil })
}
