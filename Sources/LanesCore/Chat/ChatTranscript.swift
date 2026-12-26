import Foundation

/// Reads a conversation from the file Claude Code saves as it goes (`projects/<folder>/<id>.jsonl`),
/// for the chat view. Only what was added since the last read is read again.
///
/// The file's format isn't documented and can change (PLAN.md §4.9). So anything it doesn't
/// recognise is skipped, and the terminal, one key away, always shows the conversation itself.
public struct ChatTranscript: Equatable, Sendable {
    public private(set) var items: [ChatItem] = []
    /// How far the file has been read: always the end of a complete line.
    public private(set) var offset: UInt64 = 0
    /// The last bytes read, to see when the file was rewritten rather than added to.
    private var tail = Data()
    /// Only the newest part of a very long conversation has been read.
    public private(set) var isPartial = false
    /// What Claude left running beside the conversation, and what came of it.
    public private(set) var tasks: [SideTask] = []
    /// The list Claude keeps for itself.
    public private(set) var todos: [TodoItem] = []
    /// A helper's own conversation, which the main one leaves out.
    private let ofHelper: Bool
    /// Calls about tasks and to-dos, until their results.
    private var asks: [String: Ask] = [:]
    private struct Ask: Equatable, Sendable {
        var name: String
        var subject = ""
        var doing: String? = nil
        var task: String? = nil
    }
    /// How many items there were after each record, to see when the conversation went back (/rewind).
    private var positions: [String: Int] = [:]
    /// Where each tool call is, for its result.
    private var calls: [String: Int] = [:]
    /// The first item that isn't as it was before the last look at the file (`items.count` when only nothing or more came).
    public var changedFrom: Int { touched.from }
    private var touched = Touched()
    /// How it came to be what it is, which says nothing about what it is.
    private struct Touched: Equatable, Sendable {
        var from = 0
        static func == (a: Touched, b: Touched) -> Bool { true }
    }

    /// The longest output kept for a step.
    static let maxOutput = 24_000
    static let maxImage = 4_000_000

    public init(ofHelper: Bool = false) { self.ofHelper = ofHelper }

