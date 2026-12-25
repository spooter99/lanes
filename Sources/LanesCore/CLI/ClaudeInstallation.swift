import Foundation

/// A Claude Code version such as 2.1.318.
public struct ClaudeVersion: Comparable, Sendable, CustomStringConvertible, Hashable {
    public let major: Int
    public let minor: Int
    public let patch: Int

    public init(_ major: Int, _ minor: Int, _ patch: Int) {
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    /// Parses `claude --version` output, e.g. "2.1.318 (Claude Code)".
    public init?(parsing text: String) {
        let token = text.split(whereSeparator: { $0 == " " || $0 == "\n" }).first { $0.contains(".") } ?? ""
        let parts = token.split(separator: ".").map { Int($0.prefix { $0.isNumber }) }
        guard parts.count >= 3, let a = parts[0], let b = parts[1], let c = parts[2] else { return nil }
        self.init(a, b, c)
    }

    public static func < (l: ClaudeVersion, r: ClaudeVersion) -> Bool {
        (l.major, l.minor, l.patch) < (r.major, r.minor, r.patch)
    }

    public var description: String { "\(major).\(minor).\(patch)" }

    /// The oldest Claude Code Lanes works with: `claude auth status --json` with
    /// `loginExpiresAt`, `claude agents --json` with interactive sessions, and a
    /// Keychain entry per config folder are all there from this version on.
    public static let minimumSupported = ClaudeVersion(2, 1, 280)
}

public struct ClaudeInstallation: Sendable, Equatable {
    public let path: String
    public let version: ClaudeVersion
    public var isSupported: Bool { version >= ClaudeVersion.minimumSupported }
}

public enum ClaudeLookup: Sendable, Equatable {
    case found(ClaudeInstallation)
    case tooOld(ClaudeInstallation)
    case notFound(searched: [String])
}

/// Finds the official Claude Code CLI (PLAN.md §4.8).
public enum ClaudeLocator {
    /// Anthropic's documented install command (code.claude.com/docs/en/setup).
    public static let installCommand = "curl -fsSL https://claude.ai/install.sh | bash"
    public static let homebrewCommand = "brew install --cask claude-code"
    public static let updateCommand = "claude update"

    /// Where to look, in order.
    public static func candidates(home: URL, override: String?, shellPath: String?) -> [String] {
        var list: [String] = []
        if let override, !override.isEmpty { list.append((override as NSString).expandingTildeInPath) }
        list.append(home.appendingPathComponent(".local/bin/claude").path)
        if let shellPath {
            for dir in shellPath.split(separator: ":") where !dir.isEmpty {
                list.append(URL(fileURLWithPath: String(dir)).appendingPathComponent("claude").path)
            }
        }
        list += ["/opt/homebrew/bin/claude", "/usr/local/bin/claude",
                 home.appendingPathComponent(".claude/local/claude").path,
                 home.appendingPathComponent(".npm-global/bin/claude").path]
        var seen = Set<String>()
        return list.filter { seen.insert($0).inserted }
    }

    /// Tries each candidate until one runs and reports a version.
    public static func locate(home: URL, override: String?, shellPath: String?,
                              environment: [String: String]) async -> ClaudeLookup {
        let fm = FileManager.default
        let paths = candidates(home: home, override: override, shellPath: shellPath)
        var oldest: ClaudeInstallation?
        for path in paths where fm.isExecutableFile(atPath: path) {
            guard case .success(let out) = await ProcessRunner.run(path, ["--version"], environment: environment, timeout: 20),
                  out.exitCode == 0, let version = ClaudeVersion(parsing: out.stdoutText) else { continue }
            let install = ClaudeInstallation(path: path, version: version)
            if install.isSupported { return .found(install) }
            if oldest == nil { oldest = install }
        }
        if let oldest { return .tooOld(oldest) }
        return .notFound(searched: paths)
    }
}
