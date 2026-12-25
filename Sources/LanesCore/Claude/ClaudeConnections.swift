import Foundation

/// A tool or service Claude can use (an MCP server), as it's set up on this Mac: its name, and what
/// it runs or the site it's on. Keys, headers, variables and the rest of its command are never kept.
public struct ClaudeConnection: Equatable, Identifiable, Sendable {
    /// Where it's set up, which decides who changes it.
    public enum Origin: Equatable, Hashable, Sendable {
        /// The account's own, in every folder.
        case account
        /// The account's own, in one folder only.
        case folder(String)
        /// The folder's `.mcp.json`, for everyone who works on it.
        case project(String)
        /// The main folder's, which Lanes gives this account's sessions.
        case mainFolder
        /// Comes with a plugin.
        case plugin(String)
        /// Added on claude.ai. Only Claude Code's own list knows these.
        case claudeAi
    }

    public let name: String
    /// "mcp.notion.com", or "npx airtable-mcp-server".
    public let reaches: String
    public let isSite: Bool
    public let origin: Origin
    public var id: String { "\(origin) \(name)" }

    /// One Claude Code named in its list. "claude.ai Slack" is Slack on claude.ai.
    public static func onClaudeAi(_ name: String) -> ClaudeConnection? {
        name.hasPrefix("claude.ai ") ? ClaudeConnection(name: name, reaches: "claude.ai", isSite: true, origin: .claudeAi) : nil
    }

    /// The name Claude Code's lists and settings use for it.
    public var fullName: String {
        if case .plugin(let id) = origin { return "plugin:\(id.components(separatedBy: "@")[0]):\(name)" }
        return name
    }

    /// Its own configuration, read for what may be shown.
    static func read(name: String, _ config: Any, origin: Origin) -> ClaudeConnection? {
        guard let config = config as? [String: Any] else { return nil }
        if let url = config["url"] as? String {
            // Only the host: the rest of an address can hold a key.
            return ClaudeConnection(name: name, reaches: URLComponents(string: url)?.host?.nonEmpty ?? "A site", isSite: true, origin: origin)
        }
        let words = [config["command"] as? String ?? ""].filter { !$0.isEmpty } + (config["args"] as? [String] ?? [])
        return ClaudeConnection(name: name, reaches: CommandName.of(words), isSite: false, origin: origin)
    }

    private static func list(_ value: Any?, _ origin: Origin) -> [ClaudeConnection] {
        (value as? [String: Any] ?? [:]).compactMap { read(name: $0.key, $0.value, origin: origin) }.sorted { $0.name < $1.name }
    }

    /// The account's own: for every folder, then for one, in the order they're given.
    public static func own(globalConfig file: URL, folders: [String]) -> [ClaudeConnection] {
        guard let object = object(file) else { return [] }
        let projects = object["projects"] as? [String: Any] ?? [:]
        // Folders Lanes hasn't seen come after the ones it has.
        let known = folders.filter { projects[$0] != nil }
        let rest = projects.keys.filter { !known.contains($0) }.sorted()
        return list(object["mcpServers"], .account)
            + (known + rest).flatMap { list((projects[$0] as? [String: Any])?["mcpServers"], .folder($0)) }
    }

    /// The main folder's, as sharing gives them to a session (`MCPConfigBuilder`).
    public static func shared(globalConfig file: URL) -> [ClaudeConnection] { list(object(file)?["mcpServers"], .mainFolder) }

    /// A folder's own `.mcp.json`.
    public static func project(_ folder: String) -> [ClaudeConnection] {
        list(object(URL(fileURLWithPath: folder).appendingPathComponent(".mcp.json"))?["mcpServers"], .project(folder))
    }

    /// Folders the person told Claude Code to trust. In others its list doesn't try what runs a command.
    public static func trustedFolders(globalConfig file: URL) -> Set<String> {
        let projects = object(file)?["projects"] as? [String: Any] ?? [:]
        return Set(projects.filter { ($0.value as? [String: Any])?["hasTrustDialogAccepted"] as? Bool == true }.keys)
    }

    static func plugin(_ value: Any?, id: String) -> [ClaudeConnection] { list(value, .plugin(id)) }

