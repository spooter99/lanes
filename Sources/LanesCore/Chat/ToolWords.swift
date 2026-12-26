import Foundation

/// Says what Claude's tools did in plain words.
enum ToolWords {
    static func call(_ name: String, _ input: [String: Any]) -> ToolCall {
        func text(_ key: String) -> String { (input[key] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        func short(_ s: String, _ n: Int = 70) -> String {
            let line = s.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
            return line.count > n ? line.prefix(n).trimmingCharacters(in: .whitespaces) + "…" : line
        }
        func file(_ kind: ToolCall.Kind, _ verb: String, _ key: String = "file_path") -> ToolCall {
            let path = text(key)
            var call = ToolCall(kind: kind, title: "\(verb) \((path as NSString).lastPathComponent)", detail: path)
            call.path = path.isEmpty ? nil : path
            call.verb = kind == .edit ? "Edit" : kind == .write ? "Write" : "Read"
            return call
        }
        /// A step whose row is a verb and a chip, or only words.
        func step(_ kind: ToolCall.Kind, _ title: String, _ detail: String, verb: String = "", chip: String? = nil, words: String = "") -> ToolCall {
            var call = ToolCall(kind: kind, title: title, detail: detail)
            call.verb = verb
            call.chip = chip
            call.words = words
            return call
        }
        switch name {
        case "Bash", "PowerShell", "BashOutput", "Monitor":
            let command = text("command")
            if let said = text("description").nonEmpty { return step(.command, said, command, words: short(said, 160)) }
            guard !command.isEmpty else { return step(.command, "Ran a command", "", words: "Ran a command") }
            return step(.command, "Ran " + short(command, 48), command, verb: "Run", chip: short(command, 160))
        case "Read": return file(.read, "Read")
        case "Edit", "MultiEdit":
            var call = file(.edit, "Edited")
            // Until the exact lines arrive with the result.
            if let path = call.path, !text("new_string").isEmpty || !text("old_string").isEmpty {
                let old = (input["old_string"] as? String ?? "").split(separator: "\n", omittingEmptySubsequences: false)
                let new = (input["new_string"] as? String ?? "").split(separator: "\n", omittingEmptySubsequences: false)
                call.change = FileChange(path: path, isNew: false, lines: old.map { .init(.removed, String($0)) } + new.map { .init(.added, String($0)) })
            }
            return call
        case "NotebookEdit": return file(.edit, "Edited", "notebook_path")
        case "Write": return file(.write, "Created")
        case "Grep": return step(.search, "Searched for “\(short(text("pattern"), 40))”", text("path"), verb: "Search", chip: short(text("pattern"), 120))
        case "Glob": return step(.search, "Looked for \(short(text("pattern"), 40))", text("path"), verb: "Find", chip: short(text("pattern"), 120))
        case "WebSearch":
            let title = "Searched the web for “\(short(text("query"), 80))”"
            return step(.web, title, text("query"), words: title)
        case "WebFetch":
            let host = URL(string: text("url"))?.host
            return step(.web, "Read \(host ?? "a web page")", text("url"), verb: "Read", chip: host.map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 } ?? "a web page")
        case "Agent", "Task":
            let task = short(text("description").nonEmpty ?? "a side task")
            var call = step(.helper, "Agent: \(task)", text("prompt"), verb: "Agent", words: task)
            call.agent = text("subagent_type").nonEmpty
            return call
        case "Workflow":
            // Its script begins with what it's called and what it does.
            let script = String((input["script"] as? String ?? "").prefix(4000))
            func meta(_ key: String) -> String? { script.firstMatch(of: try! Regex("\\b" + key + #"\s*:\s*['"`]([^'"`]+)"#, as: (Substring, Substring).self)).map { String($0.1) } }
            let name = text("name").nonEmpty ?? meta("name") ?? "workflow"
            var call = step(.workflow, "Workflow: \(name)", "", verb: "Workflow", words: meta("description") ?? name)
            call.agent = name
            return call
        case "Skill":
            let title = "Used the \(text("skill")) skill"
            return step(.other, title, text("args"), words: title)
        case "SendMessage":
            let to = text("to").nonEmpty ?? text("recipient")
            let title = to.isEmpty || to == "*" || to.count > 40 ? "Wrote to an agent" : "Wrote to \(to)"
            return step(.other, title, text("message").nonEmpty ?? text("content"), words: title)
        case "TaskStop", "KillShell", "KillBash": return step(.other, "Stopped something in the background", "", words: "Stopped something in the background")
        case "ScheduleWakeup":
            let wait = (input["delaySeconds"] as? NSNumber).map { ShortDuration.words($0.intValue) }
            let title = wait.map { "Will carry on in \($0)" } ?? "Will carry on later"
            return step(.other, title, text("reason"), words: title)
        case "CronCreate": return step(.other, "Scheduled something for later", text("prompt"), words: "Scheduled something for later")
        case "CronDelete": return step(.other, "Cancelled something scheduled", "", words: "Cancelled something scheduled")
        case "RemoteTrigger": return step(.other, "Looked after scheduled work on claude.ai", details(input), words: "Looked after scheduled work on claude.ai")
        case "EnterWorktree":
            let title = "Moved into its own copy of the project"
            return step(.other, title, text("name").nonEmpty ?? text("path"), words: title)
        case "ExitWorktree": return step(.other, "Went back to the project itself", "", words: "Went back to the project itself")
        case "EnterPlanMode": return step(.other, "Started on a plan", "", words: "Started on a plan")
        case "PushNotification": return step(.other, "Sent you a notification", text("message"), words: "Sent you a notification")
        case "SendUserFile":
            let paths = input["files"] as? [String] ?? []
            let title = paths.count > 1 ? "Sent you \(paths.count) files" : "Sent you a file"
            var call = step(.sent, title, text("caption"), words: title)
            call.files = paths.filter { $0.hasPrefix("/") }.map { SentFile(path: $0) }
            return call
        case "LSP": return step(.search, "Looked something up in the code", text("filePath"), words: "Looked something up in the code")
        case "ReadMcpResourceTool":
            let title = "Read something from \(text("server").nonEmpty ?? "a connection")"
            return step(.other, title, text("uri"), words: title)
        case "ReportFindings": return step(.other, "Wrote up what it found", details(input), words: "Wrote up what it found")
        case "ToolSearch": return step(.own, "Looked for a tool", text("query"), words: "Looked for a tool")
        case "ReadNotifications", "McpEvents": return step(.own, "Checked for news", details(input), words: "Checked for news")
        case "ListAgents": return step(.own, "Checked who's at work", "", words: "Checked who's at work")
        case "WaitForMcpServers": return step(.own, "Waited for its connections", "", words: "Waited for its connections")
        case "ListMcpResourcesTool", "ListConnectors", "SearchMcpRegistry", "ListPlugins", "SearchPlugins", "ListSkills", "SearchSkills", "CronList", "TaskOutput", "AgentOutputTool",
             "StructuredOutput", "SubagentHandback":
            let title = inWords(name)
            return step(.own, title, details(input), words: title)
        case "TodoWrite":
            let todos = input["todos"] as? [[String: Any]] ?? []
            let list = todos.map { "- [\($0["status"] as? String == "completed" ? "x" : " ")] \($0["content"] as? String ?? "")" }.joined(separator: "\n")
            return step(.todos, "Updated to-dos", list, verb: "Updated to-dos", words: todos.count == 1 ? "1 item" : "\(todos.count) items")
        case "TaskCreate":
            let subject = short(text("subject"), 100)
            return step(.todos, "Added a to-do: \(subject)", text("description"), verb: "Added to-do", words: subject)
        case "TaskUpdate", "TaskList", "TaskGet":
            let said = text("status") == "completed" ? "Finished a to-do" : text("status") == "in_progress" ? "Started a to-do" : name == "TaskUpdate" ? "Changed a to-do" : "Looked at the to-dos"
            return step(.todos, said, "", words: said)
        case "ExitPlanMode": return ToolCall(kind: .plan, title: "Claude's plan", detail: text("plan"))
        case "AskUserQuestion":
            var call = ToolCall(kind: .question, title: "Claude asked", detail: "")
            call.questions = (input["questions"] as? [[String: Any]] ?? []).compactMap { q in
                guard let text = q["question"] as? String else { return nil }
                return .init(text: text, options: (q["options"] as? [[String: Any]] ?? []).compactMap { $0["label"] as? String })
            }
            return call
        default: break
        }
        if name == "Artifact" || (name.lowercased().contains("artifact") && name.contains("publish")) {
            let files = input["files"] as? [[String: Any]] ?? []
            let path = text("file_path").nonEmpty ?? (files.first { $0["as"] as? String == "index.html" } ?? files.first)?["path"] as? String
            let title = text("title").nonEmpty ?? path.map { ($0 as NSString).lastPathComponent } ?? "Artifact"
            var call = step(.artifact, "Made “\(short(title, 50))”", path ?? "", words: "Made “\(short(title, 80))”")
            call.artifact = ArtifactLink(title: title, path: path)
            return call
        }
        if name.hasPrefix(LeadTools.prefix) { return LeadTools.call(String(name.dropFirst(LeadTools.prefix.count)), input) }
        if name.hasPrefix("mcp__") {
            let parts = name.dropFirst(5).components(separatedBy: "__")
            let words = { (s: String) in s.replacingOccurrences(of: "claude_ai_", with: "").replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ") }
            let server = words(parts.first ?? ""), tool = words(parts.dropFirst().joined(separator: " "))
            let title = "\(server.prefix(1).uppercased() + server.dropFirst()): \(tool)"
            var call = step(.other, title, details(input), words: title)
            call.server = parts.first.map { $0.replacingOccurrences(of: "claude_ai_", with: "").replacingOccurrences(of: "_", with: " ") }
            return call
        }
        return step(.other, inWords(name), details(input), words: inWords(name))
    }

    /// A tool Lanes doesn't know, by its name in plain letters: "ListConnectors" says "List connectors".
    private static func inWords(_ name: String) -> String {
        let plain = name.replacingOccurrences(of: #"(?<=[a-z0-9])(?=[A-Z])"#, with: " ", options: .regularExpression).replacingOccurrences(of: "_", with: " ")
        guard let first = plain.split(separator: " ").first, plain.contains(" ") else { return "Used \(name)" }
        return first + plain.dropFirst(first.count).lowercased()
    }

    static func details(_ input: [String: Any]) -> String {
        guard !input.isEmpty, let data = try? JSONSerialization.data(withJSONObject: input, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else { return "" }
        return cut(String(decoding: data, as: UTF8.self), 2_000)
    }

    /// Text cut to size, and how much of it isn't there: what the person is asked about never ends without a sign.
    static func cut(_ text: String, _ most: Int) -> String {
        guard text.count > most else { return text }
        return text.prefix(most) + "\n[… and \(text.count - most) more characters]"
    }

    /// The exact lines changed, from Claude Code's own record of the edit.
    static func change(_ info: [String: Any]) -> FileChange? {
        guard let path = info["filePath"] as? String else { return nil }
        let isNew = info["type"] as? String == "create"
        var lines: [FileChange.Line] = []
        for (n, hunk) in (info["structuredPatch"] as? [[String: Any]] ?? []).enumerated() {
            guard let texts = hunk["lines"] as? [String] else { continue }
            var old = hunk["oldStart"] as? Int ?? 1, new = hunk["newStart"] as? Int ?? 1
            if n > 0 { lines.append(.init(.gap, "")) }
            for text in texts {
                let rest = String(text.dropFirst())
                switch text.first {
                case "+": lines.append(.init(.added, rest, new)); new += 1
                case "-": lines.append(.init(.removed, rest, old)); old += 1
                case "\\": continue
                default: lines.append(.init(.same, rest, new)); old += 1; new += 1
                }
            }
        }
        if lines.isEmpty, isNew, let content = info["content"] as? String {
            // The end of the last line isn't one more line.
            let texts = content.split(separator: "\n", omittingEmptySubsequences: false), whole = texts.count > 1 && texts.last?.isEmpty == true ? texts.dropLast() : texts[...]
            lines = whole.prefix(2_000).enumerated().map { .init(.added, String($1), $0 + 1) }
        }
        return lines.isEmpty ? nil : FileChange(path: path, isNew: isNew, lines: lines)
    }
}
