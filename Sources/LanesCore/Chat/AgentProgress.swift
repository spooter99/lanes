import Foundation

/// How an agent that Claude handed work to is getting on, read from the conversation Claude Code
/// saves for it as it goes.
public struct AgentProgress: Equatable, Sendable {
    public var started: Date?
    /// The last thing it did or got back.
    public var last: Date?
    /// How much its conversation holds, as Claude Code counts it.
    public var tokens = 0
    /// What it's doing: "Running the tests", "Thinking".
    public var now: String?

    public init() {}

    /// "512", "18.5k", "1.2m".
    public static func short(_ tokens: Int) -> String {
        switch tokens {
        case ..<1000: "\(tokens)"
        case ..<1_000_000: String(format: "%.1fk", Double(tokens) / 1000).replacingOccurrences(of: ".0k", with: "k")
        default: String(format: "%.1fm", Double(tokens) / 1_000_000).replacingOccurrences(of: ".0m", with: "m")
        }
    }
}

/// Follows one agent's file: only what was added is read each time, and of a long one only its end at first.
public struct AgentReader: Sendable {
    public private(set) var progress = AgentProgress()
    private var offset: UInt64 = 0
    /// The first thing it did itself.
    private var first: Date?
    private static let firstLook: UInt64 = 1 << 20

    public init() {}

    public mutating func read(_ path: String) {
        guard let handle = FileHandle(forReadingAtPath: path) else { return }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd(), size != offset else { return }
        if size < offset { self = AgentReader() }
        var skipsFirst = false
        if offset == 0 {
            // Its first lines can be older: what it was told of the conversation it comes from.
            progress.started = (try? FileManager.default.attributesOfItem(atPath: path))?[.creationDate] as? Date
            if size > Self.firstLook { offset = size - Self.firstLook; skipsFirst = true }
        }
        guard (try? handle.seek(toOffset: offset)) != nil, let data = try? handle.readToEnd() else { return }
        // A line still being written waits for its end.
        guard let end = data.lastIndex(of: 0x0A) else { return }
        for (index, line) in data[...end].split(separator: 0x0A).enumerated() where !(skipsFirst && index == 0) { take(line) }
        offset += UInt64(end - data.startIndex) + 1
        // A file that was copied here is younger than what's in it.
        if let first, let started = progress.started, let last = progress.last, started > last.addingTimeInterval(1) { progress.started = first }
    }

    private mutating func take(_ line: Data) {
        // Pictures and long outputs say nothing about how it's getting on.
        guard line.count < 2_000_000, let o = try? JSONSerialization.jsonObject(with: line) as? [String: Any], let type = o["type"] as? String,
              type == "assistant" || type == "user", let message = o["message"] as? [String: Any] else { return }
        if let date = (o["timestamp"] as? String).flatMap(ChatTranscript.date) {
            if type == "assistant" { first = first ?? date }
            progress.last = date
        }
        let blocks = message["content"] as? [[String: Any]] ?? []
        if type == "user" { progress.now = "Thinking"; return }
        if let usage = message["usage"] as? [String: Any] {
            progress.tokens = ["input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens", "output_tokens"].reduce(0) { $0 + (usage[$1] as? Int ?? 0) }
        }
        for block in blocks {
            switch block["type"] as? String {
            case "tool_use" where AgentReport.tools.contains(block["name"] as? String ?? ""): progress.now = "Reporting back"
            case "tool_use": progress.now = ToolWords.call(block["name"] as? String ?? "", block["input"] as? [String: Any] ?? [:]).doing
            case "text": progress.now = "Writing"
            case "thinking": progress.now = "Thinking"
            default: break
            }
        }
    }
}

/// A workflow under way: its parts, and every agent in them.
public struct WorkflowProgress: Equatable, Sendable {
    public struct Agent: Identifiable, Equatable, Sendable {
        public enum State: Equatable, Sendable { case running, done, failed }
        public let id: String
        public var label: String
        public var phase: String?
        public var state: State
        public var progress: AgentProgress
        /// Its own conversation.
        public var file: String
        /// Once it's over, how long it took.
        public var seconds: Int?
    }

    /// In the order the workflow names them; those nothing has begun in yet too.
    public var phases: [String] = []
    public var agents: [Agent] = []
    /// From Claude Code's own record, once it's over.
    public var seconds: Int?
    public var totalTokens: Int?
    /// What it came to, in words.
    public var result: String?

