import Foundation

/// The tools of a project's agent (`lanes-tools`), in the words its steps have in the chat.
public enum LeadTools {
    /// Their server's name.
    public static let server = "lanes"
    /// How Claude Code names them.
    static let prefix = "mcp__\(server)__"
    static let started = "Started "

    public static func call(_ tool: String, _ input: [String: Any]) -> ToolCall {
        func text(_ key: String) -> String? { (input[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty }
        let words = switch tool {
        case "list_agents": "Looked at who's ready"
        case "list_chats": "Looked over the chats"
        case "start_chat": started + (text("title").map { "“\($0)”" } ?? "a chat")
        case "read_chat": "Read a chat"
        case "message_chat": "Wrote to a chat"
        case "stop_chat": "Stopped a chat"
        case "resolve_chat": input["reopen"] as? Bool == true ? "Opened a chat again" : "Marked a chat as done with"
        case "add_file": "Added " + (text("name") ?? text("path").map { ($0 as NSString).lastPathComponent } ?? "a file") + " to the project"
        case "wait_for_chats": "Waited for the chats"
        default: tool.replacingOccurrences(of: "_", with: " ")
        }
        var call = ToolCall(kind: .other, title: "Lanes: " + words.prefix(1).lowercased() + words.dropFirst(), detail: ToolWords.details(input))
        (call.words, call.server) = (words, server)
        return call
    }

    /// The same once Lanes has answered: the answer names the chat, or says it waits in line. nil for any other step.
    static func words(_ call: ToolCall) -> String? {
        guard call.server == server, call.state == .done else { return nil }
        if call.words.hasPrefix(started), call.output.contains("waits its turn") { return "Lined up " + call.words.dropFirst(started.count) }
        guard call.words.contains("a chat"), let name = call.output.firstMatch(of: #/“([^”]+)”/#) else { return nil }
        return call.words.replacingOccurrences(of: "a chat", with: "“\(name.1)”")
    }

    /// Where a file ended up that it added to the project: Lanes' answer ends with the whole path.
    static func addedFile(_ call: ToolCall) -> String? {
        guard call.server == server, call.state == .done, call.words.hasPrefix("Added "), let path = call.output.firstRange(of: " to the project's files: /") else { return nil }
        return String(call.output[call.output.index(before: path.upperBound)...].prefix { !$0.isNewline })
    }

    /// While it's under way: "Starting “Checkout totals”". nil for any other step.
    static func doing(_ call: ToolCall) -> String? {
        guard call.server == server, let verb = call.words.split(separator: " ").first else { return nil }
        let now = ["Started": "Starting", "Looked": "Looking", "Read": "Reading", "Wrote": "Writing", "Stopped": "Stopping", "Marked": "Marking", "Opened": "Opening", "Added": "Adding", "Waited": "Waiting"]
        return (now[String(verb)] ?? String(verb)) + call.words.dropFirst(verb.count)
    }

    /// The question to the person when an agent isn't let without asking: who gets what, and all of what it's given. A chat
    /// is named by its id in brackets, which the window shows by its title.
    static func question(_ tool: String, _ input: [String: Any]) -> (title: String, reason: String?, detail: String?) {
        func text(_ key: String) -> String? { (input[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty }
        let known = ["chat", "title", "task", "message", "name", "path", "text", "from_chat", "agent"]
        // Set by hand, how it works is worth knowing too: "model: big", "own_copy: false".
        let others = input.keys.sorted().filter { !known.contains($0) }.map { "\($0): \(CodexJSON.plain(input[$0]!))" }
        let about = known.dropLast().compactMap { key in text(key).map { key == "chat" ? "[\($0)]" : key == "from_chat" ? "With the work of [\($0)], in a copy of its own" : $0 } } + others
        guard tool == "start_chat" else { return (asks(tool) + "?", nil, about.isEmpty ? nil : ToolWords.cut(about.joined(separator: "\n"), 20_000)) }
        // It can be another company than the one that has this conversation.
        let maker = text("agent").flatMap { Mention.maker(named: $0.lowercased()) }
        let reason = (maker.map { "\($0.company) gets" } ?? "The project's usual agent does it. Its company gets") + " this task, and the project's instructions and memory."
        return (maker.map { "Start a chat with \($0.name)?" } ?? "Start a chat?", reason, about.isEmpty ? nil : ToolWords.cut(about.joined(separator: "\n"), 20_000))
    }

    /// What Claude Code's own question is about, from its heading: "Tool use", then "lanes - start_chat(title: …) (MCP)".
    /// nil when it isn't one of these tools.
    public static func asked(on heading: [String]) -> String? {
        guard heading.first == "Tool use", let line = heading.dropFirst().first(where: { !$0.isEmpty }), let call = line.prefixMatch(of: #/lanes - ([a-z_ ]+?)\s*\(/#) else { return nil }
        let tool = call.1.replacingOccurrences(of: " ", with: "_")
        return ["start_chat", "message_chat", "stop_chat", "resolve_chat", "add_file"].contains(tool) ? asks(tool) : nil
    }

    /// What it wants to do, in a few words.
    static func asks(_ tool: String) -> String {
        switch tool {
        case "start_chat": "Start a chat"
        case "message_chat": "Write to a chat"
        case "stop_chat": "Stop a chat"
        case "resolve_chat": "Mark a chat as done with"
        case "add_file": "Add a file to the project"
        default: "Look at the project's chats"
        }
    }
}