    /// Reads what was added to `file`. A file that shrank or was rewritten is read from the start.
    /// With `newest`, a first read of a file longer than that begins that far from its end, at a whole line.
    public func updated(from file: URL, newest: UInt64? = nil) -> ChatTranscript {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return self }
        defer { try? handle.close() }
        var result = self
        guard let size = try? handle.seekToEnd() else { return self }
        if size < result.offset || !result.goesOn(in: handle) { result = ChatTranscript(ofHelper: ofHelper) } else { result.touched.from = result.items.count }
        if let newest, result.offset == 0, size > newest {
            guard (try? handle.seek(toOffset: size - newest)) != nil else { return result }
            var skipped: UInt64 = 0
            while let chunk = try? handle.read(upToCount: 1 << 20), !chunk.isEmpty {
                if let newline = chunk.firstIndex(of: 0x0A) { skipped += UInt64(newline - chunk.startIndex) + 1; break }
                skipped += UInt64(chunk.count)
            }
            result.offset = size - newest + skipped
            result.isPartial = true
        }
        guard size > result.offset, (try? handle.seek(toOffset: result.offset)) != nil else { return result }
        var pending = Data()
        var consumed = result.offset
        while let chunk = try? handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            pending.append(chunk)
            var start = pending.startIndex
            while let newline = pending[start...].firstIndex(of: 0x0A) {
                autoreleasepool { result.consume(pending[start..<newline]) }
                start = pending.index(after: newline)
            }
            consumed += UInt64(start - pending.startIndex)
            if start > pending.startIndex { result.tail = Data(pending[max(pending.startIndex, start - 96)..<start]) }
            pending = Data(pending[start...])
        }
        result.offset = consumed
        return result
    }

    /// Whether what was read last is still where it was.
    private func goesOn(in handle: FileHandle) -> Bool {
        guard !tail.isEmpty, (try? handle.seek(toOffset: offset - UInt64(tail.count))) != nil else { return true }
        return (try? handle.read(upToCount: tail.count)) == tail
    }

    private static let typePrefix = Data(#"{"type":""#.utf8)
    private static let wanted = ["user\"", "assistant\"", "system\"", "attachment\"", "queue-operation\""].map { Data($0.utf8) }

    mutating func consume(_ line: Data) {
        // Claude Code's own bookkeeping starts with its type and can be very large: skip it unread.
        if line.starts(with: Self.typePrefix) {
            let rest = line.dropFirst(Self.typePrefix.count)
            guard Self.wanted.contains(where: { rest.starts(with: $0) }) else { return }
        }
        guard let o = try? JSONSerialization.jsonObject(with: line) as? [String: Any], let type = o["type"] as? String else { return }
        // A helper's own conversation isn't this one.
        guard ofHelper || o["isSidechain"] as? Bool != true else { return }
        let id = o["uuid"] as? String
        let date = (o["timestamp"] as? String).flatMap(Self.date)
        defer { if let id { positions[id] = items.count } }
        // What an agent is asked: anything before it is what it was told of the conversation it comes from.
        if ofHelper, type == "user", o["brief"] != nil {
            if calls.isEmpty { items = []; touched.from = 0 }
            let text = AgentReport.brief(Self.prompt((o["message"] as? [String: Any])?["content"]).0)
            if !text.isEmpty { items.append(ChatItem(id: id ?? UUID().uuidString, date: date, body: .user(text: text, images: []))) }
            return
        }
        switch type {
        case "user": user(o, id: id ?? UUID().uuidString, date: date)
        case "assistant": assistant(o, id: id ?? UUID().uuidString, date: date)
        case "queue-operation":
            // The first word that something in the background ended.
            if let text = o["content"] as? String { ended(text, date) }
        case "attachment":
            // A message typed while Claude was working.
            guard let a = o["attachment"] as? [String: Any], a["type"] as? String == "queued_command",
                  a["humanTurn"] as? Bool != false, (a["commandMode"] as? String ?? "prompt") == "prompt" else { return }
            let (text, images) = Self.prompt(a["prompt"])
            ended(text, date)
            guard !text.hasPrefix("<task-notification>"), !text.isEmpty || !images.isEmpty else { return }
            items.append(ChatItem(id: id ?? UUID().uuidString, date: date, body: .said(text, images: images)))
        case "system":
            if (o["subtype"] as? String)?.contains("compact_boundary") == true {
                items.append(ChatItem(id: id ?? UUID().uuidString, date: date, body: .note(.summarised)))
            }
        default: break
        }
    }

    // MARK: Records

    private mutating func user(_ o: [String: Any], id: String, date: Date?) {
        guard let message = o["message"] as? [String: Any] else { return }
        if let blocks = message["content"] as? [[String: Any]], blocks.contains(where: { $0["type"] as? String == "tool_result" }) {
            for block in blocks where block["type"] as? String == "tool_result" { result(block, details: o["toolUseResult"], date: date) }
            return
        }
        // Notes from Claude Code to Claude, and the summary it wrote for itself.
        guard o["isMeta"] as? Bool != true, o["isCompactSummary"] as? Bool != true else { return }
        let (text, images) = Self.prompt(message["content"])
        ended(text, date)
        if text.hasPrefix("[Request interrupted by user") {
            items.append(ChatItem(id: id, date: date, body: .note(.interrupted)))
            return
        }
        if let output = Self.tag("local-command-stdout", in: text) ?? Self.tag("local-command-stderr", in: text) {
            // What the last slash command said.
            if let last = items.indices.last, case .command(let name, "") = items[last].body {
                touched.from = min(touched.from, last)
                items[last].body = .command(name: name, output: Self.plain(output))
            }
            return
        }
        if let name = Self.tag("command-name", in: text) {
            let arguments = Self.tag("command-args", in: text) ?? ""
            goBack(to: o["parentUuid"] as? String)
            items.append(ChatItem(id: id, date: date, body: .command(name: arguments.isEmpty ? name : "\(name) \(arguments)", output: "")))
            return
        }
        guard !text.isEmpty || !images.isEmpty, !text.hasPrefix("<task-notification>"), !text.hasPrefix("<local-command-caveat>") else { return }
        goBack(to: o["parentUuid"] as? String)
        items.append(ChatItem(id: id, date: date, body: .said(text, images: images)))
    }

    /// A message whose parent is an earlier one: the person went back (/rewind, or edited a message),
    /// so what came after that point isn't part of the conversation any more.
    private mutating func goBack(to parent: String?) {
        guard let parent, let position = positions[parent], position < items.count else { return }
        let dropped = items[position...]
        guard dropped.contains(where: {
            switch $0.body { case .user, .text: return true; default: return false }
        }) else { return }
        items.removeSubrange(position...)
        touched.from = min(touched.from, position)
        calls = calls.filter { $0.value < position }
    }

    private mutating func assistant(_ o: [String: Any], id: String, date: Date?) {
        guard let message = o["message"] as? [String: Any], let blocks = message["content"] as? [[String: Any]] else { return }
        for (index, block) in blocks.enumerated() {
            let itemId = index == 0 ? id : "\(id)-\(index)"
            switch block["type"] as? String {
            case "text":
                let text = (block["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).own
                guard !text.isEmpty, text != "No response requested." else { continue }
                items.append(ChatItem(id: itemId, date: date, body: o["isApiErrorMessage"] as? Bool == true ? .note(.error(text)) : .text(text)))
            case "thinking":
                let ms = (o["thinkingDurationMs"] as? NSNumber)?.doubleValue
                items.append(ChatItem(id: itemId, date: date, body: .thinking(seconds: ms.map { Int(($0 / 1000).rounded()) })))
            case "tool_use":
                guard let name = block["name"] as? String, let toolId = block["id"] as? String else { continue }
                // An agent hands its report over with a tool: that's its answer.
                if ofHelper, let report = AgentReport.read(name, block["input"] as? [String: Any] ?? [:]) {
                    items.append(ChatItem(id: itemId, date: date, body: .text(report)))
                    continue
                }
                calls[toolId] = items.count
                asked(name, toolId, block["input"] as? [String: Any] ?? [:])
                var call = ToolWords.call(name, block["input"] as? [String: Any] ?? [:])
                call.toolId = toolId
                call.began = date
                items.append(ChatItem(id: itemId, date: date, body: .tool(call)))
            default: continue
            }
        }
    }

    // MARK: Tasks and to-dos

    /// A call that changes the to-do list, or whose result says what goes on in the background.
    private mutating func asked(_ name: String, _ toolId: String, _ input: [String: Any]) {
        func text(_ key: String) -> String? { (input[key] as? String).flatMap { $0.isEmpty ? nil : $0 } }
        switch name {
        case "TodoWrite":
            todos = (input["todos"] as? [[String: Any]] ?? []).enumerated().map { index, item in
                TodoItem(id: item["id"] as? String ?? "\(index + 1)", text: item["content"] as? String ?? "", doing: item["activeForm"] as? String, state: .init(item["status"] as? String))
            }
        case "TaskCreate":
            asks[toolId] = Ask(name: name, subject: text("subject") ?? "", doing: text("activeForm"))
        case "TaskUpdate":
            guard let id = text("taskId") ?? (input["taskId"] as? Int).map(String.init), let index = todos.firstIndex(where: { $0.id == id }) else { return }
            if text("status") == "deleted" { todos.remove(at: index); return }
            if let status = text("status") { todos[index].state = .init(status) }
            if let subject = text("subject") { todos[index].text = subject }
            if let doing = text("activeForm") { todos[index].doing = doing }
        case "TaskStop", "KillShell", "KillBash":
            asks[toolId] = Ask(name: "stop", task: text("task_id") ?? text("shell_id"))
        case "Monitor", "Workflow":
            asks[toolId] = Ask(name: name)
        default: break
        }
    }

    /// Returns the background task a result began, if it did.
    private mutating func answered(_ toolId: String, _ call: ToolCall, _ info: [String: Any]?, _ output: String, _ date: Date?) -> String? {
        let ask = asks.removeValue(forKey: toolId)
        guard call.state == .done else { return nil }
        func begin(_ id: String, _ kind: SideTask.Kind, _ title: String, output: String? = nil) -> String {
            tasks.removeAll { $0.id == id }
            tasks.append(SideTask(id: id, kind: kind, title: title, detail: call.detail, started: date, output: output))
            return id
        }
        switch ask?.name {
        case "TaskCreate":
            let made = info?["task"] as? [String: Any]
            let id = made?["id"] as? String ?? output.range(of: #"(?<=#)\d+"#, options: .regularExpression).map { String(output[$0]) } ?? "\(todos.count + 1)"
            // A new list begins once the last one is all done.
            if !todos.isEmpty, todos.allSatisfy({ $0.state == .done }) { todos = [] }
            todos.removeAll { $0.id == id }
            todos.append(TodoItem(id: id, text: ask?.subject ?? "", doing: ask?.doing))
            return nil
        case "stop":
            if let index = tasks.firstIndex(where: { $0.id == ask?.task && $0.state == .running }) { tasks[index].state = .stopped; tasks[index].ended = date }
            return nil
        case "Monitor": return (info?["taskId"] as? String).map { begin($0, .watch, call.title) }
        case "Workflow":
            guard let id = info?["taskId"] as? String else { return nil }
            _ = begin(id, .workflow, info?["summary"] as? String ?? info?["workflowName"] as? String ?? "Workflow")
            tasks[tasks.count - 1].folder = info?["transcriptDir"] as? String
            tasks[tasks.count - 1].name = info?["workflowName"] as? String
            return id
        default: break
        }
        if let id = info?["backgroundTaskId"] as? String {
            let path = info?["backgroundOutputPath"] as? String
                ?? output.range(of: #"(?<=written to: )\S+\.output"#, options: .regularExpression).map { String(output[$0]) }
            return begin(id, .command, call.title, output: path)
        }
        if info?["isAsync"] as? Bool == true, let id = info?["agentId"] as? String { let task = begin(id, .helper, call.words.isEmpty ? call.title : call.words)
            tasks[tasks.count - 1].name = call.agent
            return task
        }
        return nil
    }

    private mutating func ended(_ text: String, _ date: Date?) {
        for ending in SideTask.endings(in: text) {
            guard let index = tasks.firstIndex(where: { $0.id == ending.id }) else { continue }
            if tasks[index].state == .running { tasks[index].ended = date }
            tasks[index].state = ending.state
            if let answer = ending.answer { tasks[index].answer = answer }
            if let spent = ending.spent { tasks[index].spent = spent }
        }
    }

    private mutating func result(_ block: [String: Any], details: Any?, date: Date?) {
        guard let toolId = block["tool_use_id"] as? String, let index = calls[toolId], items.indices.contains(index),
              case .tool(var call) = items[index].body else { return }
        call.state = block["is_error"] as? Bool == true ? .failed : .done
        var output = Self.text(block["content"]).own
        let info = details as? [String: Any]
        if call.kind == .command, let stdout = info?["stdout"] as? String {
            output = [stdout, info?["stderr"] as? String ?? ""].filter { !$0.isEmpty }.joined(separator: "\n").own
        }
        call.output = Self.clip(Self.plain(output))
        call.picture = SeenPicture.read(block["content"])
        if call.kind == .sent, let files = info?["attachments"] as? [[String: Any]] {
            // With whole paths, and how big each is.
            call.files = files.compactMap { file in (file["path"] as? String).map { SentFile(path: $0, bytes: file["size"] as? Int) } }
        }
        if call.state == .done, [.edit, .write].contains(call.kind), let info {
            call.change = ToolWords.change(info) ?? call.change
            if call.kind == .write, call.change?.isNew == false { call.title = call.title.replacingOccurrences(of: "Created ", with: "Rewrote ") }
        }
        if call.kind == .question, let answers = info?["answers"] as? [String: Any] {
            for i in call.questions.indices { call.questions[i].answer = answers[call.questions[i].text] as? String }
        }
        if call.kind == .artifact, call.state == .done {
            if let url = Self.artifactURL(in: output) { call.artifact?.url = url }
            // Only something published or saved is worth opening.
            if call.artifact?.url == nil, call.artifact?.path == nil { call.artifact = nil }
        }
        if call.kind == .helper {
            call.helper = info?["agentId"] as? String
            if let ms = info?["totalDurationMs"] as? Double {
                call.spent = Spent(seconds: Int((ms / 1000).rounded()), tokens: info?["totalTokens"] as? Int, steps: info?["totalToolUseCount"] as? Int)
            }
        }
        if let task = answered(toolId, call, info, output, date) { call.task = task }
        items[index].body = .tool(call)
        touched.from = min(touched.from, index)
    }

    // MARK: Text

    static func artifactURL(in text: String) -> URL? {
        guard let range = text.range(of: #"https://claude\.ai/(code/)?(public/)?artifacts?/[A-Za-z0-9-]+"#, options: .regularExpression) else { return nil }
        return URL(string: String(text[range]))
    }

    private static func prompt(_ content: Any?) -> (String, [Data]) {
        if let text = content as? String { return (tidy(text), []) }
        guard let blocks = content as? [[String: Any]] else { return ("", []) }
        let images = blocks.filter { $0["type"] as? String == "image" }.prefix(6).compactMap { block -> Data? in
            guard let source = block["source"] as? [String: Any], let data = source["data"] as? String, data.utf8.count < maxImage else { return nil }
            return Data(base64Encoded: data)
        }
        return (tidy(blocks.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined(separator: "\n\n")), images)
    }

    /// The person's own words: without what Claude Code adds for Claude.
    static func tidy(_ text: String) -> String {
        text.replacingOccurrences(of: #"(?s)<(system-reminder|ide_[a-z_]+)>.*?</\1>"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\[Image #\d+\]\s?"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?s)</?pasted_content[^>]*>"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func text(_ content: Any?) -> String {
        if let text = content as? String { return text }
        return (content as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }.joined(separator: "\n")
    }

    static func tag(_ name: String, in text: String) -> String? {
        guard let open = text.range(of: "<\(name)>"), let close = text.range(of: "</\(name)>", range: open.upperBound..<text.endIndex) else { return nil }
        return text[open.upperBound..<close.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Without colour codes and other terminal control sequences.
    public static func plain(_ text: String) -> String {
        guard text.contains(byte: 0x1B) else { return text }
        return text.replacingOccurrences(of: "\u{1B}\\[[0-9;?]*[ -/]*[@-~]|\u{1B}\\][^\u{07}\u{1B}]*(\u{07}|\u{1B}\\\\)", with: "", options: .regularExpression)
    }

    static func clip(_ text: String) -> String { text.clipped(to: maxOutput) }

    static func date(_ text: String) -> Date? {
        (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))) ?? (try? Date(text, strategy: .iso8601))
    }
}
