import Foundation

/// Every place on disk Lanes uses. Tests and the debug build can move all of
/// them under one folder with `LANES_TEST_HOME`, so a run never touches real data.
public struct AppPaths: Sendable, Equatable {
    /// The home folder whose `~/.claude` and `~/.claude-accounts` Lanes uses.
    public let home: URL
    /// Lanes' own data: `~/Library/Application Support/Lanes`.
    public let appSupport: URL
    /// Lanes' own log: `~/Library/Logs/Lanes`.
    public let logs: URL

    /// A preview (`make preview`) keeps its own data beside the Lanes the person uses, whose data
    /// is here: it reads the accounts from there once and never writes there. It also leaves the
    /// accounts' folders and sign-ins as they are.
    public let previewOf: URL?
    public var isPreview: Bool { previewOf != nil }

    public init(home: URL, appSupport: URL, logs: URL, previewOf: URL? = nil) {
        self.home = home
        self.appSupport = appSupport
        self.logs = logs
        self.previewOf = previewOf
    }

    /// The same places for a preview.
    private var preview: AppPaths {
        AppPaths(home: home, appSupport: appSupport.deletingLastPathComponent().appendingPathComponent("Lanes Preview", isDirectory: true),
                 logs: logs.deletingLastPathComponent().appendingPathComponent("Lanes Preview", isDirectory: true), previewOf: appSupport)
    }

    /// A preview's first start: the accounts and what's known of their limits, copied once.
    /// True when it did.
    public func copyAccountsForPreview() -> Bool {
        let fm = FileManager.default
        guard let previewOf, !fm.fileExists(atPath: accountsFile.path) else { return false }
        try? Self.ensurePrivateDirectory(appSupport)
        for file in [accountsFile, usageFile] {
            let from = previewOf.appendingPathComponent(file.lastPathComponent)
            guard let data = try? Data(contentsOf: from) else { continue }
            fm.createFile(atPath: file.path, contents: data, attributes: [.posixPermissions: 0o600])
        }
        return fm.fileExists(atPath: accountsFile.path)
    }

    public static func standard(environment: [String: String] = ProcessInfo.processInfo.environment,
                                preview: Bool = Bundle.main.object(forInfoDictionaryKey: "LanesPreview") as? Bool == true) -> AppPaths {
        let paths = usual(environment)
        return preview ? paths.preview : paths
    }

    private static func usual(_ environment: [String: String]) -> AppPaths {
        if let testHome = environment["LANES_TEST_HOME"], !testHome.isEmpty {
            let home = URL(fileURLWithPath: testHome, isDirectory: true)
            return AppPaths(home: home,
                            appSupport: home.appendingPathComponent("Library/Application Support/Lanes", isDirectory: true),
                            logs: home.appendingPathComponent("Library/Logs/Lanes", isDirectory: true))
        }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
            ?? home.appendingPathComponent("Library", isDirectory: true)
        return AppPaths(home: home,
                        appSupport: library.appendingPathComponent("Application Support/Lanes", isDirectory: true),
                        logs: library.appendingPathComponent("Logs/Lanes", isDirectory: true))
    }

    public var accountsFile: URL { appSupport.appendingPathComponent("accounts.json") }
    public var sessionsFile: URL { appSupport.appendingPathComponent("sessions.json") }
    /// Conversations another maker's agent has or had a part in. A file of their own: a Lanes from before
    /// them would read them as Claude's.
    public var sharedSessionsFile: URL { appSupport.appendingPathComponent("shared-sessions.json") }
    /// The person's projects, and what each keeps (`ProjectStore`).
    public var projectsDirectory: URL { appSupport.appendingPathComponent("projects", isDirectory: true) }
    /// Where a project's agents reach the running Lanes (`lanes-tools`).
    public var toolsSocket: URL { appSupport.appendingPathComponent("tools.sock") }
    /// What each maker's program last said about itself, so its models show at once.
    public var makersFile: URL { appSupport.appendingPathComponent("makers.json") }
    /// The projects that may start programs of their own (`ProjectTrust`).
    public var trustFile: URL { appSupport.appendingPathComponent("trusted.json") }
    /// What was said in those, one file each (`ChatLog`).
    public var chatsDirectory: URL { appSupport.appendingPathComponent("chats", isDirectory: true) }
    public var sharingStateFile: URL { appSupport.appendingPathComponent("sharing-state.json") }
    /// The last usage each account reported, so it survives restarts.
    public var usageFile: URL { appSupport.appendingPathComponent("usage.json") }
    /// Status-line reports from running sessions (usage, limits).
    public var statusDirectory: URL { appSupport.appendingPathComponent("status", isDirectory: true) }
    /// The reply each running session is writing now (`lanes-live-text`).
    public var liveDirectory: URL { appSupport.appendingPathComponent("live", isDirectory: true) }
    /// Private MCP configuration files handed to sessions (may hold keys: mode 0600).
    public var mcpDirectory: URL { appSupport.appendingPathComponent("mcp", isDirectory: true) }
    /// Sockets and process ids of sessions kept running while Lanes is closed.
    public var keeperDirectory: URL { appSupport.appendingPathComponent("keep", isDirectory: true) }
    /// What was written and not sent. The person's own words, so never in the daily copies.
    public var draftsFile: URL { appSupport.appendingPathComponent("drafts.json") }
    public var schedulesFile: URL { appSupport.appendingPathComponent("schedules.json") }
    /// The words of saved conversations, only while search inside them is on.
    public var searchFile: URL { appSupport.appendingPathComponent("search/words.db") }
    /// A copy a day of the files above (`SafetyCopies`).
    public var copiesDirectory: URL { appSupport.appendingPathComponent("copies", isDirectory: true) }
    /// Held by the one copy of Lanes that uses these files (`InstanceLock`).
    public var lockFile: URL { appSupport.appendingPathComponent("lanes.lock") }
    /// Where new accounts' folders go.
    public var accountsRoot: URL { home.appendingPathComponent(".claude-accounts", isDirectory: true) }

    /// Shows a path with `~` for the home folder.
    public func displayPath(_ url: URL) -> String { displayPath(url.path) }

    public func displayPath(_ path: String) -> String {
        // Claude Code names files by their real path (/private/var…), which can differ from the home folder's.
        for homePath in [home.standardizedFileURL.path, ProjectKey.realPath(home).path] {
            if path == homePath { return "~" }
            if path.hasPrefix(homePath + "/") { return "~" + path.dropFirst(homePath.count) }
        }
        return path
    }

    /// Creates a private folder (0700) if needed.
    public static func ensurePrivateDirectory(_ url: URL) throws {
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) {
            try fm.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
    }
}
