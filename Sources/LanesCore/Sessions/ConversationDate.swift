import Foundation

/// How a conversation's last activity reads in a list: short, and more precise the more recent.
/// Today shows the time, yesterday says so, this week names the day, older shows the date
/// (with the year once it isn't this year's).
public enum ConversationDate {
    public static func label(for date: Date, now: Date = Date(), calendar: Calendar = .current,
                             locale: Locale = .current) -> String {
        var calendar = calendar
        calendar.locale = locale
        let time = format("jmm", date, calendar, locale)
        if calendar.isDate(date, inSameDayAs: now) { return time }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) {
            return "Yesterday \(time)"
        }
        let startOfToday = calendar.startOfDay(for: now)
        if date < startOfToday, let weekAgo = calendar.date(byAdding: .day, value: -6, to: startOfToday), date >= weekAgo {
            return "\(format("EEE", date, calendar, locale)) \(time)"
        }
        if calendar.component(.year, from: date) == calendar.component(.year, from: now) {
            return format("dMMM", date, calendar, locale)
        }
        return format("dMMMy", date, calendar, locale)
    }

    /// The heading a conversation goes under in a list by day: today, yesterday, the week before
    /// that, then its month (with the year once it isn't this year's).
    public static func heading(for date: Date, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) -> String {
        let today = calendar.startOfDay(for: now)
        if date >= today { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: today), date >= yesterday { return "Yesterday" }
        if let week = calendar.date(byAdding: .day, value: -7, to: today), date >= week { return "Last 7 days" }
        var calendar = calendar
        calendar.locale = locale
        let thisYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        return format(thisYear ? "LLLL" : "LLLLy", date, calendar, locale)
    }

    /// The full date and time, for a tooltip.
    public static func full(for date: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        var calendar = calendar
        calendar.locale = locale
        return format("EEEEdMMMMyjmm", date, calendar, locale)
    }

    private static func format(_ template: String, _ date: Date, _ calendar: Calendar, _ locale: Locale) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = locale
        formatter.timeZone = calendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter.string(from: date)
    }
}
