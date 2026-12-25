import Foundation

/// One entry of `claude agents --json`, Claude Code's documented way to read
/// session state from outside (code.claude.com/docs/en/agent-view).
public struct AgentSession: Equatable, Sendable, Identifiable {
    public enum Kind: String, Sendable { case interactive, background, other }

    /// The process id while it runs.
    public var pid: Int32?
    public var cwd: String
    public var kind: Kind
    public var startedAt: Date?
    /// The conversation id, usable with `claude --resume`.
    public var sessionId: String?
    public var name: String?
    /// busy, waiting or idle, while the process is alive.
    public var status: String?
    /// What it waits for, when status is "waiting" (e.g. "permission prompt").
    public var waitingFor: String?
    /// Background sessions only: the short id for attach, logs and stop.
    public var backgroundId: String?
    /// Background sessions only: working, blocked, done, failed or stopped.
    public var state: String?

    public var id: String {
        if let pid { return "pid-\(pid)" }
        if let backgroundId { return "bg-\(backgroundId)" }
        return "cwd-\(cwd)-\(startedAt?.timeIntervalSince1970 ?? 0)"
    }

    public init(pid: Int32? = nil, cwd: String, kind: Kind, startedAt: Date? = nil, sessionId: String? = nil,
                name: String? = nil, status: String? = nil, waitingFor: String? = nil,
                backgroundId: String? = nil, state: String? = nil) {
        self.pid = pid
        self.cwd = cwd
        self.kind = kind
        self.startedAt = startedAt
        self.sessionId = sessionId
        self.name = name
        self.status = status
        self.waitingFor = waitingFor
        self.backgroundId = backgroundId
        self.state = state
    }

    public enum ParseError: Error { case notJSONArray }

    /// Parses the JSON array. Unknown fields are ignored; unknown kinds become `.other`.
    public static func parseList(_ data: Data) throws -> [AgentSession] {
        guard let array = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            if let text = String(data: data, encoding: .utf8), let start = text.firstIndex(of: "["),
               let end = text.lastIndex(of: "]"), start < end,
               let inner = text[start...end].data(using: .utf8),
               let array = try? JSONSerialization.jsonObject(with: inner) as? [[String: Any]] {
                return array.map(from)
            }
            throw ParseError.notJSONArray
        }
        return array.map(from)
    }

    private static func from(_ o: [String: Any]) -> AgentSession {
        func string(_ key: String) -> String? { (o[key] as? String).flatMap { $0.isEmpty ? nil : $0 } }
        var pid: Int32?
        if let n = o["pid"] as? NSNumber { pid = n.int32Value }
        var started: Date?
        if let n = o["startedAt"] as? NSNumber { started = Date(timeIntervalSince1970: n.doubleValue / 1000) }
        let kind = Kind(rawValue: string("kind") ?? "") ?? .other
        return AgentSession(pid: pid, cwd: string("cwd") ?? "", kind: kind, startedAt: started,
                            sessionId: string("sessionId"), name: string("name"), status: string("status"),
                            waitingFor: string("waitingFor"), backgroundId: string("id"), state: string("state"))
    }

    /// True while Claude Code is waiting for the person.
    public var needsAttention: Bool {
        status == "waiting" || state == "blocked"
    }
}
