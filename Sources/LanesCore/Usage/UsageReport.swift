import Foundation

/// What a session's status line last received from Claude Code: the account's
/// 5-hour and weekly usage and when they reset (documented in
/// code.claude.com/docs/en/statusline).
public struct UsageReport: Equatable, Sendable, Codable {
    public struct Window: Equatable, Sendable, Codable {
        /// 0 to 100.
        public var usedPercent: Double
        public var resetsAt: Date?
    }

    public var fiveHour: Window?
    public var sevenDay: Window?
    public var model: String?
    public var sessionId: String?
    public var updatedAt: Date

    public static func parse(_ data: Data, modifiedAt: Date) -> UsageReport? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        func window(_ key: String) -> Window? {
            guard let limits = object["rate_limits"] as? [String: Any],
                  let w = limits[key] as? [String: Any],
                  let used = (w["used_percentage"] as? NSNumber)?.doubleValue else { return nil }
            let resets = (w["resets_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
            return Window(usedPercent: max(0, min(100, used)), resetsAt: resets)
        }
        let model = (object["model"] as? [String: Any])?["display_name"] as? String
        return UsageReport(fiveHour: window("five_hour"), sevenDay: window("seven_day"), model: model,
                           sessionId: object["session_id"] as? String, updatedAt: modifiedAt)
    }

    /// True when either window is used up.
    public var atLimit: Bool {
        (fiveHour?.usedPercent ?? 0) >= 100 || (sevenDay?.usedPercent ?? 0) >= 100
    }

    /// The newest report among several sessions of one account.
    public static func newest(_ reports: [UsageReport]) -> UsageReport? {
        reports.max { $0.updatedAt < $1.updatedAt }
    }

    /// True when it says anything about limits (a report right after a restart doesn't, until
    /// Claude Code's next request).
    public var hasLimits: Bool { fiveHour != nil || sevenDay != nil }

    /// "5-hour 62%, week 79% left", with only the windows it knows.
    public var leftInWords: String {
        let parts = [("5-hour", fiveHour), ("week", sevenDay)].compactMap { name, window in
            window.map { "\(name) \(Int(max(0, 100 - $0.usedPercent).rounded()))%" }
        }
        return parts.isEmpty ? "" : parts.joined(separator: ", ") + " left"
    }

    /// Keeps the newest figure for each window: a newer report without a window
    /// doesn't erase what an older one said.
    public func merged(withNewer newer: UsageReport) -> UsageReport {
        UsageReport(fiveHour: newer.fiveHour ?? fiveHour, sevenDay: newer.sevenDay ?? sevenDay,
                    model: newer.model ?? model, sessionId: newer.sessionId ?? sessionId,
                    updatedAt: max(updatedAt, newer.updatedAt))
    }

    /// A window whose reset time has passed no longer says anything.
    public func droppingExpired(now: Date = Date()) -> UsageReport {
        func live(_ w: Window?) -> Window? {
            guard let w else { return nil }
            if let resets = w.resetsAt, resets < now { return nil }
            return w
        }
        return UsageReport(fiveHour: live(fiveHour), sevenDay: live(sevenDay), model: model,
                           sessionId: sessionId, updatedAt: updatedAt)
    }
}
