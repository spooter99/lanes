import Foundation

/// Which environment variables reach an account's Claude Code (PLAN.md §4.2).
///
/// Lanes gives every session a fresh start:
/// 1. a short list it always passes from its own environment;
/// 2. what the person's shell start-up files set, read in a fresh shell;
/// 3. minus the variables below, unless the person lets one through for an account;
/// 4. plus the account's own folder, browser and Lanes' helpers.
public enum EnvironmentPolicy {
    /// Passed from Lanes' own environment when present. `USER` matters: without it
    /// Claude Code can't find a sign-in in the Keychain (checked on Claude Code 2.1.318).
    public static let alwaysPassed: [String] = [
        "HOME", "USER", "LOGNAME", "SHELL", "TMPDIR", "SSH_AUTH_SOCK", "__CF_USER_TEXT_ENCODING",
    ]

    /// Variables Claude Code uses only to choose a model. They don't change the
    /// account or the server, so they pass.
    public static let modelChoices: Set<String> = [
        "ANTHROPIC_MODEL", "ANTHROPIC_DEFAULT_OPUS_MODEL", "ANTHROPIC_DEFAULT_SONNET_MODEL",
        "ANTHROPIC_DEFAULT_HAIKU_MODEL", "ANTHROPIC_DEFAULT_FABLE_MODEL", "ANTHROPIC_SMALL_FAST_MODEL",
    ]

    /// Shell bookkeeping that never makes sense to copy into another process.
    static let silentlyDropped: Set<String> = ["PWD", "OLDPWD", "SHLVL", "_", "PS1", "PS2", "PS4", "PROMPT"]

    /// Why a variable is left out of a session, or nil if it passes.
    /// The reasons are shown to the person on the account's page.
    public static func reasonLeftOut(_ name: String) -> String? {
        if modelChoices.contains(name) { return nil }
        switch name {
        case "BROWSER":
            return "Lanes sets its own, so links open in this account's browser"
        case "CLAUDE_CONFIG_DIR":
            return "Lanes sets each account's own folder"
        case "DISABLE_GROWTHBOOK":
            return "Turns Remote Control off"
        default:
            break
        }
        if name.hasPrefix("ANTHROPIC_") {
            return "Could make Claude Code use a different sign-in or server"
        }
        if name == "CLAUDECODE" || name.hasPrefix("CLAUDE_") {
            return "A Claude Code setting from outside this account"
        }
        if name.hasPrefix("LANES_") {
            return "Lanes sets its own"
        }
        return nil
    }

    /// Variables that, if an account's settings file sets them in its `env` block,
    /// change how the account signs in. Lanes warns about them (it can't remove them:
    /// Claude Code applies settings itself).
    public static func isSignInVariable(_ name: String) -> Bool {
        switch name {
        case "ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "ANTHROPIC_BASE_URL", "CLAUDE_CODE_OAUTH_TOKEN",
             "CLAUDE_CODE_OAUTH_REFRESH_TOKEN", "CLAUDE_CODE_USE_BEDROCK", "CLAUDE_CODE_USE_VERTEX",
             "CLAUDE_CODE_USE_FOUNDRY", "CLAUDE_CODE_USE_MANTLE", "CLAUDE_CODE_USE_ANTHROPIC_AWS",
             "ANTHROPIC_PROFILE", "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC", "DISABLE_GROWTHBOOK":
            return true
        default:
            return false
        }
    }

    /// Settings keys that change how an account signs in. Settings sharing never copies
    /// them from the main folder, and Lanes warns if an account's own settings have them.
    public static let signInSettingsKeys: Set<String> = [
        "apiKeyHelper", "awsAuthRefresh", "awsCredentialExport", "gcpAuthRefresh",
        "forceLoginMethod", "forceLoginOrgUUID",
    ]
}
