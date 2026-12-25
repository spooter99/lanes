import Foundation

/// How a pull request's checks stand, from GitHub's own `gh` when it's on this Mac.
public struct PullRequestChecks: Equatable, Sendable {
    public struct Check: Equatable, Sendable, Identifiable {
        public enum State: String, Equatable, Sendable { case failed, running, passed, skipped }
        public var name: String
        /// The workflow it's part of, when GitHub says.
        public var workflow: String?
        public var state: State
        public var link: URL?
        public var id: String { (workflow ?? "") + "/" + name + (link?.absoluteString ?? "") }
    }

    /// Failed ones first, then those still running.
    public var checks: [Check]

    public init(checks: [Check]) { self.checks = checks }

    /// The documented fields of `gh pr checks --json`.
    public static func arguments(_ url: URL) -> [String] { ["pr", "checks", url.absoluteString, "--json", "name,bucket,link,workflow"] }

    /// Why there's nothing to show.
    public enum Trouble: Error, Equatable { case signedOut, noChecks, other(String) }

    public static func read(stdout: Data, stderr: String, exitCode: Int32) -> Result<PullRequestChecks, Trouble> {
        if let list = try? JSONSerialization.jsonObject(with: stdout) as? [[String: Any]] {
            let checks = list.compactMap { one -> Check? in
                guard let name = one["name"] as? String, !name.isEmpty else { return nil }
                let state: Check.State = switch one["bucket"] as? String {
                case "pass": .passed
                case "fail", "cancel": .failed
                case "skipping": .skipped
                default: .running
                }
                let link = (one["link"] as? String).flatMap(URL.init(string:)).flatMap { ["https", "http"].contains($0.scheme) ? $0 : nil }
                return Check(name: name, workflow: (one["workflow"] as? String)?.nonEmpty, state: state, link: link)
            }
            let order: [Check.State] = [.failed, .running, .passed, .skipped]
            guard !checks.isEmpty else { return .failure(.noChecks) }
            return .success(PullRequestChecks(checks: order.flatMap { state in checks.filter { $0.state == state } }))
        }
        // `gh` has an exit code of its own for this (`gh help exit-codes`).
        if exitCode == 4 || stderr.contains("gh auth login") { return .failure(.signedOut) }
        if stderr.contains("no checks reported") { return .failure(.noChecks) }
        return .failure(.other(stderr.split(whereSeparator: \.isNewline).first.map { String($0.prefix(160)) } ?? "It gave no answer."))
    }

    public var failed: [Check] { checks.filter { $0.state == .failed } }
    public var isRunning: Bool { checks.contains { $0.state == .running } }

    /// "2 of 12 checks failed", "3 checks still running", "All 12 checks passed".
    public var summary: String {
        let counted = checks.filter { $0.state != .skipped }.count, failed = failed.count, running = checks.filter { $0.state == .running }.count
        func say(_ n: Int) -> String { n == 1 ? "1 check" : "\(n) checks" }
        if failed > 0 {
            let text = counted == 1 ? "The check failed" : failed == counted ? "All \(say(counted)) failed" : "\(failed) of \(say(counted)) failed"
            return running > 0 ? text + ", \(running) still running" : text
        }
        if running > 0 { return "\(say(running)) still running" }
        return counted == 0 ? "Every check was skipped" : counted == 1 ? "The check passed" : "All \(say(counted)) passed"
    }

    /// A message that asks Claude to look into the failed ones.
    public func askToFix(_ pull: SessionReport.PullRequest) -> String {
        let list = failed.map { check in "- " + [check.workflow, check.name].compactMap { $0 }.joined(separator: " / ") + (check.link.map { ": \($0.absoluteString)" } ?? "") }
        return (["These checks fail on pull request \(pull.label)\(pull.url.map { " (\($0.absoluteString))" } ?? ""):"] + list
            + ["", "Find out why, fix it, and check that they pass."]).joined(separator: "\n")
    }
}
