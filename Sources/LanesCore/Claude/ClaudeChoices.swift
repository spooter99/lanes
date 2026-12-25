import Foundation

/// How the person wants Claude Code to work, chosen in Lanes' Settings: for every account
/// (`Preferences.claude`), or for one (`Account.claude`), whose choices win. Lanes keeps them in its
/// own file and gives them to the sessions it starts through Claude Code's documented `--settings`,
/// so nobody's `settings.json` is ever written, and other programs' sessions don't change.
/// A choice that isn't made leaves what the account's own settings say.
public struct ClaudeChoices: Codable, Equatable, Hashable, Sendable {
    /// An alias (`opus`), or a model's full name.
    public var model: String?
    public var effort: Effort?
    /// The mode new conversations begin in.
    public var startMode: PermissionMode?
    public var outputStyle: String?
    public var language: String?
    /// How full a conversation gets, in tokens, before Claude Code shortens it.
    public var compactAt: Int?
    /// What a separate copy of the project (`--worktree`) begins from.
    public var copyFrom: CopyFrom?
    public var switches: [Switch: Bool] = [:]
    /// Lanes' own: whether new conversations connect to claude.ai (`--remote-control`).
    public var remoteControl: Bool?
    public var rules = PermissionRules()
    /// More folders Claude may work in.
    public var folders: [String] = []
    /// Connections by name: false keeps one out of Lanes' sessions.
    public var servers: [String: Bool] = [:]
    /// Plugins by id (`name@marketplace`), and the person's skills by name.
    public var plugins: [String: Bool] = [:]
    public var skills: [String: Bool] = [:]

    public init() {}

    public var isEmpty: Bool { self == ClaudeChoices() }

    /// The levels Claude Code keeps as a default. Its fifth, max, is for one session only.
    public enum Effort: String, Codable, CaseIterable, Sendable { case low, medium, high, xhigh }

    public enum CopyFrom: String, Codable, CaseIterable, Sendable {
        /// The main branch, as it is on the server.
        case fresh
        /// What's checked out now, with commits not pushed yet.
        case head
    }

    /// Settings that are on or off.
    public enum Switch: String, Codable, CaseIterable, Sendable {
        case thinking, fastMode, compaction, checkpoints, memory, suggestions, recap, carryOn,
             commitName, pullRequestName, sessionLink, sandbox, sandboxFree, claudeAiConnectors
    }

    // MARK: Two together

    /// These, with `account`'s own choices over them. Rules and folders add up, as they do between
    /// Claude Code's own settings files: a rule for every account holds in each.
    public func with(_ account: ClaudeChoices) -> ClaudeChoices {
        var out = self
        out.model = account.model ?? model
        out.effort = account.effort ?? effort
        out.startMode = account.startMode ?? startMode
        out.outputStyle = account.outputStyle ?? outputStyle
        out.language = account.language ?? language
        out.compactAt = account.compactAt ?? compactAt
        out.copyFrom = account.copyFrom ?? copyFrom
        out.remoteControl = account.remoteControl ?? remoteControl
        out.switches.merge(account.switches) { _, own in own }
        out.servers.merge(account.servers) { _, own in own }
        out.plugins.merge(account.plugins) { _, own in own }
        out.skills.merge(account.skills) { _, own in own }
        out.rules = rules.adding(account.rules)
        out.folders = folders.adding(account.folders)
        return out
    }

    /// What of these reaches a conversation that's picked up again: Claude Code brings its model and
    /// mode back itself, and Remote Control is each conversation's own.
    public var whenResumed: ClaudeChoices {
        var out = self
        (out.model, out.startMode, out.remoteControl, out.copyFrom) = (nil, nil, nil, nil)
        return out
    }

    // MARK: As Claude Code's settings

    /// The documented settings keys they stand for (code.claude.com/docs/en/settings-reference), for
    /// `--settings`. Lists there are added to the account's own; everything else goes over it.
    public var settings: [String: Any] {
        var out = Nested()
        out["model"] = model
        out["effortLevel"] = effort?.rawValue
        out["permissions.defaultMode"] = startMode?.settingsValue
        out["outputStyle"] = outputStyle
        out["language"] = language
        out["autoCompactWindow"] = compactAt
        out["worktree.baseRef"] = copyFrom?.rawValue
        for (item, on) in switches { out[item.key] = item.written(on) }
        if !rules.allow.isEmpty { out["permissions.allow"] = rules.allow }
        if !rules.ask.isEmpty { out["permissions.ask"] = rules.ask }
        if !rules.deny.isEmpty { out["permissions.deny"] = rules.deny }
        if !folders.isEmpty { out["permissions.additionalDirectories"] = folders }
        let kept = servers.filter { !$0.value }.keys.sorted()
        if !kept.isEmpty { out["deniedMcpServers"] = kept.map { ["serverName": $0] } }
        // By name, not by path: a plugin's or a skill's name can have a dot in it.
        if !plugins.isEmpty { out["enabledPlugins"] = plugins }
        if !skills.isEmpty { out["skillOverrides"] = skills.mapValues { $0 ? "on" : "off" } }
        return out.object
    }

