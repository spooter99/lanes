import Foundation

/// Builds the environment every Claude Code process for an account starts with.
public struct LaunchEnvironment: Sendable, Equatable {
    public var variables: [String: String]
    /// Variables from the person's shell that were left out, with the reason.
    public var leftOut: [LeftOutVariable]

    public struct LeftOutVariable: Sendable, Equatable, Hashable {
        public let name: String
        public let reason: String
    }

    /// The `KEY=value` list `posix_spawn` wants, sorted for stable tests and logs.
    public var envp: [String] { variables.keys.sorted().map { "\($0)=\(variables[$0]!)" } }

    public struct Inputs: Sendable {
        /// Lanes' own environment. Only `EnvironmentPolicy.alwaysPassed` is taken from it.
        public var lanesEnvironment: [String: String]
        /// What the person's shell start-up files set, if it could be read.
        public var shellEnvironment: [String: String]?
        public var home: URL
        public var userName: String
        public var folder: ConfigFolder
        public var browser: BrowserChoice
        /// The `lanes-open-url` script, set as `BROWSER`.
        public var browserScript: String?
        /// The `claude` executable; its folder is added to `PATH` if missing.
        public var claudeExecutable: String?
        /// Variables the person chose to let through for this account.
        public var allowed: Set<String>
        /// e.g. "en_US", used for `LANG` when the shell doesn't set one.
        public var localeIdentifier: String
        public var appVersion: String
        /// Lanes' own per-session variables (status line, etc.).
        public var extra: [String: String]

        public init(lanesEnvironment: [String: String], shellEnvironment: [String: String]?, home: URL,
                    userName: String, folder: ConfigFolder, browser: BrowserChoice, browserScript: String?,
                    claudeExecutable: String?, allowed: Set<String> = [], localeIdentifier: String = "en_US",
                    appVersion: String = "1", extra: [String: String] = [:]) {
            self.lanesEnvironment = lanesEnvironment
            self.shellEnvironment = shellEnvironment
            self.home = home
            self.userName = userName
            self.folder = folder
            self.browser = browser
            self.browserScript = browserScript
            self.claudeExecutable = claudeExecutable
            self.allowed = allowed
            self.localeIdentifier = localeIdentifier
            self.appVersion = appVersion
            self.extra = extra
        }
    }

    /// Used when the shell couldn't be read.
    public static func fallbackPath(home: URL) -> String {
        ["/opt/homebrew/bin", "/opt/homebrew/sbin", "/usr/local/bin", home.appendingPathComponent(".local/bin").path,
         "/usr/bin", "/bin", "/usr/sbin", "/sbin"].joined(separator: ":")
    }

    public static func build(_ input: Inputs) -> LaunchEnvironment {
        var vars: [String: String] = [:]
        var leftOut: [LeftOutVariable] = []

        // 1. The short list from Lanes' own environment.
        for name in EnvironmentPolicy.alwaysPassed {
            if let value = input.lanesEnvironment[name], !value.isEmpty { vars[name] = value }
        }
        vars["HOME"] = input.home.path
        if vars["USER"] == nil { vars["USER"] = input.userName }
        if vars["LOGNAME"] == nil { vars["LOGNAME"] = vars["USER"] }

        // 2. What the shell's start-up files set, minus 3. what's left out. The shell wins over
        // Lanes' own values (e.g. an SSH agent set in .zshrc), except for who and where the person is.
        if let shell = input.shellEnvironment {
            for (name, value) in shell {
                if EnvironmentPolicy.silentlyDropped.contains(name) { continue }
                if ["HOME", "USER", "LOGNAME"].contains(name) { continue }
                if let reason = EnvironmentPolicy.reasonLeftOut(name), !input.allowed.contains(name) {
                    leftOut.append(LeftOutVariable(name: name, reason: reason))
                    continue
                }
                // Lanes decides these for its own terminal.
                if ["TERM", "COLORTERM", "TERM_PROGRAM", "TERM_PROGRAM_VERSION", "TERM_SESSION_ID"].contains(name) { continue }
                vars[name] = value
            }
        }

        // PATH: the shell's, or a sensible one; plus Claude Code's own folder.
        var path = vars["PATH"].flatMap { $0.isEmpty ? nil : $0 } ?? fallbackPath(home: input.home)
        if let claude = input.claudeExecutable {
            let dir = (claude as NSString).deletingLastPathComponent
            if !dir.isEmpty && !path.split(separator: ":").contains(Substring(dir)) {
                path += ":" + dir
            }
        }
        vars["PATH"] = path

        if vars["LANG"] == nil {
            vars["LANG"] = input.localeIdentifier.replacingOccurrences(of: "-", with: "_") + ".UTF-8"
        }

        // 4. Lanes' own terminal, folder and browser.
        vars["TERM"] = "xterm-256color"
        vars["COLORTERM"] = "truecolor"
        vars["TERM_PROGRAM"] = "Lanes"
        vars["TERM_PROGRAM_VERSION"] = input.appVersion
        if let dir = input.folder.environmentValue {
            vars["CLAUDE_CONFIG_DIR"] = dir
        } else {
            vars.removeValue(forKey: "CLAUDE_CONFIG_DIR")
        }
        if let script = input.browserScript {
            vars["BROWSER"] = script
            if let id = input.browser.bundleIdentifier { vars["LANES_BROWSER_BUNDLE_ID"] = id }
            if let profile = input.browser.profileDirectory { vars["LANES_BROWSER_PROFILE"] = profile }
        }
        for (name, value) in input.extra { vars[name] = value }

        leftOut.sort { $0.name < $1.name }
        return LaunchEnvironment(variables: vars, leftOut: leftOut)
    }
}
