import Foundation

/// The person's own rules for what Claude may do: always, only after asking, or never. Claude Code
/// looks at "never" first, then "ask", then "always", and the first that fits decides.
public struct PermissionRules: Codable, Equatable, Hashable, Sendable {
    public var allow: [String]
    public var ask: [String]
    public var deny: [String]

    public init(allow: [String] = [], ask: [String] = [], deny: [String] = []) {
        self.allow = allow
        self.ask = ask
        self.deny = deny
    }

    public var isEmpty: Bool { allow.isEmpty && ask.isEmpty && deny.isEmpty }

    /// What happens when a rule fits.
    public enum Answer: String, CaseIterable, Sendable { case allow, ask, deny }

    public subscript(answer: Answer) -> [String] {
        get { switch answer { case .allow: allow; case .ask: ask; case .deny: deny } }
        set { switch answer { case .allow: allow = newValue; case .ask: ask = newValue; case .deny: deny = newValue } }
    }

    func adding(_ others: PermissionRules) -> PermissionRules {
        PermissionRules(allow: allow.adding(others.allow), ask: ask.adding(others.ask), deny: deny.adding(others.deny))
    }

    enum CodingKeys: String, CodingKey { case allow, ask, deny }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        allow = (try? c.decode([String].self, forKey: .allow)) ?? []
        ask = (try? c.decode([String].self, forKey: .ask)) ?? []
        deny = (try? c.decode([String].self, forKey: .deny)) ?? []
    }
}

/// One permission rule, `Tool` or `Tool(what)`: made from plain words, checked before it's kept, and
/// read back in plain words (code.claude.com/docs/en/permissions).
public enum PermissionRule {
    // MARK: Making one

    /// Commands that begin with these words.
    public static func run(_ words: String) -> String {
        let command = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !command.isEmpty else { return "" }
        return "Bash(\(command.contains("*") ? command : command + " *"))"
    }

    /// Files Claude reads (searching them included), or changes (making new ones included).
    public static func files(_ path: String, change: Bool, home: URL, isFolder: Bool = false) -> String {
        var pattern = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pattern.isEmpty else { return "" }
        if pattern == home.path { pattern = "~" } else if pattern.hasPrefix(home.path + "/") { pattern = "~" + pattern.dropFirst(home.path.count) }
        // One slash means "from the settings file's folder" there, and two the top of the disk.
        if pattern.hasPrefix("/"), !pattern.hasPrefix("//") { pattern = "/" + pattern }
        if pattern.hasSuffix("/") { pattern += "**" } else if isFolder || pattern == "~" { pattern += "/**" }
        return "\(change ? "Edit" : "Read")(\(pattern))"
    }

    /// Pages of a site. "https://docs.swift.org/x" is docs.swift.org.
    public static func fetch(_ site: String) -> String {
        var host = site.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let scheme = host.range(of: "://") { host = String(host[scheme.upperBound...]) }
        host = String(host.prefix { !"/?#:".contains($0) })
        return host.isEmpty ? "" : "WebFetch(domain:\(host))"
    }

    /// Everything a connection offers, by the name its tools carry.
    public static func connection(_ server: String) -> String {
        let name = String(server.map { $0.isASCII && ($0.isLetter || $0.isNumber || "_-".contains($0)) ? $0 : "_" })
        return name.isEmpty ? "" : "mcp__\(name)__*"
    }

    // MARK: Checking one

    /// The tools rules can name (code.claude.com/docs/en/tools-reference), and `Cd`, for `/cd`.
    static let tools: Set<String> = [
        "Agent", "Artifact", "AskUserQuestion", "Bash", "Cd", "CodeHost", "CronCreate", "CronDelete", "CronList", "Edit", "EndConversation",
        "EnterPlanMode", "EnterWorktree", "ExitPlanMode", "ExitWorktree", "Glob", "Grep", "ListAgents", "ListConnectors", "ListMcpResourcesTool",
        "ListPlugins", "ListSkills", "LSP", "McpEvents", "Monitor", "MultiEdit", "NotebookEdit", "PowerShell", "PushNotification", "REPL", "Read",
        "ReadMcpResourceTool", "ReadNotifications", "RemoteTrigger", "ReportFindings", "ScheduleWakeup", "SearchMcpRegistry", "SearchPlugins",
        "SearchSkills", "SendMessage", "SendUserFile", "ShareOnboardingGuide", "Skill", "SubagentHandback", "SuggestConnectors",
        "SuggestPluginInstall", "SuggestSkills", "Task", "TaskCreate", "TaskGet", "TaskList", "TaskOutput", "TaskStop", "TaskUpdate", "TodoWrite",
        "ToolSearch", "WaitForMcpServers", "WebFetch", "WebSearch", "Workflow", "Write",
    ]

