import Foundation

/// What `claude auth status --json` reports for an account.
///
/// Documented fields: `authMethod`, `configDirectory`, `loginExpiresAt`.
/// `email`, `orgName` and `subscriptionType` appear when signed in to claude.ai
/// but aren't documented, so they're optional and only used for display
/// (PLAN.md §4.9).
public struct AuthStatus: Equatable, Sendable {
    public var loggedIn: Bool
    /// One of none, claude.ai, oauth_token, api_key, api_key_helper, third_party.
    public var authMethod: String
    public var apiProvider: String?
    public var email: String?
    public var orgName: String?
    public var subscriptionType: String?
    public var loginExpiresAt: Date?
    public var configDirectory: String?
    /// The plan as Claude Code names it for people ("Ultra"), from `auth status --text`.
    /// The JSON's `subscriptionType` can be an older internal name ("max").
    public var planLabel: String?

    public init(loggedIn: Bool, authMethod: String, apiProvider: String? = nil, email: String? = nil,
                orgName: String? = nil, subscriptionType: String? = nil, loginExpiresAt: Date? = nil,
                configDirectory: String? = nil) {
        self.loggedIn = loggedIn
        self.authMethod = authMethod
        self.apiProvider = apiProvider
        self.email = email
        self.orgName = orgName
        self.subscriptionType = subscriptionType
        self.loginExpiresAt = loginExpiresAt
        self.configDirectory = configDirectory
    }

    public enum ParseError: Error { case notJSON }

    public static func parse(_ data: Data) throws -> AuthStatus {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            // The command may print a line before the JSON; try the last {...} block.
            if let text = String(data: data, encoding: .utf8), let start = text.firstIndex(of: "{"),
               let end = text.lastIndex(of: "}"), start < end,
               let inner = text[start...end].data(using: .utf8),
               let object = try? JSONSerialization.jsonObject(with: inner) as? [String: Any] {
                return from(object)
            }
            throw ParseError.notJSON
        }
        return from(object)
    }

    private static func from(_ o: [String: Any]) -> AuthStatus {
        func string(_ key: String) -> String? {
            (o[key] as? String).flatMap { $0.isEmpty ? nil : $0 }
        }
        var expires: Date?
        if let raw = string("loginExpiresAt") {
            let f = ISO8601DateFormatter()
            f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            expires = f.date(from: raw) ?? ISO8601DateFormatter().date(from: raw)
        }
        let method = string("authMethod") ?? "none"
        let loggedIn = (o["loggedIn"] as? Bool) ?? (method != "none")
        return AuthStatus(loggedIn: loggedIn, authMethod: method, apiProvider: string("apiProvider"),
                          email: string("email"), orgName: string("orgName"),
                          subscriptionType: string("subscriptionType"), loginExpiresAt: expires,
                          configDirectory: string("configDirectory"))
    }

    /// Signed in with a claude.ai subscription: the only kind that has Remote Control.
    public var isClaudeAISignIn: Bool { loggedIn && authMethod == "claude.ai" }

    /// Reads "Login method: Claude Ultra account" from `claude auth status --text`.
    public static func planLabel(fromText text: String) -> String? {
        for line in text.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.lowercased().hasPrefix("login method:") else { continue }
            var value = trimmed.dropFirst("login method:".count).trimmingCharacters(in: .whitespaces)
            guard value.hasPrefix("Claude ") else { return nil }
            value = String(value.dropFirst("Claude ".count))
            if value.hasSuffix(" account") { value = String(value.dropLast(" account".count)) }
            let words = value.split(separator: " ")
            guard (1...3).contains(words.count), value.count <= 30 else { return nil }
            return value
        }
        return nil
    }

    /// "Ultra", "Max", "Pro", "Team"…, for display.
    public var planName: String? {
        if let planLabel, !planLabel.isEmpty { return planLabel }
        guard let raw = subscriptionType?.lowercased() else { return nil }
        switch raw {
        case "max": return "Max"
        case "pro": return "Pro"
        case "ultra": return "Ultra"
        case "team": return "Team"
        case "enterprise": return "Enterprise"
        case "free": return "Free"
        default: return raw.prefix(1).uppercased() + raw.dropFirst()
        }
    }

    /// A warning in plain words when the sign-in won't support Remote Control, or nil.
    public var signInWarning: String? {
        guard loggedIn else { return nil }
        switch authMethod {
        case "claude.ai": return nil
        case "api_key":
            return "This account is using an API key, not a claude.ai sign-in. Remote Control won't work, and use is billed per request."
        case "api_key_helper":
            return "This account's settings use an apiKeyHelper, so Claude Code uses a key, not the claude.ai sign-in. Remote Control won't work."
        case "oauth_token":
            return "This account is using a long-lived token (CLAUDE_CODE_OAUTH_TOKEN), which can't use Remote Control."
        case "third_party":
            return "This account goes through a cloud provider (Bedrock, Vertex or Foundry). Remote Control won't work."
        default:
            return "This account is signed in a way Lanes doesn't recognise (\(authMethod)). Remote Control may not work."
        }
    }

    /// True when the sign-in expires within `days`.
    public func expiresSoon(within days: Double = 3, now: Date = Date()) -> Bool {
        guard let loginExpiresAt else { return false }
        return loginExpiresAt.timeIntervalSince(now) < days * 86_400
    }
}
