import Foundation

/// What "Report a Problem" gathers: versions, settings and Lanes' own recent log, with anything
/// that says who or where taken out. The person sees all of it before it goes anywhere.
public enum ProblemReport {
    public static func scrub(_ text: String, home: URL) -> String {
        var out = text
        for path in Set([home.standardizedFileURL.path, ProjectKey.realPath(home).path]) where path.count > 1 { out = out.replacingOccurrences(of: path, with: "~") }
        let rules = [(#"[A-Za-z0-9._%+'-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+"#, "<email>"),
                     (#"/Users/[^/\s"']+"#, "/Users/<name>"),
                     (#"\b(sk|xai|gsk|ghp|gho|ghs|glpat|github_pat|xox[abp])[-_][A-Za-z0-9_-]{8,}"#, "<key>"),
                     (#"\b(AIza|AKIA|ya29\.)[A-Za-z0-9_-]{12,}|\beyJ[A-Za-z0-9_-]{10,}(\.[A-Za-z0-9_-]+)*|(?<=[Bb]earer )\S+"#, "<key>"),
                     (#"session_[A-Za-z0-9]{8,}"#, "<session>"),
                     // A message on screen names the conversation it's about.
                     (#"“[^”\n]+”"#, "“<name>”"),
                     // A folder under the home one says what the person works on.
                     (#"~/(?!Library|\.claude|\.local)[^\s"',)]+"#, "~/<folder>")]
        for (pattern, replacement) in rules { out = out.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression) }
        return out
    }

    public static func text(lanes: String, claude: String, macOS: String, chip: String, facts: [(String, String)], log: [String], home: URL) -> String {
        var lines = ["Lanes \(lanes), Claude Code \(claude), macOS \(macOS), \(chip)", ""]
        lines += facts.map { "\($0.0): \($0.1)" }
        if !log.isEmpty { lines += ["", "Recent log:"] + log.suffix(60) }
        return scrub(lines.joined(separator: "\n"), home: home)
    }

    /// A new issue with this in it. Long reports are cut to what an address can hold; the whole
    /// text is on the clipboard.
    public static func issueURL(repository: String, body: String) -> URL? {
        var parts = URLComponents(string: "https://github.com/\(repository)/issues/new")
        let intro = "**What happened**\n\n\n**Details**\n```\n"
        parts?.queryItems = [URLQueryItem(name: "body", value: intro + String(body.prefix(4_500)) + "\n```")]
        return parts?.url
    }
}
