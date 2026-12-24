import Foundation
import Testing
@testable import OpenASO

struct DisplayTextTimeTests {
    private let british = Locale(identifier: "en_GB")
    private let american = Locale(identifier: "en_US")
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        return calendar
    }

    @Test
    func hoursFollowTheTimeFormatOfTheMac() {
        #expect(DisplayText.hour(5, locale: british) == "05:00")
        #expect(DisplayText.hour(0, locale: british) == "00:00")
        #expect(DisplayText.hour(23, locale: british) == "23:00")
        #expect(withPlainSpaces(DisplayText.hour(5, locale: american)) == "5 AM")
        #expect(withPlainSpaces(DisplayText.hour(0, locale: american)) == "12 AM")
        #expect(withPlainSpaces(DisplayText.hour(23, locale: american)) == "11 PM")
    }

    @Test
    func anAmericanMacCanUse24Hours() {
        #expect(DisplayText.hour(17, locale: Locale(identifier: "en_US@hours=h23")) == "17:00")
    }

    @Test
    func nearDaysHaveNames() throws {
        let now = try date(2026, 12, 24, hour: 9)

        #expect(text(try date(2026, 12, 23, hour: 22, minute: 4), now: now) == "yesterday at 22:04")
        #expect(text(try date(2026, 12, 24, hour: 5, minute: 4), now: now) == "today at 05:04")
        #expect(text(try date(2026, 12, 25, hour: 5), now: now) == "tomorrow at 05:00")
    }

    @Test
    func otherDaysHaveADateAndOnlyAnotherYearIsNamed() throws {
        let now = try date(2026, 12, 24, hour: 9)

        #expect(text(try date(2026, 12, 20, hour: 22, minute: 4), now: now) == "20 Dec at 22:04")
        #expect(text(try date(2025, 12, 23, hour: 22, minute: 4), now: now) == "23 Dec 2025 at 22:04")
    }

    @Test
    func midnightSeparatesTheDays() throws {
        let now = try date(2026, 12, 24, hour: 0, minute: 1)

        #expect(text(try date(2026, 12, 23, hour: 23, minute: 59), now: now) == "yesterday at 23:59")
    }

    private func text(_ date: Date, now: Date) -> String {
        DisplayText.dayAndTime(date, now: now, calendar: calendar, locale: british)
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int, minute: Int = 0) throws -> Date {
        try #require(calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)))
    }

    /// Some versions of macOS put a narrow space before AM and PM.
    private func withPlainSpaces(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{202F}", with: " ")
    }
}
