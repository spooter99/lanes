import Foundation

/// What an account's own `settings.json` says about the things Settings shows. Read, never written;
/// values under `env` aren't kept, only the names of those that decide something shown here.
public struct ClaudeSetup: Equatable, Sendable {
    public var says = ClaudeChoices()
    /// Rules that came from the main folder, by Lanes' sharing.
    public var sharedRules = PermissionRules()
    /// The file is there, and isn't JSON Claude Code could read either.
    public var unreadable = false
    /// Names of variables that win over the settings, and so over what's chosen in Lanes.
    public var variables: [String] = []
    public var hooks: [ClaudeHook] = []
    /// `disableAllHooks`: also stops Lanes' own, so usage and words as they're written don't show.
    public var hooksOff = false
    /// The account keeps Claude's notes somewhere else.
    public var memoryFolder: String?

    public init() {}

    /// Variables Claude Code reads before its settings, and what each decides.
    public static let deciding: [String: String] = [
        "ANTHROPIC_MODEL": "the model", "CLAUDE_CODE_EFFORT_LEVEL": "how hard Claude thinks", "MAX_THINKING_TOKENS": "whether Claude thinks first",
        "DISABLE_AUTO_COMPACT": "whether long conversations are shortened", "CLAUDE_CODE_AUTO_COMPACT_WINDOW": "when conversations are shortened",
        "CLAUDE_CODE_DISABLE_FILE_CHECKPOINTING": "whether changes can be taken back", "CLAUDE_CODE_DISABLE_AUTO_MEMORY": "whether Claude keeps notes",
        "CLAUDE_CODE_DISABLE_FAST_MODE": "fast mode", "ENABLE_CLAUDEAI_MCP_SERVERS": "connections from claude.ai",
    ]

    /// - Parameters:
    ///   - mainFolder: given when the account takes its settings from there too.
    ///   - passed: names of the variables Lanes gives the account's sessions.
    public static func read(accountFolder: URL, mainFolder: URL? = nil, passed: Set<String> = []) -> ClaudeSetup {
        var out = ClaudeSetup()
        let file = accountFolder.appendingPathComponent("settings.json")
        var object: [String: Any] = [:]
        if FileManager.default.fileExists(atPath: file.path) {
            if let read = try? SettingsSync.readObject(file) { object = read } else { out.unreadable = true }
        }
        out.says = ClaudeChoices(settings: object)
        let set = passed.union((object["env"] as? [String: Any] ?? [:]).keys)
        out.variables = deciding.keys.filter(set.contains).sorted()
        out.hooks = ClaudeHook.list(object["hooks"])
        out.hooksOff = object["disableAllHooks"] as? Bool == true
        out.memoryFolder = object["autoMemoryDirectory"] as? String
        if let mainFolder, let main = try? SettingsSync.readObject(mainFolder.appendingPathComponent("settings.json")) {
            let theirs = ClaudeChoices(settings: main).rules
            for answer in PermissionRules.Answer.allCases { out.sharedRules[answer] = out.says.rules[answer].filter(theirs[answer].contains) }
        }
        return out
    }
}

/// Something that runs by itself at a moment in Claude Code's work.
public struct ClaudeHook: Equatable, Identifiable, Sendable {
    /// `PreToolUse`, …
    public let event: String
    /// Which tools, sessions and so on it's for; nil for all.
    public let matcher: String?
    /// The program's or site's name. A command can have keys in it, so never all of it.
    public let runs: String
    public let id: String

    static func list(_ value: Any?) -> [ClaudeHook] {
        guard let events = value as? [String: Any] else { return [] }
        return events.keys.sorted().flatMap { event -> [ClaudeHook] in
            (events[event] as? [[String: Any]] ?? []).enumerated().flatMap { index, group -> [ClaudeHook] in
                let matcher = (group["matcher"] as? String).flatMap { ["", "*"].contains($0) ? nil : $0 }
                return (group["hooks"] as? [[String: Any]] ?? []).enumerated().map { number, hook in
                    ClaudeHook(event: event, matcher: matcher, runs: name(hook), id: "\(event).\(index).\(number)")
                }
            }
        }
    }

    private static func name(_ hook: [String: Any]) -> String {
        switch hook["type"] as? String {
        case "http": return (hook["url"] as? String).flatMap { URLComponents(string: $0)?.host } ?? "A site"
        case "prompt", "agent": return "Asks Claude"
        case "mcp_tool": return (hook["server"] as? String) ?? "A connection"
        default: return CommandName.of(CommandWords.split(hook["command"] as? String ?? "") + (hook["args"] as? [String] ?? []))
        }
    }

    /// When it runs, in plain words.
    public var when: String {
        switch event {
        case "PreToolUse": "Before Claude uses a tool"
        case "PostToolUse": "After Claude uses a tool"
        case "PostToolUseFailure": "When a tool fails"
        case "PermissionRequest": "When Claude asks for permission"
        case "UserPromptSubmit": "When you send a message"
        case "SessionStart": "When a session starts"
        case "SessionEnd": "When a session ends"
        case "Stop": "When Claude finishes"
        case "SubagentStart": "When a helper starts"
        case "SubagentStop": "When a helper finishes"
        case "Notification": "When Claude Code notifies you"
        case "PreCompact": "Before a conversation is shortened"
        case "PostCompact": "After a conversation is shortened"
        case "MessageDisplay": "While Claude writes"
        case "FileChanged": "When a file changes"
        case "WorktreeCreate": "When a copy of the project is made"
        default: event
        }
    }
}

/// What a command runs, without what's passed to it: that can hold keys.
enum CommandName {
    /// Programs that only start another: what they start says more.
    private static let starters: Set<String> = ["npx", "bunx", "uvx", "pnpx", "node", "bun", "deno", "python", "python3", "ruby", "bash", "sh", "zsh", "uv", "env"]

    static func of(_ words: [String]) -> String {
        // "KEY=value program": the program.
        let words = words.drop { $0.range(of: #"^[A-Za-z_]\w*="#, options: .regularExpression) != nil }
        guard let first = words.first else { return "A command" }
        let program = (first as NSString).lastPathComponent
        guard starters.contains(program) else { return program }
        // Straight after it, or after flags that stand alone (`npx -y name`). After anything else it's not sure to be a name.
        let rest = words.dropFirst().drop { ["-y", "--yes", "-q", "--quiet", "run"].contains($0) }
        guard let started = rest.first, !started.hasPrefix("-"), !started.contains("="), !started.contains(" ") else { return program }
        return "\(program) \(started.hasPrefix("@") ? started : (started as NSString).lastPathComponent)"
    }
}

/// A command line in words, as a shell splits it: quotes and backslashes keep spaces.
public enum CommandWords {
    public static func split(_ line: String) -> [String] {
        var out: [String] = [], word = "", quote: Character?, open = false, escaped = false
        for character in line {
            if escaped { word.append(character); escaped = false; continue }
            if character == "\\", quote != "'" { escaped = true; open = true; continue }
            if let mark = quote {
                if character == mark { quote = nil } else { word.append(character) }
            } else if character == "'" || character == "\"" {
                quote = character
                open = true
            } else if character.isWhitespace {
                if open || !word.isEmpty { out.append(word) }
                (word, open) = ("", false)
            } else { word.append(character) }
        }
        if open || !word.isEmpty { out.append(word) }
        return out
    }
}