    /// What's wrong with a rule, for the person; nil when Claude Code takes it and it does something.
    public static func problem(_ rule: String, as answer: PermissionRules.Answer) -> String? {
        let rule = rule.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rule.isEmpty else { return "Write a rule first." }
        guard let (tool, what) = parts(rule) else { return "A rule is a tool's name, then what it covers in brackets: Bash(npm test *). Nothing comes after the last bracket." }
        if what?.isEmpty == true { return "Say what it covers between the brackets, or leave them out for everything." }
        if rule.contains(where: \.isNewline) { return "A rule is one line." }

        if tool.hasPrefix("mcp__") {
            let named = tool.dropFirst(5).components(separatedBy: "__")
            if answer == .allow {
                if named[0].isEmpty || named[0].contains("*") { return "Name the connection: mcp__github__* allows everything github offers." }
                if what != nil { return "To allow a connection's tool, leave out the brackets." }
            } else if what != nil, named.count < 2 || tool.contains("*") {
                return "With brackets, name one tool: mcp__github__create_issue(repo:acme)."
            }
            return nil
        }
        if tool.contains("*") {
            return answer == .allow ? "Claude Code doesn't take * as a tool's name in what's allowed. Name the tool, like Bash or Read." : nil
        }
        guard tools.contains(tool) || (answer != .allow && tool.contains("_")) else {
            let close = tools.first { $0.caseInsensitiveCompare(tool) == .orderedSame }
            return "Claude Code has no tool called \(tool)." + (close.map { " Did you mean \($0)?" } ?? " The usual ones are Bash, Read, Edit, WebFetch and WebSearch.")
        }
        guard let what else { return nil }
        switch tool {
        case "Write", "NotebookEdit", "MultiEdit":
            return what == "*" ? nil : "Claude Code only looks at Edit rules for changing files. Write Edit(\(what))."
        case "Glob", "Grep":
            return what == "*" ? nil : "Claude Code only looks at Read rules for searching files. Write Read(\(what))."
        case "Read", "Edit":
            if what.hasPrefix("/"), !what.hasPrefix("//") { return "A path from the top of the disk begins with two slashes: \(tool)(/\(what))." }
        case "Bash":
            if what.hasPrefix("command:") { return "Write the command itself: Bash(\(what.dropFirst("command:".count)))." }
            if what.range(of: #" (&&|\|\|?) |; "#, options: .regularExpression) != nil { return "Write one command. Claude Code checks each part of a longer one by itself." }
        case "WebFetch":
            if what.hasPrefix("domain:") {
                if what.contains("/") { return "Only the site's name: \(fetch(String(what.dropFirst("domain:".count))))." }
            } else { return "Name the site: \(fetch(what))." }
        case "WebSearch":
            return "Searching the web is all or nothing: WebSearch."
        default: break
        }
        return nil
    }

    /// The tool, and what's between the brackets; nil for something that isn't a rule.
    static func parts(_ rule: String) -> (tool: String, what: String?)? {
        guard let open = rule.firstIndex(of: "(") else {
            return rule.range(of: #"^[A-Za-z_*][\w*.-]*$"#, options: .regularExpression) == nil ? nil : (rule, nil)
        }
        let tool = String(rule[..<open])
        guard rule.hasSuffix(")"), tool.range(of: #"^[A-Za-z_*][\w*.-]*$"#, options: .regularExpression) != nil else { return nil }
        return (tool, String(rule[rule.index(after: open)...].dropLast()))
    }

    // MARK: Reading one

    /// A rule in plain words, to follow "Always allow", "Ask first" or "Never": "commands that start
    /// with npm test". One Lanes has no words for stays as it's written.
    public static func words(_ rule: String) -> String {
        guard let (tool, between) = parts(rule.trimmingCharacters(in: .whitespacesAndNewlines)) else { return rule }
        if tool.hasPrefix("mcp__"), between == nil {
            // A server's own name can have "__" in it, so only a rule for all of it is sure.
            let rest = String(tool.dropFirst(5))
            if rest.hasSuffix("__*") { return "Everything \(connectionName(String(rest.dropLast(3)))) offers" }
            guard let cut = rest.range(of: "__", options: .backwards) else { return rest.contains("*") ? "Every connection" : "Everything \(connectionName(rest)) offers" }
            return "\(connectionName(String(rest[..<cut.lowerBound]))): \(rest[cut.upperBound...].replacingOccurrences(of: "_", with: " "))"
        }
        let all = between == nil || between == "*"
        let what = between ?? ""
        switch tool {
        case "Bash":
            if all { return "Every command" }
            if let start = prefix(what) { return "Commands that start with \(start)" }
            return what.contains("*") ? "Commands like \(what)" : "The command \(what)"
        case "Read": return all ? "Reading any file" : "Reading \(place(what))"
        case "Edit": return all ? "Changing any file" : "Changing \(place(what))"
        case "Write", "NotebookEdit", "MultiEdit": return all ? "Changing any file" : rule
        case "WebFetch":
            guard !all, what.hasPrefix("domain:") else { return all ? "Opening any site" : rule }
            let site = what.dropFirst("domain:".count)
            return site == "*" ? "Opening any site" : site.hasPrefix("*.") ? "Opening any site under \(site.dropFirst(2))" : "Opening \(site)"
        case "WebSearch": return "Searching the web"
        case "Agent", "Task": return all ? "Starting any helper" : what.contains(":") ? rule : "Starting the helper \(what)"
        case "Skill": return all ? "Using any skill" : "Using the skill \(prefix(what) ?? what)"
        case "*": return "Everything"
        default: return rule
        }
    }

    /// "npm test" for "npm test *" and "npm test:*", when that's its only star.
    private static func prefix(_ what: String) -> String? {
        for end in [":*", " *"] where what.hasSuffix(end) {
            let start = String(what.dropLast(2))
            if !start.isEmpty, !start.contains("*") { return start }
        }
        return nil
    }

    private static func place(_ pattern: String) -> String {
        let path = pattern.hasPrefix("//") ? String(pattern.dropFirst()) : pattern
        let plain = path.hasPrefix("./") ? String(path.dropFirst(2)) : path
        if plain.hasSuffix("/**"), !plain.dropLast(3).contains("*") { return "files in \(plain.dropLast(3))" }
        return plain.contains("*") ? "files like \(plain)" : plain
    }

    /// "plugin_github_github" is the github plugin's; "claude_ai_Slack" is Slack on claude.ai.
    private static func connectionName(_ name: String) -> String {
        name.hasPrefix("claude_ai_") ? name.dropFirst("claude_ai_".count).replacingOccurrences(of: "_", with: " ") + " (claude.ai)" : name
    }
}
