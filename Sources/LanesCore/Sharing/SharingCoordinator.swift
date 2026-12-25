import Foundation
import CryptoKit

/// What Lanes has put into one account's folder, so it can update or undo exactly that.
public struct SharingState: Codable, Equatable, Sendable {
    public var settings: SettingsSync.State
    /// Links Lanes made, as "kind/entry".
    public var links: [String]
    /// Hash of the keybindings.json Lanes last copied in.
    public var keybindingsHash: String?
    /// The main folder these items came from. When the main folder changes, they're taken
    /// out (once that's safe) before anything is shared from the new one.
    public var source: ConfigFolder?

    public init(settings: SettingsSync.State = .init(), links: [String] = [], keybindingsHash: String? = nil,
                source: ConfigFolder? = nil) {
        self.settings = settings
        self.links = links
        self.keybindingsHash = keybindingsHash
        self.source = source
    }

    enum CodingKeys: String, CodingKey { case settings, links, keybindingsHash, source, copied }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let settings = try? c.decode(SettingsSync.State.self, forKey: .settings) {
            self.settings = settings
        } else if let copied = try? c.decode([String: String].self, forKey: .copied) {
            // Files from before links were recorded held only the settings state.
            self.settings = SettingsSync.State(copied: copied)
        } else {
            self.settings = .init()
        }
        links = (try? c.decode([String].self, forKey: .links)) ?? []
        keybindingsHash = try? c.decode(String.self, forKey: .keybindingsHash)
        source = try? c.decode(ConfigFolder.self, forKey: .source)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(settings, forKey: .settings)
        try c.encode(links, forKey: .links)
        try c.encodeIfPresent(keybindingsHash, forKey: .keybindingsHash)
        try c.encodeIfPresent(source, forKey: .source)
    }

    func managed(_ kind: EntryLinker.Kind) -> Set<String> {
        Set(links.compactMap { item in
            let parts = item.split(separator: "/", maxSplits: 1)
            return parts.count == 2 && parts[0] == kind.rawValue ? String(parts[1]) : nil
        })
    }

    mutating func setManaged(_ kind: EntryLinker.Kind, _ names: Set<String>) {
        links.removeAll { $0.hasPrefix(kind.rawValue + "/") }
        links += names.sorted().map { "\(kind.rawValue)/\($0)" }
        links.sort()
    }
}

/// Puts an account's sharing choices into effect (PLAN.md §4.6).
///
/// Two kinds of sharing:
/// - **In the account's folder** (instructions, skills and the like, settings):
///   written by `applyFolderItems`. The caller must only do this when no session
///   started outside Lanes runs in that account, or after the person clicked
///   "Apply now", because Claude Code reloads these files in running sessions.
/// - **At launch only** (memory, MCP servers): `launchAdditions` returns what to pass
///   to the session (`--settings`, `--mcp-config`). Nothing is written into the
///   account's folder for these.
///
/// Lanes never writes into `~/.claude` (the standard folder), whatever the main folder is.
/// The main folder itself is never changed, except that an empty memory folder is
/// created there for a project that has none yet.
public enum SharingCoordinator {
    public struct FolderReport: Equatable, Sendable {
        public var instructions: String?
        public var links: [EntryLinker.Kind: EntryLinker.Result] = [:]
        public var settings: SettingsSync.SyncOutcome?
        public var notes: [String] = []

        public init() {}

        /// The account's own entries that Lanes left in place.
        public var conflicts: [String] {
            links.flatMap { kind, result in result.conflicts.map { "\(kind.rawValue)/\($0)" } }.sorted()
        }
    }

    public struct LaunchAdditions: Sendable {
        /// Keys for the session's `--settings` JSON.
        public var settings: [String: String] = [:]
        public var mcpConfigFile: URL?
        public var notes: [String] = []
    }

    static let linkedKinds: [EntryLinker.Kind] = [.skills, .agents, .commands, .outputStyles]

