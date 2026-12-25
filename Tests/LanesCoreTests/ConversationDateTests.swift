import Foundation
import Testing
@testable import LanesCore

@Suite("A conversation's last-active label")
struct ConversationDateTests {
    /// A fixed calendar, zone and language, so the labels don't depend on the Mac running the tests.
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Amman")!
        return calendar
    }
    private let locale = Locale(identifier: "en_GB")

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func label(_ date: Date, now: Date) -> String {
        ConversationDate.label(for: date, now: now, calendar: calendar, locale: locale)
    }

    @Test func todayShowsOnlyTheTime() {
        let now = date(2026, 12, 1, 15, 0)
        #expect(label(date(2026, 12, 1, 9, 5), now: now) == "09:05")
    }

    @Test func yesterdaySaysSo() {
        let now = date(2026, 12, 1, 0, 30)
        #expect(label(date(2026, 11, 30, 23, 40), now: now) == "Yesterday 23:40")
    }

    @Test func thisWeekNamesTheDay() {
        let now = date(2026, 12, 1, 15, 0)       // a Tuesday
        #expect(label(date(2026, 11, 27, 18, 15), now: now) == "Fri 18:15")
    }

    @Test func olderThisYearShowsTheDate() {
        let now = date(2026, 12, 1, 15, 0)
        #expect(label(date(2026, 11, 20, 10, 0), now: now) == "20 Nov")
    }

    @Test func anotherYearAddsTheYear() {
        let now = date(2026, 12, 1, 15, 0)
        #expect(label(date(2025, 11, 20, 10, 0), now: now) == "20 Nov 2025")
    }

    @Test func aDateAFewMinutesAheadStillReadsAsToday() {
        // A file saved on a clock a little ahead of this one.
        let now = date(2026, 12, 1, 15, 0)
        #expect(label(date(2026, 12, 1, 15, 2), now: now) == "15:02")
    }
}