    /// What a `settings.json` says about the same things. Only these: nothing else in the file, and
    /// never a value under `env`, is kept.
    public init(settings object: [String: Any]) {
        let file = Nested(object)
        model = (file["model"] as? String)?.nonEmpty
        effort = (file["effortLevel"] as? String).flatMap(Effort.init)
        startMode = (file["permissions.defaultMode"] as? String).flatMap(PermissionMode.init(settingsValue:))
        outputStyle = (file["outputStyle"] as? String)?.nonEmpty
        language = (file["language"] as? String)?.nonEmpty
        compactAt = file["autoCompactWindow"] as? Int
        copyFrom = (file["worktree.baseRef"] as? String).flatMap(CopyFrom.init)
        for item in Switch.allCases { switches[item] = file[item.key].flatMap(item.read) }
        // One switch for all of it, and the older one for the first two.
        if file["attribution"] as? Bool == false {
            for item in [Switch.commitName, .pullRequestName, .sessionLink] { switches[item] = false }
        } else if file["includeCoAuthoredBy"] as? Bool == false, file["attribution.commit"] == nil, file["attribution.pr"] == nil {
            for item in [Switch.commitName, .pullRequestName] { switches[item] = false }
        }
        rules = PermissionRules(allow: file["permissions.allow"] as? [String] ?? [], ask: file["permissions.ask"] as? [String] ?? [],
                                deny: file["permissions.deny"] as? [String] ?? [])
        folders = file["permissions.additionalDirectories"] as? [String] ?? []
        for entry in file["deniedMcpServers"] as? [[String: Any]] ?? [] {
            if let name = entry["serverName"] as? String { servers[name] = false }
        }
        plugins = (file["enabledPlugins"] as? [String: Any] ?? [:]).compactMapValues { $0 as? Bool }
        skills = (file["skillOverrides"] as? [String: Any] ?? [:]).compactMapValues { ($0 as? String).map { $0 != "off" } }
    }

    // MARK: Saved

    // Tolerant: a file from another version may miss some, or say things this one doesn't know.
    enum CodingKeys: String, CodingKey {
        case model, effort, startMode, outputStyle, language, compactAt, copyFrom, switches, remoteControl, rules, folders, servers, plugins, skills
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys) -> T? { try? c.decode(T.self, forKey: key) }
        model = read(.model)
        effort = read(.effort)
        startMode = read(.startMode)
        outputStyle = read(.outputStyle)
        language = read(.language)
        compactAt = read(.compactAt)
        copyFrom = read(.copyFrom)
        remoteControl = read(.remoteControl)
        for (name, on) in read(.switches) ?? [String: Bool]() { if let item = Switch(rawValue: name) { switches[item] = on } }
        rules = read(.rules) ?? PermissionRules()
        folders = read(.folders) ?? []
        servers = read(.servers) ?? [:]
        plugins = read(.plugins) ?? [:]
        skills = read(.skills) ?? [:]
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(model, forKey: .model)
        try c.encodeIfPresent(effort, forKey: .effort)
        try c.encodeIfPresent(startMode, forKey: .startMode)
        try c.encodeIfPresent(outputStyle, forKey: .outputStyle)
        try c.encodeIfPresent(language, forKey: .language)
        try c.encodeIfPresent(compactAt, forKey: .compactAt)
        try c.encodeIfPresent(copyFrom, forKey: .copyFrom)
        try c.encodeIfPresent(remoteControl, forKey: .remoteControl)
        if !switches.isEmpty { try c.encode(Dictionary(uniqueKeysWithValues: switches.map { ($0.key.rawValue, $0.value) }), forKey: .switches) }
        if !rules.isEmpty { try c.encode(rules, forKey: .rules) }
        if !folders.isEmpty { try c.encode(folders, forKey: .folders) }
        if !servers.isEmpty { try c.encode(servers, forKey: .servers) }
        if !plugins.isEmpty { try c.encode(plugins, forKey: .plugins) }
        if !skills.isEmpty { try c.encode(skills, forKey: .skills) }
    }
}

