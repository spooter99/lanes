import Foundation

/// A session Lanes starts by itself: a message, in a folder, for one account, on some days at a time.
public struct Schedule: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    /// A Claude account, or another maker's lane (`Maker.lane`).
    public var accountId: UUID
    public var folder: String
    public var message: String
    /// 1 (Sunday) to 7 (Saturday), as `Calendar` counts.
    public var days: Set<Int>
    public var hour: Int
    public var minute: Int
    public var ownCopy: Bool
    public var isOn: Bool
    public var lastRun: Date?
    public var createdAt: Date
    /// It starts a chat in this project, with the project's usual agent.
    public var project: UUID?

    public init(id: UUID = UUID(), accountId: UUID, folder: String, message: String, days: Set<Int> = [2, 3, 4, 5, 6], hour: Int = 9, minute: Int = 0,
                ownCopy: Bool = false, isOn: Bool = true, lastRun: Date? = nil, createdAt: Date = Date(), project: UUID? = nil) {
        self.id = id
        self.accountId = accountId
        self.folder = folder
        self.message = message
        self.days = days
        self.hour = hour
        self.minute = minute
        self.ownCopy = ownCopy
        self.isOn = isOn
        self.lastRun = lastRun
        self.createdAt = createdAt
        self.project = project
    }

    /// Whose agent does it.
    public var maker: Maker { Maker(lane: accountId) ?? .claude }

    /// A time missed by more than this (the Mac slept, Lanes was closed) waits for the next day.
    public static let grace: TimeInterval = 2 * 3600

    public func next(after date: Date, calendar: Calendar = .current) -> Date? {
        guard isOn else { return nil }
        return days.compactMap { day in
            calendar.nextDate(after: date, matching: DateComponents(hour: hour, minute: minute, weekday: day), matchingPolicy: .nextTime)
        }.min()
    }

    /// Whether it should start now: its time came since it last ran, and not too long ago.
    public func isDue(now: Date = Date(), calendar: Calendar = .current) -> Bool {
        let since = max(lastRun ?? createdAt, now.addingTimeInterval(-Self.grace))
        return next(after: since, calendar: calendar).map { $0 <= now } ?? false
    }

    /// "Weekdays at 9:00 AM".
    public func words(calendar: Calendar = .current, locale: Locale = .current) -> String {
        var calendar = calendar
        calendar.locale = locale
        let time = calendar.date(from: DateComponents(year: 2026, month: 1, day: 5, hour: hour, minute: minute))
            .map { $0.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar, timeZone: calendar.timeZone)) } ?? ""
        let when: String
        switch days {
        case [1, 2, 3, 4, 5, 6, 7]: when = "Every day"
        case [2, 3, 4, 5, 6]: when = "Weekdays"
        default:
            let order = (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }
            when = order.filter(days.contains).map { calendar.shortWeekdaySymbols[$0 - 1] }.joined(separator: ", ")
        }
        return days.isEmpty ? "Never" : "\(when) at \(time)"
    }
}
