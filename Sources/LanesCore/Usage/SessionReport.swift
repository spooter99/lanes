import Foundation

/// What Claude Code tells a session's status line about the session itself: the model, how full its
/// context is, the lines it changed, its pull request, its worktree and its version. All documented
/// (code.claude.com/docs/en/statusline). `UsageReport` reads the account's limits from the same file.
public struct SessionReport: Equatable, Sendable {
    public struct PullRequest: Equatable, Sendable {
        public var number: Int
        public var url: URL?
        /// approved, pending, changes_requested or draft.
        public var review: String?
        /// GitLab's kind of pull request, a merge request.
        public var isMergeRequest = false

        public init(number: Int, url: URL? = nil, review: String? = nil, isMergeRequest: Bool = false) {
            self.number = number
            self.url = url
            self.review = review
            self.isMergeRequest = isMergeRequest
        }

        /// "#128", or "!12" on GitLab.
        public var label: String { (isMergeRequest ? "!" : "#") + String(number) }
        public var noun: String { isMergeRequest ? "Merge request" : "Pull request" }

        /// The review in words, or nil when there's nothing to say.
        public var reviewLabel: String? {
            switch review {
            case "approved": return "Approved"
            case "pending": return "Waiting for review"
            case "changes_requested": return "Changes requested"
            case "draft": return "Draft"
            default: return nil
            }
        }
    }

    public var model: String?
    public var effort: String?
    /// 0 to 100: how much of the conversation's context is used.
    public var contextUsed: Double?
    public var linesAdded: Int
    public var linesRemoved: Int
    public var pullRequest: PullRequest?
    /// The git worktree the session works in, when it isn't the main checkout.
    public var worktree: String?
    /// The branch that copy is on, and where it is, when Claude Code made it for the session.
    public var worktreeBranch: String?
    public var worktreePath: String?
    /// "owner/name" of the repository's `origin`, and its host.
    public var repository: String?
    public var repositoryHost: String?
    /// The Claude Code version that wrote the report: the one the session runs.
    public var version: ClaudeVersion?

    public static func parse(_ data: Data) -> SessionReport? {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        func object(_ key: String, in parent: [String: Any]) -> [String: Any] { parent[key] as? [String: Any] ?? [:] }
        func text(_ value: Any?) -> String? {
            (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty.map { String($0.prefix(120)) }
        }
        func number(_ value: Any?) -> Double? { (value as? NSNumber)?.doubleValue }
        let cost = object("cost", in: o), workspace = object("workspace", in: o), repo = object("repo", in: workspace)
        var pull: PullRequest?
        let pr = object("pr", in: o)
        if let n = number(pr["number"]), n > 0, n < 1e9 {
            // Only a web address: a click opens it in the account's browser.
            let url = (pr["url"] as? String).flatMap(URL.init(string:)).flatMap { ["https", "http"].contains($0.scheme) ? $0 : nil }
            pull = PullRequest(number: Int(n), url: url, review: text(pr["review_state"]), isMergeRequest: text(pr["kind"]) == "mr")
        }
        var repository: String?
        if let owner = text(repo["owner"]), let name = text(repo["name"]) { repository = "\(owner)/\(name)" }
        return SessionReport(
            model: text(object("model", in: o)["display_name"]), effort: text(object("effort", in: o)["level"]),
            contextUsed: number(object("context_window", in: o)["used_percentage"]).map { max(0, min(100, $0)) },
            linesAdded: max(0, Int(number(cost["total_lines_added"]) ?? 0)),
            linesRemoved: max(0, Int(number(cost["total_lines_removed"]) ?? 0)),
            pullRequest: pull,
            worktree: text(object("worktree", in: o)["name"]) ?? text(workspace["git_worktree"]),
            worktreeBranch: text(object("worktree", in: o)["branch"]),
            worktreePath: (object("worktree", in: o)["path"] as? String).flatMap { $0.hasPrefix("/") ? $0 : nil },
            repository: repository, repositoryHost: text(repo["host"]),
            version: text(o["version"]).flatMap(ClaudeVersion.init(parsing:)))
    }

    /// The repository's page, for "Open on GitHub".
    public var repositoryURL: URL? {
        guard let repository, let host = repositoryHost,
              host.range(of: #"^[A-Za-z0-9.-]+$"#, options: .regularExpression) != nil,
              let path = repository.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
        return URL(string: "https://\(host)/\(path)")
    }
}

extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
