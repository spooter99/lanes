import Foundation

/// The check before Lanes changes an account's folder, signs it out or moves it to the
/// Trash: `claude agents --json` must have answered recently, and show no session that
/// Lanes didn't start (PLAN.md §4.6). Settings files reload live in running sessions,
/// and a sign-out signs every session of the account out.
public enum SessionGuard {
    /// How old the last `claude agents` answer may be for Lanes to act on it. The status
    /// loop asks every few seconds; a failed answer clears the last one.
    public static let maxCheckAge: TimeInterval = 30

    public enum Blocker: Equatable, Sendable {
        /// `claude agents` hasn't answered recently.
        case notChecked
        /// A session Lanes didn't start is running in the account.
        case outsideSession
    }

    /// The states of a session that has finished.
    public static func isFinished(_ state: String?) -> Bool {
        ["done", "failed", "stopped"].contains(state ?? "")
    }

    /// The sessions in the list that Lanes didn't start: not one of its processes, and not
    /// one of its sessions that moved to Claude Code's background service. Kinds Lanes
    /// doesn't know count, so the guards fail safe; only rows of finished sessions with no
    /// process don't.
    public static func external(_ agents: [AgentSession], ownPids: Set<Int32>,
                                ownBackgroundIds: Set<String>) -> [AgentSession] {
        agents.filter { agent in
            if let pid = agent.pid, ownPids.contains(pid) { return false }
            if let id = agent.backgroundId, ownBackgroundIds.contains(id) { return false }
            if agent.pid == nil, isFinished(agent.state) { return false }
            return true
        }
    }

    /// The sessions in the list that have this conversation open now, finished ones aside.
    /// Resuming it in Lanes as well would make two copies, which can overwrite each other's work.
    public static func holding(conversation id: String, in agents: [AgentSession]) -> [AgentSession] {
        guard !id.isEmpty else { return [] }
        return agents.filter { $0.sessionId == id && !isFinished($0.state) }
    }

    /// Why Lanes mustn't act on the account now, or nil when it may.
    public static func blocker(checkedAt: Date?, external: [AgentSession], now: Date = Date()) -> Blocker? {
        guard let checkedAt, abs(now.timeIntervalSince(checkedAt)) <= maxCheckAge else { return .notChecked }
        return external.isEmpty ? nil : .outsideSession
    }
}
