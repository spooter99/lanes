import Foundation

/// The arguments Lanes passes to the official `claude` program. Only documented
/// commands and flags (code.claude.com/docs/en/cli-reference).
public enum ClaudeCommands {
    public static let authStatus = ["auth", "status", "--json"]
    public static let agentsJSON = ["agents", "--json"]
    public static let logout = ["auth", "logout"]

    /// Claude in Chrome's tool server on its own, which Lanes asks once for the account's
    /// connected browsers (`ConnectedBrowsers`). Undocumented (PLAN.md §4.9): if a Claude Code
    /// update drops it, Lanes shows that it couldn't check.
    public static let chromeToolServer = ["--claude-in-chrome-mcp"]

    /// `claude auth login --claudeai [--email …]`. The sign-in itself happens in
    /// the person's browser; Lanes only picks which browser shows it.
    public static func login(email: String?) -> [String] {
        var args = ["auth", "login", "--claudeai"]
        if let email = email?.trimmingCharacters(in: .whitespacesAndNewlines), !email.isEmpty {
            args += ["--email", email]
        }
        return args
    }

    /// How a session starts.
    public enum SessionStart: Equatable, Sendable {
        /// A new conversation with an id Lanes chooses, so it can resume it later.
        case new(conversationId: UUID)
        /// Continue an earlier conversation.
        case resume(conversationId: String)
        /// Claude Code lists the account's earlier conversations in the folder, and the person
        /// picks one (`--resume` with no id, documented). Lanes learns its id from `claude agents`.
        case pick
        /// A copy of a conversation, with an id Lanes chooses; the original stays as it is
        /// (`--resume … --fork-session`, documented; that `--session-id` names the copy was tried on 2.1.358).
        case branch(of: String, conversationId: UUID)
    }

    public struct SessionOptions: Equatable, Sendable {
        /// A name the person chose. Without one, Claude Code names the conversation itself.
        public var name: String?
        public var start: SessionStart
        public var remoteControl: Bool
        public var chrome: Bool
        /// JSON for `--settings` (Lanes' status line, the shared memory folder).
        public var settingsJSON: String?
        /// A file for `--mcp-config`.
        public var mcpConfigFile: String?
        /// A file for `--append-system-prompt-file`: a project's brief.
        public var briefFile: String?
        /// Tools it may use without asking (`--allowedTools`), beside what the person's settings allow.
        public var allowedTools: [String] = []
        /// It may look and answer, and change nothing (`--tools`, `--disallowedTools`).
        public var onlyLooks = false
        /// The name of a separate copy of the project for this session (`--worktree`).
        public var worktree: String?
        /// What was chosen for this session alone, before its first message.
        public var choices: StartChoices

        public init(name: String?, start: SessionStart, remoteControl: Bool = true, chrome: Bool = false,
                    settingsJSON: String? = nil, mcpConfigFile: String? = nil, worktree: String? = nil, choices: StartChoices = StartChoices()) {
            self.name = name
            self.start = start
            self.remoteControl = remoteControl
            self.chrome = chrome
            self.settingsJSON = settingsJSON
            self.mcpConfigFile = mcpConfigFile
            self.worktree = worktree
            self.choices = choices
        }
    }

    /// A name Claude Code won't mistake for a flag, one line, not too long.
    public static func cleanSessionName(_ raw: String) -> String {
        var name = raw.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespaces)
        while name.hasPrefix("-") { name.removeFirst() }
        name = name.trimmingCharacters(in: .whitespaces)
        if name.count > 80 { name = String(name.prefix(80)) }
        return name.isEmpty ? "Session" : name
    }

    /// Arguments for an interactive session.
    public static func session(_ options: SessionOptions) -> [String] {
        let name = options.name.map(cleanSessionName).flatMap { $0.isEmpty ? nil : $0 }
        var args: [String] = []
        switch options.start {
        case .new(let id): args += ["--session-id", id.uuidString.lowercased()]
        case .resume(let id): args += ["--resume", id]
        // Another flag always follows (`--name` at least), so nothing is read as its value.
        case .pick: args.append("--resume")
        case .branch(let original, let id): args += ["--resume", original, "--fork-session", "--session-id", id.uuidString.lowercased()]
        }
        if let settings = options.settingsJSON { args += ["--settings", settings] }
        // `--mcp-config` takes several values, so another flag must follow it.
        if let mcp = options.mcpConfigFile { args += ["--mcp-config", mcp] }
        // In one value: some lists of several stop the launch (Claude Code 2.1.333).
        if !options.allowedTools.isEmpty { args += ["--allowedTools", options.allowedTools.joined(separator: ",")] }
        // Not plan mode: a command it runs while planning can change files (documented). Without the tools, nothing can.
        if options.onlyLooks { args += ["--tools", "Read,Glob,Grep,WebSearch,WebFetch,AskUserQuestion", "--disallowedTools", "mcp__*"] }
        if let brief = options.briefFile { args += ["--append-system-prompt-file", brief] }
        if let worktree = options.worktree { args += ["--worktree", worktree] }
        args += options.choices.arguments
        if options.chrome { args.append("--chrome") }
        if let name { args += ["--name", name] }
        // `--remote-control` takes an optional name: keep it last. Without one, claude.ai
        // shows the conversation's own name.
        if options.remoteControl {
            args.append("--remote-control")
            if let name { args.append(name) }
        }
        return args
    }
}
