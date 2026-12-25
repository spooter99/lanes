import Foundation

/// How long Claude worked on what it was asked, without the time it spent waiting for an answer.
public struct WorkTime: Equatable, Sendable {
    private var worked: TimeInterval = 0
    private var since: Date?

    public init() {}

    /// Takes in how the program is doing now ("working", "blocked", "done"…). When the work is
    /// over, gives the time it took.
    public mutating func update(_ state: String?, at now: Date = Date()) -> TimeInterval? {
        if let since { worked += now.timeIntervalSince(since) }
        since = state == "working" ? now : nil
        guard state != "working", state != "blocked", worked > 0 else { return nil }
        defer { worked = 0 }
        return worked
    }
}
