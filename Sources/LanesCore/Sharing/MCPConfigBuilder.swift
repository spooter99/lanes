import Foundation

/// Gives an account's sessions the main folder's MCP servers through Claude Code's
/// documented `--mcp-config` option (code.claude.com/docs/en/mcp), so nothing is
/// written into the account's own MCP list.
///
/// Included: the main folder's own servers (user scope), plus the servers added for
/// the session's folder only (local scope). Servers in a project's `.mcp.json`
/// reach every account anyway. Servers that need a sign-in ask once per account;
/// Lanes never copies those sign-ins.
public enum MCPConfigBuilder {
    /// Reads servers from a `.claude.json`.
    public static func servers(globalConfig data: Data, projectPaths: [String]) -> [String: Any] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        var servers = (object["mcpServers"] as? [String: Any]) ?? [:]
        if let projects = object["projects"] as? [String: Any] {
            for path in projectPaths {
                if let project = projects[path] as? [String: Any],
                   let local = project["mcpServers"] as? [String: Any] {
                    for (name, config) in local { servers[name] = config }
                }
            }
        }
        return servers
    }

    /// Adds tools that Lanes itself gives a session to its file, beside what's there. They're few and needed
    /// all the time, so Claude Code loads them at once instead of looking for them (`alwaysLoad`, documented).
    public static func add(_ tools: [MakerTools], to file: URL) throws {
        var all = servers(in: file)
        for one in tools { all[one.name] = ["type": "stdio", "command": one.command, "args": one.arguments, "env": one.environment, "alwaysLoad": true] }
        try write(servers: all, to: file)
    }

    /// The variables one of a session's servers was given.
    public static func environment(of server: String, in file: URL) -> [String: String] {
        (servers(in: file)[server] as? [String: Any])?["env"] as? [String: String] ?? [:]
    }

    private static func servers(in file: URL) -> [String: Any] {
        (try? Data(contentsOf: file)).map { servers(globalConfig: $0, projectPaths: []) } ?? [:]
    }

    /// Writes `{"mcpServers": …}` to `file`, readable only by the person (it can hold keys).
    /// Returns false (and writes nothing) when there are no servers.
    @discardableResult
    public static func write(servers: [String: Any], to file: URL) throws -> Bool {
        let fm = FileManager.default
        guard !servers.isEmpty else {
            if fm.fileExists(atPath: file.path) { try fm.removeItem(at: file) }
            return false
        }
        try AppPaths.ensurePrivateDirectory(file.deletingLastPathComponent())
        let data = try JSONSerialization.data(withJSONObject: ["mcpServers": servers],
                                              options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try PrivateFile.write(data, to: file)
        return true
    }
}
