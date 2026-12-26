import Foundation

/// What Codex calls things, in plain words.
enum CodexWords {
    static func effort(_ id: String) -> String {
        switch id {
        case "xhigh": "Extra high"
        case "none": "No thinking"
        default: id.prefix(1).uppercased() + id.dropFirst()
        }
    }

    /// Who pays: "ChatGPT Pro".
    static func plan(_ account: CodexJSON) -> String? {
        switch account.text("type") {
        case "chatgpt":
            switch account.text("planType") {
            case "free": "ChatGPT Free"
            case "go": "ChatGPT Go"
            case "plus": "ChatGPT Plus"
            case "pro": "ChatGPT Pro"
            case "prolite": "ChatGPT Pro Lite"
            case "team", "business", "self_serve_business_usage_based": "ChatGPT Business"
            case "enterprise", "enterprise_cbp_usage_based": "ChatGPT Enterprise"
            case "edu": "ChatGPT Edu"
            default: "ChatGPT"
            }
        case "apiKey": "OpenAI API key"
        case "amazonBedrock": "Amazon Bedrock"
        default: nil
        }
    }

    /// "Last 5 hours", "This week".
    static func window(minutes: Int?) -> String {
        guard let minutes, minutes > 0 else { return "Now" }
        func about(_ length: Int) -> Bool { abs(minutes - length) * 20 <= length }
        if about(7 * 1_440) { return "This week" }
        if about(30 * 1_440) || about(31 * 1_440) { return "This month" }
        if about(365 * 1_440) { return "This year" }
        if about(1_440) { return "Last 24 hours" }
        if minutes >= 2 * 1_440 { return "Last \(minutes / 1_440) days" }
        if minutes >= 60 { let hours = Int((Double(minutes) / 60).rounded()); return hours == 1 ? "Last hour" : "Last \(hours) hours" }
        return "Last \(minutes) minutes"
    }

    /// "It resets at 23:48", or with the day when that's further off than the clock says.
    static func resets(_ date: Date, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) -> String {
        let soon = date.timeIntervalSince(now) < 20 * 3_600
        let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        return "It resets \(soon ? "at" : "on") \(date.formatted(soon ? style.hour().minute() : style.weekday(.wide).day().month(.wide).hour().minute()))."
    }

    /// Why a limit was reached, from what the plan is.
    static func limit(_ kind: String?, resets date: Date?, now: Date = Date()) -> String {
        let words = switch kind {
        case "workspace_owner_credits_depleted", "workspace_member_credits_depleted": "Your workspace has used up its Codex credits."
        case "workspace_owner_usage_limit_reached", "workspace_member_usage_limit_reached": "You've reached the Codex limit your workspace set."
        default: "You've reached your Codex limit."
        }
        return words + (date.map { $0 > now ? " " + resets($0, now: now) : "" } ?? "")
    }

    /// What went wrong, and what helps.
    static func problem(_ error: CodexJSON) -> String {
        let said = unwrapped(error.text("message") ?? "")
        let info = error.fields["codexErrorInfo"]
        let kind = info as? String ?? (info as? [String: Any])?.keys.first
        let status = status(error)
        switch kind {
        case "contextWindowExceeded": return "The conversation has grown too long for this model. /compact makes room."
        case "sessionBudgetExceeded": return "This conversation has used up the budget set for it."
        case "serverOverloaded": return "OpenAI's servers are too busy just now. Try again in a moment."
        case "cyberPolicy": return "OpenAI's safety rules stopped this request."
        case "internalServerError": return "Something went wrong at OpenAI. Try again in a moment."
        case "unauthorized": return "Codex isn't signed in any more."
        default: break
        }
        // The rest mostly comes without a kind ("other"), once Codex has stopped trying.
        if let status, status >= 500 { return "OpenAI's servers didn't answer (\(status)). Try again in a moment." }
        if status == 429 { return "OpenAI is getting too many requests from you just now. Try again in a moment." }
        let away = "Codex couldn't reach OpenAI. Check the connection, then try again."
        if let match = said.wholeMatch(of: #/stream disconnected before completion(?:: (.*))?/#.dotMatchesNewlines()) {
            let why = match.1.map(String.init) ?? ""
            if why.contains("error sending request") { return away }
            // What the server itself said is worth more than that the connection ended.
            let isOurs = why.isEmpty || ["stream closed", "idle timeout", "ransport error", "error decoding", "onnection"].contains { why.contains($0) }
            return isOurs ? "Codex lost its connection to OpenAI. Check the connection, then try again." : why
        }
        if ["httpConnectionFailed", "responseStreamConnectionFailed", "responseStreamDisconnected", "responseTooManyFailedAttempts"].contains(kind) { return away }
        return said.isEmpty ? "Something went wrong, and Codex didn't say what." : said
    }

    /// What the server answered with: in its own place, or only in the words ("unexpected status 503 …", "last status: 429 …").
    private static func status(_ error: CodexJSON) -> Int? {
        if let told = (error.object("codexErrorInfo")?.fields.values.first as? [String: Any]).flatMap({ CodexJSON($0).whole("httpStatusCode") }) { return told }
        return error.text("message")?.firstMatch(of: #/^(?:unexpected status|exceeded retry limit, last status:) (\d{3})\b/#).flatMap { Int($0.1) }
    }

    /// Errors can come as the server's raw JSON, or with the address it was asked at.
    static func unwrapped(_ message: String) -> String {
        if let match = message.firstMatch(of: #/^unexpected status (\d+)[^:]*: (.*?)(?:, url: .*)?$/#.dotMatchesNewlines()) {
            return (match.1 == "401" ? "The sign-in wasn't accepted: " : "OpenAI said no (\(match.1)): ") + unwrapped(String(match.2))
        }
        guard message.hasPrefix("{"), let read = CodexJSON(line: Data(message.utf8)) else { return message }
        return read.object("error")?.text("message") ?? read.text("message") ?? read.text("detail") ?? message
    }

    /// The person has to sign in again before this can work.
    static func needsSignIn(_ error: CodexJSON) -> Bool {
        error.text("codexErrorInfo") == "unauthorized" || status(error) == 401
    }

    /// Warnings a person can do something about. The rest is Codex's own talk.
    static func isWorthSaying(_ warning: String) -> Bool {
        let dull = ["Under-development features", "Long threads and multiple compactions", "Model metadata for"]
        return !warning.isEmpty && !dull.contains { warning.contains($0) }
    }

    /// "Reconnecting... 2/5" as "Reconnecting (2 of 5)".
    static func trying(_ message: String) -> String {
        guard let match = message.firstMatch(of: #/(\d+)/(\d+)/#) else { return "Trying again" }
        return "Reconnecting (\(match.1) of \(match.2))"
    }

    /// The first heading in what it thinks aloud: "**Reading the cart**" says what it's at.
    static func heading(_ summary: String) -> String? {
        guard let match = summary.firstMatch(of: #/\*\*([^*\n]{2,120})\*\*/#) else { return nil }
        let words = match.1.trimmingCharacters(in: .whitespaces)
        return words.isEmpty ? nil : words
    }

    static func short(_ text: String, _ most: Int = 70) -> String {
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        return line.count > most ? line.prefix(most).trimmingCharacters(in: .whitespaces) + "…" : line
    }
}
