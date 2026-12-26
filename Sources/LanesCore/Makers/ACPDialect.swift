import Foundation

/// What's different about one maker's agent. Everything else about the Agent Client Protocol
/// (agentclientprotocol.com) is the same for all, so another agent is a few lines here.
struct ACPDialect: Sendable {
    /// One of its tools, as Claude Code calls the same thing: then its steps read like Claude's.
    struct Tool: Sendable {
        var name = ""
        /// Its words for what the tool is given, and Claude Code's.
        var fields: [String: String] = [:]
        /// For one Claude Code doesn't have: what it did, in plain words.
        var words: String?

        init(_ name: String, _ fields: [String: String] = [:]) { (self.name, self.fields) = (name, fields) }
        init(says words: String) { self.words = words }
    }

    var maker: Maker
    /// What starts it as an ACP agent.
    var arguments: [String]
    /// A message sent while it works joins the turn.
    var steers = false
    /// The text of an edit is the whole file's, before and after.
    var sendsWholeFiles = false
    /// Its helpers' own work isn't told, and its turn lasts until they're done.
    var helpersEndWithTurn = false
    /// Its to-dos come only as the tool that writes them, always whole.
    var todosInTool = false
    /// It says when it's done with something it began by itself.
    var tellsItsEnds = false
    /// It asks whether a new folder is trusted just after opening a conversation in it.
    var asksForTrust = false
    /// It starts what a project sets up (hooks, connections) with the first message, and doesn't ask: Lanes does.
    var startsWhatProjectsSetUp = false
    /// Sign-ins it offers that need nobody: they only use what it has saved.
    var quietSignIns: Set<String> = []
    var tools: [String: Tool] = [:]
    /// Its modes in Lanes' words. With `modesAreKnown`, all of them: it doesn't list them itself.
    var modes: [MakerMode] = []
    var modesAreKnown = false
    /// Modes it takes only when a conversation opens, with what it's told then.
    var openingModes: [String: ACPObject] = [:]
    /// Commands that do nothing here, or that Lanes has a better place for.
    var hiddenCommands: Set<String> = []
    /// What a person shouldn't see at the start of a command's output.
    var outputPreamble: String?
    /// How its messages begin when they're really an error.
    var errorOpening: String?
    /// What Lanes can do that only this agent asks about.
    var abilities: ACPObject = [:]

    /// For `_meta` on opening a conversation.
    var opening: @Sendable (_ mode: String?, _ instructions: String?, _ onlyLooks: Bool) -> ACPObject = { _, _, _ in [:] }
    /// The helper a question about a tool call comes from, when it's asked in the conversation's own name.
    var asker: @Sendable (ACPObject) -> String? = { _ in nil }
    /// The name of the tool behind a step, when it isn't in the usual place.
    var toolName: @Sendable (ACPObject) -> String? = { _ in nil }
    /// What a step brought back, when it's only in the raw output.
    var output: @Sendable (ACPObject) -> String? = { _ in nil }
    /// What it says and asks beyond the protocol; nil for what Lanes doesn't know.
    var own: @Sendable (inout ACPTranslator, _ method: String, ACPObject, Date) -> [MakerEvent]? = { _, _, _, _ in nil }
    /// More to start it with, for a conversation where it may only look: a folder of Lanes' own, gone afterwards.
    var lookingArguments: @Sendable (_ ownFolder: URL) -> [String] = { _ in [] }
    /// Puts in that folder what it needs.
    var prepareLooking: @Sendable (_ looksIn: String, _ ownFolder: URL) throws -> Void = { _, _ in }

    static func of(_ maker: Maker) -> ACPDialect { maker == .grok ? .grok : .antigravity }
}

typealias ACPObject = [String: Any]

/// Reads what an agent sends without trusting its shape.
extension ACPObject {
    func text(_ key: String) -> String? { (self[key] as? String)?.own }
    func object(_ key: String) -> ACPObject? { self[key] as? ACPObject }
    func objects(_ key: String) -> [ACPObject] { (self[key] as? [Any] ?? []).compactMap { $0 as? ACPObject } }
    func whole(_ key: String) -> Int? { (self[key] as? NSNumber)?.intValue }
    func number(_ key: String) -> Double? { (self[key] as? NSNumber)?.doubleValue }
    func flag(_ key: String) -> Bool { self[key] as? Bool ?? false }
    /// The first of several names it may go by.
    func text(_ keys: [String]) -> String? { keys.lazy.compactMap { self.text($0)?.nonEmpty }.first }
}