extension ClaudeChoices.Switch {
    /// Its key in Claude Code's settings.
    var key: String {
        switch self {
        case .thinking: "alwaysThinkingEnabled"
        case .fastMode: "fastMode"
        case .compaction: "autoCompactEnabled"
        case .checkpoints: "fileCheckpointingEnabled"
        case .memory: "autoMemoryEnabled"
        case .suggestions: "promptSuggestionEnabled"
        case .recap: "awaySummaryEnabled"
        case .carryOn: "autoContinueAtUsageLimit"
        case .commitName: "attribution.commit"
        case .pullRequestName: "attribution.pr"
        case .sessionLink: "attribution.sessionUrl"
        case .sandbox: "sandbox.enabled"
        case .sandboxFree: "sandbox.autoAllowBashIfSandboxed"
        case .claudeAiConnectors: "disableClaudeAiConnectors"
        }
    }

    /// What Claude Code does when nothing says otherwise.
    public var usual: Bool {
        switch self {
        case .fastMode, .sandbox, .sandboxFree: false
        default: true
        }
    }

    /// The value that holds as soon as any settings file has it, whatever `--settings` says.
    public var holds: Bool? { self == .claudeAiConnectors ? false : nil }

    /// Claude's name is a text there, empty for none. On is only written over an "off", and then it's
    /// Claude Code's own words (without the model's name, which only it knows).
    func written(_ on: Bool) -> Any {
        switch self {
        case .commitName: on ? "Co-Authored-By: Claude <noreply@anthropic.com>" : ""
        case .pullRequestName: on ? "\u{1F916} Generated with [Claude Code](https://claude.com/claude-code)" : ""
        case .claudeAiConnectors: !on
        default: on
        }
    }

    func read(_ value: Any) -> Bool? {
        switch self {
        case .commitName, .pullRequestName: (value as? String).map { !$0.isEmpty }
        case .claudeAiConnectors: (value as? Bool).map { !$0 }
        default: value as? Bool
        }
    }
}

extension PermissionMode: Codable {
    /// `permissions.defaultMode`'s words for it.
    var settingsValue: String {
        switch self {
        case .manual: "default"
        case .bypass: "bypassPermissions"
        default: rawValue
        }
    }

    init?(settingsValue: String) {
        guard let mode = Self.allCases.first(where: { $0.settingsValue == settingsValue || $0.rawValue == settingsValue }) else { return nil }
        self = mode
    }
}

/// Where a value comes from: the closest place that says it.
public enum ClaudeChoiceSource: Equatable, Sendable {
    /// Chosen in Lanes, where the person is looking.
    case here
    /// Chosen in Lanes for every account.
    case everyAccount
    /// The account's own `settings.json`.
    case account
    /// Nowhere: Claude Code does as it usually does.
    case usual

    public static func of<T>(_ here: T?, everyAccount: T?, account: T?) -> (value: T?, source: ClaudeChoiceSource) {
        if let here { return (here, .here) }
        if let everyAccount { return (everyAccount, .everyAccount) }
        if let account { return (account, .account) }
        return (nil, .usual)
    }
}

/// A model to choose by its family, in the order Claude Code lists them.
public struct ClaudeFamily: Identifiable, Sendable {
    /// Claude Code's alias for its newest.
    public let id: String
    public let name: String
    public let what: String

    public static let all = [ClaudeFamily(id: "opus", name: "Opus", what: "For most work, and hard work"),
                             ClaudeFamily(id: "sonnet", name: "Sonnet", what: "For everyday tasks"),
                             ClaudeFamily(id: "haiku", name: "Haiku", what: "The quickest"),
                             ClaudeFamily(id: "fable", name: "Fable", what: "For the hardest, longest jobs")]
    /// Opus while it plans, Sonnet once it works.
    public static let planner = ClaudeFamily(id: "opusplan", name: "Opus to plan, Sonnet to build", what: "Opus in plan mode, Sonnet otherwise")

    /// "Opus" for `opus`; a full name stays as it is.
    public static func name(of model: String) -> String { (all + [planner]).first { $0.id == model }?.name ?? model }
}

/// An object read and written by dotted path.
private struct Nested {
    var object: [String: Any]
    init(_ object: [String: Any] = [:]) { self.object = object }

    subscript(path: String) -> Any? {
        get { SettingsSync.value(at: path.components(separatedBy: "."), in: object) }
        set { if let newValue { object = SettingsSync.setting(newValue, at: path.components(separatedBy: "."), in: object) } }
    }
}

extension Array where Element == String {
    /// These, and those of `others` that aren't here yet.
    func adding(_ others: [String]) -> [String] {
        var seen = Set(self)
        return self + others.filter { seen.insert($0).inserted }
    }
}
