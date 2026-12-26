import Foundation

/// A plan's limit that's nearly used, or used up, as a conversation says it once.
public struct LimitNotice: Equatable, Sendable {
    /// "weekly limit", "5-hour limit"; another agent's as its program says it: "This week".
    public let name: String
    public let usedPercent: Double
    public let resetsAt: Date?
    /// Said from this much on.
    public static let near = 80.0

    public var isReached: Bool { usedPercent >= 99.5 }

    /// The one that's nearest its end, when that's near enough. One that has started over since says nothing.
    public init?(_ usage: UsageReport?, now: Date = Date()) {
        guard let usage = usage?.droppingExpired(now: now) else { return nil }
        self.init([("5-hour limit", usage.fiveHour), ("weekly limit", usage.sevenDay)].compactMap { name, window in window.map { (name, $0.usedPercent, $0.resetsAt) } })
    }

    public init?(_ limits: [MakerLimit], now: Date = Date()) {
        self.init(limits.filter { $0.resetsAt.map { $0 > now } ?? true }.map { ($0.name, $0.usedPercent, $0.resetsAt) })
    }

    private init?(_ all: [(name: String, used: Double, resets: Date?)]) {
        // Of two that are used up, the one that keeps things waiting longer.
        guard let most = all.max(by: { (min(99.5, $0.used), $0.resets ?? .distantPast) < (min(99.5, $1.used), $1.resets ?? .distantPast) }), most.used >= Self.near else { return nil }
        (name, usedPercent, resetsAt) = (most.name, most.used, most.resets)
    }

    /// What closing the notice closes: this limit until it starts over, and only until it's used up. Its
    /// start can be told a few seconds apart, so it counts by the hour.
    public func key(_ whose: String) -> String {
        [whose, name, resetsAt.map { String(Int(($0.timeIntervalSince1970 / 3600).rounded())) } ?? "", isReached ? "reached" : "near"].joined(separator: "|")
    }
}