    public init() {}

    public var done: Int { agents.count { $0.state != .running } }
    public var tokens: Int { totalTokens ?? agents.reduce(0) { $0 + $1.progress.tokens } }

    /// The phases with their agents, in order. Agents outside any phase come first, under no name.
    public var parts: [(phase: String?, agents: [Agent])] {
        let loose = agents.filter { agent in agent.phase.map { !phases.contains($0) } ?? true }
        return (loose.isEmpty ? [] : [(nil, loose)]) + phases.map { phase in (phase, agents.filter { $0.phase == phase }) }
    }
}

/// Follows a workflow's folder: its journal says which agents began and answered, and each keeps a
/// conversation there. Once it's over, Claude Code's own record has the sums.
public struct WorkflowReader: Sendable {
    public private(set) var progress = WorkflowProgress()
    private let folder: URL
    private var readers: [String: AgentReader] = [:]
    /// Claude Code's own record of it has been read: nothing changes any more.
    public private(set) var isOver = false

    /// `folder`: `<conversation>/subagents/workflows/<run>`.
    public init(folder: String) { self.folder = URL(fileURLWithPath: folder, isDirectory: true) }

    public mutating func read() {
        guard !isOver else { return }
        let session = folder.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("workflows", isDirectory: true)
        if progress.phases.isEmpty { progress.phases = Self.phases(run: folder.lastPathComponent, in: session.appendingPathComponent("scripts", isDirectory: true)) }
        var agents: [WorkflowProgress.Agent] = []
        let journal = (try? String(contentsOf: folder.appendingPathComponent("journal.jsonl"), encoding: .utf8)) ?? ""
        for line in journal.split(separator: "\n") {
            // An answer can be long, and only its first words matter here.
            guard let o = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any], let id = o["agentId"] as? String, Self.isPlain(id) else { continue }
            switch o["type"] as? String {
            case "started":
                agents.removeAll { $0.id == id }
                agents.append(.init(id: id, label: o["label"] as? String ?? "Agent", phase: o["phase"] as? String, state: .running, progress: AgentProgress(), file: folder.appendingPathComponent("agent-\(id).jsonl").path))
            case "result": if let index = agents.firstIndex(where: { $0.id == id }) { agents[index].state = .done }
            case "error", "failed": if let index = agents.firstIndex(where: { $0.id == id }) { agents[index].state = .failed }
            default: break
            }
        }
        for index in agents.indices {
            readers[agents[index].id, default: AgentReader()].read(agents[index].file)
            agents[index].progress = readers[agents[index].id]?.progress ?? AgentProgress()
            if agents[index].state != .running, let start = agents[index].progress.started, let last = agents[index].progress.last { agents[index].seconds = Int(last.timeIntervalSince(start).rounded()) }
        }
        progress.agents = agents
        finish(session.appendingPathComponent(folder.lastPathComponent + ".json"))
    }

    /// Claude Code writes this when the workflow ends.
    private mutating func finish(_ record: URL) {
        guard let data = try? Data(contentsOf: record), let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let status = o["status"] as? String, status != "running" else { return }
        isOver = true
        progress.seconds = (o["durationMs"] as? Double).map { Int(($0 / 1000).rounded()) }
        progress.totalTokens = o["totalTokens"] as? Int
        progress.result = o["result"].map { String(AgentReport.words($0).prefix(40_000)) }
        for step in o["workflowProgress"] as? [[String: Any]] ?? [] where step["type"] as? String == "workflow_agent" {
            guard let id = step["agentId"] as? String, let index = progress.agents.firstIndex(where: { $0.id == id }) else { continue }
            progress.agents[index].state = step["state"] as? String == "done" ? .done : .failed
            progress.agents[index].seconds = (step["durationMs"] as? Double).map { Int(($0 / 1000).rounded()) }
            if let tokens = step["tokens"] as? Int { progress.agents[index].progress.tokens = tokens }
        }
    }

    private static func isPlain(_ id: String) -> Bool { !id.isEmpty && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") } }

    /// The names of its phases, from the start of its script: `phases: [{ title: 'Look' }, …]`.
    static func phases(run: String, in scripts: URL) -> [String] {
        guard let name = (try? FileManager.default.contentsOfDirectory(atPath: scripts.path))?.first(where: { $0.hasSuffix("-\(run).js") }),
              let script = try? String(contentsOf: scripts.appendingPathComponent(name), encoding: .utf8) else { return [] }
        return phases(inScript: script)
    }

    public static func phases(inScript script: String) -> [String] {
        guard let start = script.range(of: #"phases\s*:\s*\["#, options: .regularExpression) else { return [] }
        var depth = 1, end = start.upperBound
        while end < script.endIndex, depth > 0 {
            if script[end] == "[" { depth += 1 } else if script[end] == "]" { depth -= 1 }
            end = script.index(after: end)
        }
        return script[start.upperBound..<end].matches(of: #/title\s*:\s*(?:'((?:[^'\\]|\\.)*)'|"((?:[^"\\]|\\.)*)"|`([^`]*)`)/#)
            .compactMap { ($0.1 ?? $0.2 ?? $0.3).map { $0.replacingOccurrences(of: "\\'", with: "'").replacingOccurrences(of: "\\\"", with: "\"") } }
    }
}

/// What an agent hands back to Claude at the end: in words, or filled in as it was asked to.
enum AgentReport {
    static let tools: Set<String> = ["SubagentHandback", "StructuredOutput"]

    /// What it was asked, without the frame a workflow puts round it: a paragraph for the agent, then
    /// the task with every line set in.
    static func brief(_ text: String) -> String {
        guard text.hasPrefix("[Workflow harness"), let start = text.range(of: "follows:\n") else { return text }
        return text[start.upperBound...].components(separatedBy: "\n").map { $0.hasPrefix("  ") ? String($0.dropFirst(2)) : $0 }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func read(_ tool: String, _ input: [String: Any]) -> String? {
        guard tools.contains(tool), !input.isEmpty else { return nil }
        if let words = input["message"] as? String, tool == "SubagentHandback" { return words.isEmpty ? nil : words }
        return words(input)
    }

    /// Something filled in, to be read: a heading for each part, lists as lists. What's said first is
    /// what sums it up.
    static func words(_ value: Any, depth: Int = 0) -> String {
        switch value {
        case let text as String: return text
        case let list as [Any]:
            if list.isEmpty { return "None" }
            guard list.contains(where: { $0 is [String: Any] }) else {
                return list.map { "- " + words($0, depth: depth + 1).replacingOccurrences(of: "\n", with: "\n  ") }.joined(separator: "\n")
            }
            return list.map { words($0, depth: depth) }.joined(separator: "\n\n---\n\n")
        case let parts as [String: Any]:
            func rank(_ key: String) -> Int { ["title", "name", "part", "summary", "verdict", "message"].firstIndex(of: key) ?? 99 }
            return parts.keys.sorted { (rank($0), $0) < (rank($1), $1) }.map { key in
                let said = words(parts[key] ?? "", depth: depth + 1)
                // "openIssues" and "open_issues" both read "Open issues".
                let name = key.replacing(#/([a-z0-9])([A-Z])/#) { "\($0.1) \($0.2)" }.replacingOccurrences(of: "_", with: " ").lowercased()
                let heading = "**" + name.prefix(1).uppercased() + name.dropFirst() + "**"
                return said.contains("\n") || said.count > 90 ? heading + "\n\n" + said : heading + ": " + said
            }.joined(separator: "\n\n")
        case let number as NSNumber: return CFGetTypeID(number) == CFBooleanGetTypeID() ? (number.boolValue ? "Yes" : "No") : number.stringValue
        default: return "None"
        }
    }

    /// A result as Claude Code passes it on: JSON, or plain words.
    static func words(json text: String) -> String {
        guard let first = text.first, "\"[{".contains(first), let value = try? JSONSerialization.jsonObject(with: Data(text.utf8), options: .fragmentsAllowed) else { return text }
        return words(value)
    }
}

/// An agent's files beside the conversation: `<conversation>/subagents/agent-<id>.jsonl`, with a small
/// record of what it was started for.
public enum AgentFiles {
    /// Which agent each tool call started, for those that haven't answered: until then the
    /// conversation itself doesn't say.
    public static func started(in folder: String) -> [String: String] {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.hasPrefix("agent-") && $0.hasSuffix(".meta.json") }
        return names.reduce(into: [:]) { found, name in
            guard let data = FileManager.default.contents(atPath: folder + "/" + name), let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tool = o["toolUseId"] as? String else { return }
            found[tool] = String(name.dropFirst(6).dropLast(10))
        }
    }
}