// MARK: Grok Build

private let grokOpenings: [String: ACPObject] = ["auto": ["autoMode": true, "yoloMode": false], "always-approve": ["yoloMode": true]]

extension ACPDialect {
    /// xAI's Grok Build: `grok agent stdio`. Its documentation: ~/.grok/docs/user-guide/15-agent-mode.md.
    static let grok = ACPDialect(
        maker: .grok,
        arguments: ["--no-auto-update", "agent", "--no-leader", "stdio"],
        tellsItsEnds: true,
        asksForTrust: true,
        quietSignIns: ["cached_token", "xai.api_key"],
        tools: [
            "run_terminal_command": Tool("Bash"), "monitor": Tool("Bash"),
            "read_file": Tool("Read", ["target_file": "file_path"]), "search_replace": Tool("Edit"), "write": Tool("Write"),
            "list_dir": Tool("LS", ["target_directory": "path"]), "grep": Tool("Grep"),
            "web_search": Tool("WebSearch"), "web_fetch": Tool("WebFetch"),
            "spawn_subagent": Tool("Agent"), "use_tool": Tool("MCP", ["tool_name": "tool", "tool_input": "input"]),
            "todo_write": Tool("TodoWrite"), "search_tool": Tool("ToolSearch"),
            "get_command_or_subagent_output": Tool("TaskOutput"), "kill_command_or_subagent": Tool("TaskStop"),
            "scheduler_create": Tool("CronCreate"), "scheduler_delete": Tool("CronDelete"), "scheduler_list": Tool("CronList"),
            "enter_plan_mode": Tool("EnterPlanMode"), "exit_plan_mode": Tool("ExitPlanMode"), "ask_user_question": Tool("AskUserQuestion"), "workflow": Tool("Workflow", ["source": "script"]),
            "image_gen": Tool(says: "Made a picture"), "image_edit": Tool(says: "Changed a picture"),
            "image_to_video": Tool(says: "Made a video"), "reference_to_video": Tool(says: "Made a video"), "send_feedback": Tool(says: "Saved feedback for xAI"),
        ],
        modes: [
            MakerMode(id: "default", name: "Ask first", what: "Asks before it changes files or runs commands", kind: .ask),
            MakerMode(id: "plan", name: "Plan", what: "Looks around and writes a plan; changes nothing", kind: .plan),
            MakerMode(id: "auto", name: "Auto", what: "Goes ahead by itself, with checks on what's risky", kind: .auto),
            MakerMode(id: "always-approve", name: "Never ask", what: "Does everything without asking", kind: .never),
        ],
        modesAreKnown: true,
        openingModes: grokOpenings,
        // /context and /always-approve answer with nothing here, and the second is a mode.
        hiddenCommands: ["always-approve", "context", "session-info"],
        abilities: ["x.ai/folderTrust": ["interactive": true]],
        opening: { mode, instructions, onlyLooks in
            // Also what it isn't: the person's own settings for Grok can say it never asks, and here it would then
            // go ahead under "Ask first".
            var meta = grokOpenings[mode ?? ""] ?? ["autoMode": false, "yoloMode": false]
            if let instructions { meta["rules"] = instructions }
            // An agent without the tools that change things. Asking it to refuse them instead would end its turn.
            if onlyLooks {
                meta["agentProfile"] = ["name": "lanes-looks", "description": "Looks and answers; changes nothing.", "disallowedTools": ["search_tool", "use_tool"],
                                        "tools": ["read_file", "grep", "list_dir", "web_search", "web_fetch", "todo_write", "ask_user_question"]] as ACPObject
            }
            return meta
        },
        asker: { $0.object("_meta")?.text("x.ai/requestingSessionId") },
        toolName: { $0.object("_meta")?.object("x.ai/tool")?.text("name") },
        output: { raw in
            if let output = raw.object("output") { return output.text(["OkayOutput", "ErrorOutput", "text"]) }
            return raw.object("Content")?.text("content") ?? raw.text("output")
        },
        own: { translator, method, params, now in translator.heardFromGrok(method, params, now) })
}

