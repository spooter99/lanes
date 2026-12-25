import Foundation

/// Reads what the person's shell start-up files set (`PATH`, nvm, Homebrew,
/// proxies), the way a new Terminal window would see it.
///
/// The shell runs as a login, interactive shell (`-l -i`), with a clean
/// environment (`env -i` plus the basics), so nothing leaks in from wherever
/// Lanes itself was started. Its output is cut out between two markers, so
/// anything the start-up files print is ignored. Same approach VS Code uses.
public enum ShellEnvironment {
    static let beginMarker = "__LANES_ENV_BEGIN__"
    static let endMarker = "__LANES_ENV_END__"

    /// The base the shell starts from.
    public static func baseEnvironment(from lanesEnvironment: [String: String], home: URL, userName: String,
                                       shell: String, localeIdentifier: String) -> [String: String] {
        var base: [String: String] = [:]
        for name in EnvironmentPolicy.alwaysPassed {
            if let value = lanesEnvironment[name], !value.isEmpty { base[name] = value }
        }
        base["HOME"] = home.path
        base["USER"] = base["USER"] ?? userName
        base["LOGNAME"] = base["LOGNAME"] ?? userName
        base["SHELL"] = shell
        base["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"
        base["TERM"] = "xterm-256color"
        base["LANG"] = localeIdentifier.replacingOccurrences(of: "-", with: "_") + ".UTF-8"
        return base
    }

    /// Runs the shell and returns what it exports, or nil if that failed.
    public static func capture(shell: String, base: [String: String], timeout: TimeInterval = 10) async -> [String: String]? {
        let script = "printf '%s' '\(beginMarker)'; /usr/bin/env -0; printf '%s' '\(endMarker)'"
        let shellName = (shell as NSString).lastPathComponent
        // tcsh/csh don't take -l with other flags; give them a non-login shell.
        let flagSets: [[String]] = ["csh", "tcsh"].contains(shellName) ? [["-i", "-c"]] : [["-l", "-i", "-c"], ["-l", "-c"]]
        for flags in flagSets {
            let result = await ProcessRunner.run(shell, flags + [script], environment: base, timeout: timeout)
            if case .success(let output) = result, let env = parse(output.stdout) {
                return env
            }
        }
        return nil
    }

    /// Extracts the NUL-separated `KEY=value` pairs between the markers.
    public static func parse(_ data: Data) -> [String: String]? {
        guard let begin = data.range(of: Data(beginMarker.utf8)),
              let end = data.range(of: Data(endMarker.utf8), options: .backwards, in: begin.upperBound..<data.endIndex)
        else { return nil }
        let body = data[begin.upperBound..<end.lowerBound]
        var env: [String: String] = [:]
        for entry in body.split(separator: 0) {
            guard let text = String(data: Data(entry), encoding: .utf8),
                  let eq = text.firstIndex(of: "="), eq != text.startIndex else { continue }
            env[String(text[..<eq])] = String(text[text.index(after: eq)...])
        }
        return env.isEmpty ? nil : env
    }
}