    /// The main folder must exist for anything to be shared from it. On a Mac where
    /// plain `claude` was never used, `~/.claude` may not exist; Lanes then shares
    /// nothing rather than create it (the person can pick another main folder).
    public static func mainFolderExists(_ source: ConfigFolder, home: URL) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: source.url(home: home).path, isDirectory: &isDir) && isDir.boolValue
    }

    /// True when the account's folder is the main folder itself (nothing to share).
    public static func isSource(_ account: Account, source: ConfigFolder, home: URL) -> Bool {
        sameFolder(account.folder, source, home: home)
    }

    /// True when both name the same folder on disk.
    public static func sameFolder(_ a: ConfigFolder, _ b: ConfigFolder, home: URL) -> Bool {
        EntryLinker.canonicalPath(a.url(home: home)) == EntryLinker.canonicalPath(b.url(home: home))
    }

    /// True when one folder is inside the other (by real paths). Two accounts in such folders
    /// mix their state, and moving the outer one to the Trash takes the inner one with it.
    public static func nested(_ a: URL, _ b: URL) -> Bool {
        let pa = EntryLinker.canonicalPath(a), pb = EntryLinker.canonicalPath(b)
        return pa.hasPrefix(pb + "/") || pb.hasPrefix(pa + "/")
    }

    public static func applyFolderItems(account: Account, source: ConfigFolder, home: URL,
                                        state previous: SharingState, settingsAllowed: Bool)
        throws -> (FolderReport, SharingState) {
        var report = FolderReport()
        var state = previous
        guard !isSource(account, source: source, home: home) else { return (report, state) }
        if account.folder.isStandard {
            report.notes.append("Lanes never writes into ~/.claude, so its folder items aren't shared.")
            return (report, state)
        }
        guard mainFolderExists(source, home: home) else {
            report.notes.append("The main folder doesn't exist yet, so nothing is shared.")
            return (report, state)
        }
        let target = account.folder.url(home: home)
        let main = source.url(home: home)
        let fm = FileManager.default
        if !fm.fileExists(atPath: target.path) {
            try fm.createDirectory(at: target, withIntermediateDirectories: true)
        }
        let choices = account.sharing

        // Instructions: the CLAUDE.md import line and rule links.
        report.instructions = try updateClaudeMd(share: choices.instructions, target: target, main: main, home: home)
        try link(.rules, share: choices.instructions, main: main, target: target, state: &state, report: &report)

        // Skills, agents, commands, output styles.
        for kind in linkedKinds {
            try link(kind, share: choices.skills, main: main, target: target, state: &state, report: &report)
        }

        // Settings and keybindings.
        if choices.settings {
            if settingsAllowed {
                let (outcome, newSettings) = try SettingsSync.sync(sourceFolder: main, targetFolder: target, previous: state.settings)
                report.settings = outcome
                state.settings = newSettings
                state.keybindingsHash = try copyKeybindings(main: main, target: target, lastCopied: state.keybindingsHash)
            } else {
                report.notes.append("Settings sharing is off in Lanes > Settings.")
            }
        } else if !state.settings.isEmpty || state.keybindingsHash != nil {
            let (outcome, newSettings) = try unshareSettings(target: target, previous: state.settings)
            report.settings = outcome
            state.settings = newSettings
            try removeKeybindings(target: target, lastCopied: state.keybindingsHash)
            state.keybindingsHash = nil
        }
        state.source = source
        return (report, state)
    }

    /// Takes out everything Lanes put into the account's folder from `oldSource`: the
    /// CLAUDE.md block, the links, the copied settings and keybindings. For when the main
    /// folder changes. Like `applyFolderItems`, the caller must only do this when it's safe.
    /// Works even when the old main folder is gone. Returns the emptied state.
    public static func clearFolderItems(account: Account, oldSource: ConfigFolder, home: URL,
                                        state previous: SharingState) throws -> SharingState {
        let target = account.folder.url(home: home)
        guard !account.folder.isStandard, FileManager.default.fileExists(atPath: target.path) else { return SharingState() }
        let main = oldSource.url(home: home)
        var state = previous
        _ = try updateClaudeMd(share: false, target: target, main: main, home: home)
        for kind in [EntryLinker.Kind.rules] + linkedKinds {
            let managed = state.managed(kind)
            guard !managed.isEmpty else { continue }
            _ = try EntryLinker.unlinkAll(kind: kind, sourceFolder: main, targetFolder: target, managed: managed)
            state.setManaged(kind, [])
        }
        if !state.settings.isEmpty {
            _ = try unshareSettings(target: target, previous: state.settings)
        }
        try removeKeybindings(target: target, lastCopied: state.keybindingsHash)
        return SharingState()
    }

    private static func link(_ kind: EntryLinker.Kind, share: Bool, main: URL, target: URL,
                             state: inout SharingState, report: inout FolderReport) throws {
        let managed = state.managed(kind)
        if share {
            let result = try EntryLinker.sync(kind: kind, sourceFolder: main, targetFolder: target, managed: managed)
            report.links[kind] = result
            if result.skippedLinkedFolder {
                report.notes.append("This account's \(kind.rawValue) folder is a link, so Lanes leaves it alone.")
            }
            state.setManaged(kind, result.managed)
        } else if !managed.isEmpty {
            _ = try EntryLinker.unlinkAll(kind: kind, sourceFolder: main, targetFolder: target, managed: managed)
            state.setManaged(kind, [])
        }
    }

    /// Adds or removes Lanes' import block in the account's CLAUDE.md.
    static func updateClaudeMd(share: Bool, target: URL, main: URL, home: URL) throws -> String? {
        let fm = FileManager.default
        let file = target.appendingPathComponent("CLAUDE.md")
        if EntryLinker.linkDestination(file) != nil {
            return "This account's CLAUDE.md is a link, so Lanes leaves it alone."
        }
        var content = ""
        if fm.fileExists(atPath: file.path) {
            // Never replace a file Lanes can't read as text.
            guard let text = try? String(contentsOf: file, encoding: .utf8) else {
                return "This account's CLAUDE.md isn't plain UTF-8 text, so Lanes leaves it alone."
            }
            content = text
        }
        if share {
            let line = ClaudeMdImport.importLine(for: main.appendingPathComponent("CLAUDE.md"), home: home)
            let updated = ClaudeMdImport.adding(importLine: line, to: content)
            if updated != content {
                try updated.write(to: file, atomically: true, encoding: .utf8)
                return "Added the shared instructions to this account's CLAUDE.md."
            }
            return nil
        }
        guard ClaudeMdImport.contains(content) else { return nil }
        let updated = ClaudeMdImport.removing(from: content)
        if updated.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            try fm.removeItem(at: file)
        } else {
            try updated.write(to: file, atomically: true, encoding: .utf8)
        }
        return "Took the shared instructions out of this account's CLAUDE.md."
    }

    /// Copies the main keybindings.json in, unless the account has its own (one Lanes didn't put there).
    /// Returns the hash of what's now Lanes' copy, or the old one when nothing changed.
    static func copyKeybindings(main: URL, target: URL, lastCopied: String?) throws -> String? {
        let fm = FileManager.default
        let source = main.appendingPathComponent("keybindings.json")
        let destination = target.appendingPathComponent("keybindings.json")
        guard let data = try? Data(contentsOf: source) else { return lastCopied }
        if EntryLinker.linkDestination(destination) != nil { return lastCopied }
        if let existing = try? Data(contentsOf: destination) {
            // Already the same: it stays the account's own unless Lanes put it there.
            if existing == data { return lastCopied }
            // The account's own keybindings: keep them.
            guard let lastCopied, hash(existing) == lastCopied else { return lastCopied }
        }
        if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
        try data.write(to: destination, options: .atomic)
        return hash(data)
    }

    /// Removes the keybindings.json Lanes copied in, unless the account changed it since.
    static func removeKeybindings(target: URL, lastCopied: String?) throws {
        guard let lastCopied else { return }
        let file = target.appendingPathComponent("keybindings.json")
        guard EntryLinker.linkDestination(file) == nil, let data = try? Data(contentsOf: file),
              hash(data) == lastCopied else { return }
        try FileManager.default.removeItem(at: file)
    }

    static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    /// Removes the values Lanes copied that the account hasn't changed since.
    static func unshareSettings(target: URL, previous: SettingsSync.State) throws -> (SettingsSync.SyncOutcome, SettingsSync.State) {
        let file = target.appendingPathComponent("settings.json")
        guard EntryLinker.linkDestination(file) == nil,
              let current = try? SettingsSync.readObject(file) else { return (.unchanged, SettingsSync.State()) }
        let (merged, _) = SettingsSync.merge(current: current, source: [:], previous: previous)
        if NSDictionary(dictionary: merged).isEqual(to: current) { return (.unchanged, SettingsSync.State()) }
        try SettingsSync.writeObject(merged, to: file)
        return (.updated(backup: nil), SettingsSync.State())
    }

    /// What a session in `sessionFolder` gets at launch: the shared memory folder and MCP servers.
    /// `sessionKey` names the session's own MCP file, so sessions starting together don't share one.
    public static func launchAdditions(account: Account, source: ConfigFolder, home: URL, paths: AppPaths,
                                       sessionFolder: URL, sessionKey: String) -> LaunchAdditions {
        var additions = LaunchAdditions()
        guard !isSource(account, source: source, home: home), mainFolderExists(source, home: home) else { return additions }
        let main = source.url(home: home)
        let fm = FileManager.default

        if account.sharing.memory {
            let root = ProjectKey.memoryRoot(for: sessionFolder)
            let projects = main.appendingPathComponent("projects", isDirectory: true)
            if let name = ProjectKey.folderName(for: root, existingIn: projects) {
                let memory = projects.appendingPathComponent(name, isDirectory: true).appendingPathComponent("memory", isDirectory: true)
                do {
                    try fm.createDirectory(at: memory, withIntermediateDirectories: true)
                    additions.settings["autoMemoryDirectory"] = memory.path
                } catch {
                    additions.notes.append("Memory isn't shared in this session: Lanes couldn't create the memory folder.")
                }
            } else {
                additions.notes.append("Memory isn't shared in this session: the folder's path is too long to match safely.")
            }
        }

        if account.sharing.mcpServers {
            let configFile = source.globalConfigFile(home: home)
            let file = mcpFile(paths: paths, sessionKey: sessionKey)
            if let data = try? Data(contentsOf: configFile) {
                let folderPaths = Array(Set([sessionFolder.standardizedFileURL.path, ProjectKey.realPath(sessionFolder).path]))
                let servers = MCPConfigBuilder.servers(globalConfig: data, projectPaths: folderPaths)
                if (try? MCPConfigBuilder.write(servers: servers, to: file)) == true {
                    additions.mcpConfigFile = file
                }
            }
        }
        return additions
    }

    /// A session's private MCP file (it can hold keys, so it's removed with the session).
    public static func mcpFile(paths: AppPaths, sessionKey: String) -> URL {
        paths.mcpDirectory.appendingPathComponent("\(sessionKey).json")
    }

    /// The status-line command the session would have used without Lanes' step:
    /// project local, then project, then the account's settings (settings precedence).
    public static func ownStatusLineCommand(sessionFolder: URL, accountFolder: URL) -> String? {
        let root = ProjectKey.memoryRoot(for: sessionFolder)
        var files: [URL] = []
        for dir in [sessionFolder, root] {
            files.append(dir.appendingPathComponent(".claude/settings.local.json"))
            files.append(dir.appendingPathComponent(".claude/settings.json"))
        }
        files.append(accountFolder.appendingPathComponent("settings.json"))
        for file in files {
            guard let object = try? SettingsSync.readObject(file),
                  let statusLine = object["statusLine"] as? [String: Any],
                  (statusLine["type"] as? String ?? "command") == "command",
                  let command = statusLine["command"] as? String, !command.isEmpty else { continue }
            return command
        }
        return nil
    }

    /// Why a folder can't be an account's own folder, or nil if it can.
    /// Guards against adopting the home folder, the main folder, or anything inside or
    /// around `~/.claude` or the main folder, which would mix two accounts' state.
    public static func folderProblem(_ candidate: URL, home: URL, source: ConfigFolder) -> String? {
        let path = EntryLinker.canonicalPath(candidate)
        let homePath = EntryLinker.canonicalPath(home)
        let protected = [ConfigFolder.standard.url(home: home), source.url(home: home)].map(EntryLinker.canonicalPath)
        if path == "/" || path == homePath { return "That's your whole home folder. Choose a Claude config folder, such as ~/.claude-account2." }
        if !path.hasPrefix(homePath + "/") && !path.hasPrefix("/Volumes/") {
            return "Choose a folder inside your home folder."
        }
        for p in protected {
            if path == p { return "That folder is already your main Claude folder. Add it with “The folder plain claude uses” instead." }
            if path.hasPrefix(p + "/") { return "That folder is inside your main Claude folder." }
            if p.hasPrefix(path + "/") { return "That folder contains your main Claude folder." }
        }
        if path.hasPrefix(homePath + "/Library/") || path == homePath + "/Library" {
            return "Choose a folder outside ~/Library."
        }
        return nil
    }

    /// Why a folder can't be the main folder the accounts share from, or nil if it can.
    /// It must be a Claude folder of its own: not the home folder or ~/Library, not inside
    /// ~/.claude or an account's folder, and not a folder around them.
    public static func mainFolderProblem(_ candidate: URL, home: URL, accountFolders: [URL]) -> String? {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: candidate.path, isDirectory: &isDir), isDir.boolValue else {
            return "That folder doesn't exist."
        }
        let path = EntryLinker.canonicalPath(candidate)
        let homePath = EntryLinker.canonicalPath(home)
        func shown(_ p: String) -> String { p.hasPrefix(homePath + "/") ? "~" + p.dropFirst(homePath.count) : p }
        if path == "/" || path == homePath { return "That's your whole home folder. Choose a Claude folder, such as ~/.claude." }
        if !path.hasPrefix(homePath + "/") && !path.hasPrefix("/Volumes/") {
            return "Choose a folder inside your home folder."
        }
        if path.hasPrefix(homePath + "/Library/") || path == homePath + "/Library" {
            return "Choose a folder outside ~/Library."
        }
        for folder in [ConfigFolder.standard.url(home: home)] + accountFolders {
            let p = EntryLinker.canonicalPath(folder)
            if path.hasPrefix(p + "/") { return "That folder is inside \(shown(p)). Choose the Claude folder itself." }
            if p.hasPrefix(path + "/") { return "That folder contains \(shown(p)). Choose a single Claude folder." }
        }
        let signs = ["settings.json", "CLAUDE.md", "projects", ".claude.json", "skills", "agents", "commands"]
        if !signs.contains(where: { fm.fileExists(atPath: candidate.appendingPathComponent($0).path) }) {
            return "That doesn't look like a Claude folder: it has no settings.json, CLAUDE.md or projects folder."
        }
        return nil
    }
}