    static func object(_ file: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    // MARK: How they're doing

    public enum State: Equatable, Sendable {
        case connected
        case needsSignIn
        /// The folder's `.mcp.json` waits for the person's yes.
        case waitsForYes
        case off
        case blocked
        case notChecked
        /// With what Claude Code says went wrong. It leaves keys out of that itself.
        case failed(String)
    }

    /// Reads `claude mcp list`: after a line about checking, one line each, "name: what it runs - ✔ Connected".
    /// The name ends at the first ": ", and the state begins at the last " - " with a sign or a known
    /// word after it, since a command can have dashes of its own. Lines that don't fit are left out.
    public static func states(from output: String) -> [(name: String, state: State)] {
        output.components(separatedBy: "\n").compactMap { line -> (String, State)? in
            guard let colon = line.range(of: ": "), let cut = stateStart(line, after: colon.upperBound) else { return nil }
            let name = line[..<colon.lowerBound].trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, let state = state(String(line[cut...])) else { return nil }
            return (name, state)
        }
    }

    private static func stateStart(_ line: String, after start: String.Index) -> String.Index? {
        let sign = #" - (?=([^\w\s"'/.@~]\S*\s+)?(Connected|Needs auth|Failed|Connection error|Pending|Rejected|Disabled|Blocked|Not checked|Not configured|Skipp))"#
        var from = start, found: String.Index?
        while let match = line.range(of: sign, options: [.regularExpression, .caseInsensitive], range: from..<line.endIndex) {
            found = match.upperBound
            from = match.upperBound
        }
        return found
    }

    private static func state(_ text: String) -> State? {
        func says(_ word: String) -> Bool { text.range(of: word, options: .caseInsensitive) != nil }
        if says("needs auth") { return .needsSignIn }
        if says("not checked") { return .notChecked }
        if says("pending") { return .waitsForYes }
        if says("disabled") || says("rejected") { return .off }
        if says("blocked") { return .blocked }
        if says("failed") || says("error") || says("not configured") || says("skipp") {
            let words = text.drop { !$0.isLetter }
            return .failed(String(words.prefix(200)).trimmingCharacters(in: .whitespaces))
        }
        return says("connected") ? .connected : nil
    }

    // MARK: Changing them, with Claude Code's own commands

    /// What the person fills in to add one.
    public struct New: Equatable, Sendable {
        public var name = ""
        public var isSite = true
        /// The address, or the command with what's passed to it.
        public var target = ""
        /// Headers for a site, variables for a command.
        public var secrets: [(name: String, value: String)] = []
        /// Only in this folder; nil: everywhere in the account.
        public var folder: String?

        public init() {}

        public static func == (a: New, b: New) -> Bool {
            a.name == b.name && a.isSite == b.isSite && a.target == b.target && a.folder == b.folder
                && a.secrets.map(\.name) == b.secrets.map(\.name) && a.secrets.map(\.value) == b.secrets.map(\.value)
        }

        private var filled: [(name: String, value: String)] {
            secrets.map { ($0.name.trimmingCharacters(in: .whitespaces), $0.value) }.filter { !$0.name.isEmpty || !$0.value.isEmpty }
        }

        /// Names Claude Code keeps for its own.
        static let reserved: Set<String> = ["workspace", "claude-in-chrome", "computer-use"]

        /// What's still missing or wrong; nil when it can be added.
        public func problem(existing: [String]) -> String? {
            if name.isEmpty { return "Give it a name." }
            if name.range(of: #"^[A-Za-z0-9_][A-Za-z0-9_-]*$"#, options: .regularExpression) == nil { return "A name has only letters, numbers, - and _." }
            if Self.reserved.contains(name.lowercased()) { return "Claude Code uses that name itself. Choose another." }
            if existing.contains(name) { return "This account has a \(name) there already. Remove it first, or choose another name." }
            if isSite {
                guard let parts = URLComponents(string: target.trimmingCharacters(in: .whitespaces)), ["http", "https"].contains(parts.scheme?.lowercased()), parts.host?.isEmpty == false else {
                    return "Write its address, beginning with https://."
                }
            } else if CommandWords.split(target).isEmpty { return "Write the command that starts it." }
            for secret in filled {
                if secret.name.isEmpty { return "Each value needs a name." }
                let pattern = isSite ? #"^[A-Za-z0-9-]+$"# : #"^[A-Za-z_][A-Za-z0-9_]*$"#
                if secret.name.range(of: pattern, options: .regularExpression) == nil { return "“\(secret.name)” can't be \(isSite ? "a header's" : "a variable's") name." }
                if secret.value.contains(where: \.isNewline) { return "\(secret.name) has a line break in it. Paste it again without one." }
            }
            return nil
        }

        /// The server as `claude mcp add-json` reads it. It goes to the command's input, so no key is
        /// ever on a command line, where other programs could see it.
        public var json: Data { data(hiding: false) }

        /// The same, with dots for every value: what's shown before it's added.
        public var shown: String { String(decoding: data(hiding: true), as: UTF8.self) }

        private func data(hiding: Bool) -> Data {
            let values = Dictionary(filled.map { ($0.name, hiding ? "••••" : $0.value.trimmingCharacters(in: .whitespaces)) }) { _, last in last }
            var object: [String: Any]
            if isSite {
                object = ["type": "http", "url": target.trimmingCharacters(in: .whitespaces)]
                if !values.isEmpty { object["headers"] = values }
            } else {
                let words = CommandWords.split(target)
                object = ["type": "stdio", "command": words.first ?? "", "args": Array(words.dropFirst())]
                if !values.isEmpty { object["env"] = values }
            }
            return (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
        }
    }

    /// The first Claude Code that reads a server from its input.
    public static let addsFromInput = ClaudeVersion(2, 1, 327)

    public static func addArguments(_ new: New) -> [String] {
        ["mcp", "add-json", "--scope", new.folder == nil ? "user" : "local", new.name, "-"]
    }

    /// nil for one that isn't the account's own to remove.
    public var removeArguments: [String]? {
        switch origin {
        case .account: ["mcp", "remove", "--scope", "user", name]
        case .folder: ["mcp", "remove", "--scope", "local", name]
        default: nil
        }
    }

    public static func signInArguments(_ name: String) -> [String] { ["mcp", "login", name] }
    public static let listArguments = ["mcp", "list"]
}

/// A plugin on this Mac: from the record Claude Code keeps, its own description, and what's in it.
public struct ClaudePlugin: Equatable, Identifiable, Sendable {
    /// `name@marketplace`, as settings name it.
    public let id: String
    public let what: String
    public let version: String?
    /// nil when only the settings mention it: it isn't on this Mac.
    public let folder: URL?
    /// Only in one project.
    public let project: String?
    /// "3 skills", "2 helpers", "1 connection"…
    public let holds: [String]
    public let connections: [ClaudeConnection]

    public var name: String { id.components(separatedBy: "@")[0] }
    public var from: String { id.components(separatedBy: "@").dropFirst().joined(separator: "@") }

    public static func list(accountFolder: URL, settings: ClaudeChoices) -> [ClaudePlugin] {
        let record = ClaudeConnection.object(accountFolder.appendingPathComponent("plugins/installed_plugins.json"))?["plugins"] as? [String: Any] ?? [:]
        var out = record.compactMap { id, value -> ClaudePlugin? in
            // One install, or one for each place it's installed in.
            guard let install = (value as? [[String: Any]])?.first ?? value as? [String: Any] else { return nil }
            return read(id: id, install: install)
        }
        let missing = settings.plugins.keys.filter { id in !out.contains { $0.id == id } }
        out += missing.map { ClaudePlugin(id: $0, what: "", version: nil, folder: nil, project: nil, holds: [], connections: []) }
        return out.sorted { $0.id.localizedCaseInsensitiveCompare($1.id) == .orderedAscending }
    }

    private static func read(id: String, install: [String: Any]) -> ClaudePlugin {
        let folder = (install["installPath"] as? String).map { URL(fileURLWithPath: $0, isDirectory: true) }.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
        guard let folder else { return ClaudePlugin(id: id, what: "", version: install["version"] as? String, folder: nil, project: install["projectPath"] as? String, holds: [], connections: []) }
        let manifest = ClaudeConnection.object(folder.appendingPathComponent(".claude-plugin/plugin.json")) ?? [:]
        let servers = manifest["mcpServers"] as? [String: Any] ?? ClaudeConnection.object(folder.appendingPathComponent(".mcp.json")).map { $0["mcpServers"] as? [String: Any] ?? $0 }
        let connections = ClaudeConnection.plugin(servers, id: id)
        let hooks = ClaudeConnection.object(folder.appendingPathComponent("hooks/hooks.json"))?["hooks"] ?? manifest["hooks"]
        let counts = [(ClaudeFile.list(.skill, in: folder).count, "skill"), (ClaudeFile.list(.command, in: folder).count, "command"), (ClaudeFile.list(.agent, in: folder).count, "helper"),
                      (connections.count, "connection"), (ClaudeHook.list(hooks).count, "hook")]
        return ClaudePlugin(id: id, what: manifest["description"] as? String ?? "", version: install["version"] as? String ?? manifest["version"] as? String, folder: folder,
                            project: install["projectPath"] as? String, holds: counts.filter { $0.0 > 0 }.map { "\($0.0) \($0.1)\($0.0 == 1 ? "" : "s")" }, connections: connections)
    }
}