// MARK: Antigravity

extension ACPDialect {
    /// Google's Antigravity CLI: `agy acp`, as Google's own editor plugins start it.
    /// Its documentation: antigravity.google/docs/ide/extensions/acp.
    static let antigravity = ACPDialect(
        maker: .google,
        arguments: ["acp", "--process-per-session"],
        steers: true,
        sendsWholeFiles: true,
        helpersEndWithTurn: true,
        todosInTool: true,
        startsWhatProjectsSetUp: true,
        tools: [
            "run_command": Tool("Bash", ["CommandLine": "command", "toolSummary": "description"]),
            "read_file": Tool("Read", ["Path": "file_path"]), "write_file": Tool("Write", ["Path": "file_path"]), "edit_file": Tool("Edit", ["Path": "file_path"]),
            "search_web": Tool("WebSearch"), "invoke_subagent": Tool("Agent", ["Role": "description", "Prompt": "prompt", "TypeName": "subagent_type"]),
            "call_mcp_tool": Tool("MCP", ["ServerName": "server", "ToolName": "tool", "Arguments": "input"]),
            "list_resources": Tool("ListMcpResourcesTool"), "read_resource": Tool("ReadMcpResourceTool", ["ServerName": "server", "Uri": "uri"]),
            "update_steps": Tool("TodoWrite", ["steps": "todos"]), "ask_question": Tool("AskUserQuestion"),
            "send_message": Tool("SendMessage", ["Recipient": "to", "Message": "message"]), "run_workflow": Tool("Workflow", ["Script": "script", "Description": "name"]),
            "manage_task": Tool("TaskOutput"), "manage_subagents": Tool("ListAgents"), "define_subagent": Tool("ListAgents"),
            "schedule": Tool("CronCreate", ["Prompt": "prompt"]), "swarm": Tool(says: "Put several agents to work"),
        ],
        modes: [
            MakerMode(id: "default", name: "Ask first", what: "Asks before it changes files or runs commands", kind: .ask),
            MakerMode(id: "accept-edits", name: "Accept edits", what: "Changes files without asking, asks before commands", kind: .edits),
            MakerMode(id: "plan", name: "Plan", what: "Plans first, and asks before it changes anything", kind: .plan),
            MakerMode(id: "auto", name: "Auto", what: "Goes ahead by itself, with checks on what's risky", kind: .auto),
        ],
        outputPreamble: #"^(Duration: [^\n]*\n)?Command (exited with code -?\d+|was terminated by signal or canceled)\.\n\n(Command output:\n)?"#,
        errorOpening: "⚠ agent executor error:",
        opening: { _, instructions, _ in instructions.map { ["antigravity": ["systemPrompt": ["append": $0]]] } ?? [:] },
        // By a name no project can have an agent of its own for.
        lookingArguments: { ["--add-dir", $0.path, "--agent", $0.lastPathComponent] },
        prepareLooking: { looksIn, ownFolder in
            // An agent of Lanes' own with nothing but tools that look, the way its documentation describes them.
            // It has no tool that lists files, so it's told which there are.
            let agents = ownFolder.appendingPathComponent(".agents/agents", isDirectory: true)
            try AppPaths.ensurePrivateDirectory(agents)
            let names = ProjectFiles.read(URL(fileURLWithPath: looksIn, isDirectory: true), home: FileManager.default.homeDirectoryForCurrentUser, limit: 600, seconds: 2)
                .entries.lazy.filter { !$0.isFolder }.map { ChatDigest.oneLine($0.path, 400) }.prefix(600)
            try """
            ---
            name: \(ownFolder.lastPathComponent)
            description: Looks and answers. Changes nothing.
            tools:
              - read_file
              - search_web
              - ask_question
            ---

            You can read files and answer. You can't change files or run commands here, so say what you would do instead.

            Files in \(looksIn):
            \(names.joined(separator: "\n"))
            """.write(to: agents.appendingPathComponent(ownFolder.lastPathComponent + ".md"), atomically: true, encoding: .utf8)
        })
}
