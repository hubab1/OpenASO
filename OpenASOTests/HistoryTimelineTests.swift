import CoreGraphics
import Foundation
import Testing
@testable import OpenASO

struct HistoryTimelineTests {
    private let now = ChartCalendar.now

    // MARK: - Columns

    @Test
    func theChecksOfOneRefreshShareAColumn() {
        // Keywords are checked one after the other.
        let (timeline, columns) = arrange([
            [ChartCalendar.date(23, minute: 1), ChartCalendar.date(24, minute: 1)],
            [ChartCalendar.date(23, minute: 5), ChartCalendar.date(24, minute: 5)],
            [ChartCalendar.date(24, minute: 9)]
        ])
        #expect(columns == [[0, 1], [0, 1], [1]])
        #expect(timeline.columns.map(\.position) == [0, 1])
        #expect(timeline.columns.map(\.sharesDay) == [false, false])
        #expect(timeline.title(ofColumn: 0) == "23 Dec")
        #expect(timeline.title(ofColumn: 1) == "Today")
    }

    @Test
    func twoChecksOnOneDayAreTwoPointsOfTheSameDay() {
        let (timeline, columns) = arrange([
            [ChartCalendar.date(22), ChartCalendar.date(23, hour: 8), ChartCalendar.date(23, hour: 20), ChartCalendar.date(24)]
        ])
        #expect(columns == [[0, 1, 2, 3]])
        #expect(timeline.columns.map(\.position) == [0, 1, 1.5, 2])
        #expect((0...3).map(timeline.day) == [0, 1, 1, 2])
        // Only the time tells the two apart.
        #expect((0...3).map(timeline.title) == ["22 Dec", "23 Dec, 08:00", "23 Dec, 20:00", "Today"])
    }

    @Test
    func daysWithoutAnyCheckKeepTheirPlace() {
        let (timeline, columns) = arrange([[ChartCalendar.date(14), ChartCalendar.date(20)]])
        #expect(columns == [[0, 1]])
        #expect(timeline.columns.map(\.position) == [0, 6])
        // The chart ends today, not at the last check.
        #expect(timeline.end == 10)
    }

    @Test
    func aDayIsADayWhenTheClocksChange() throws {
        var berlin = ChartCalendar.gmt
        berlin.timeZone = try #require(TimeZone(identifier: "Europe/Berlin"))
        // The clocks go back on 25 October 2026.
        let checks = try (22...28).map { day in
            try #require(berlin.date(from: DateComponents(year: 2026, month: 10, day: day, hour: 23, minute: 30)))
        }
        let (timeline, columns) = HistoryTimeline.arranging([checks], now: checks[6], calendar: berlin)
        #expect(columns == [Array(0...6)])
        #expect(timeline.columns.map(\.position) == [0, 1, 2, 3, 4, 5, 6])
    }

    // MARK: - Labels

    @Test
    func aWeekHasALabelForEachDay() {
        let layout = arrange([ChartCalendar.daily(7)]).timeline.layout(between: 10...610)
        #expect(layout.labels.map(\.text) == ["18 Dec", "19 Dec", "20 Dec", "21 Dec", "22 Dec", "23 Dec", "Today"])
        #expect(layout.labels.map(\.x) == [10, 110, 210, 310, 410, 510, 610])
        #expect(layout.columns == layout.labels.map(\.x))
    }

    @Test
    func aNarrowChartLeavesDaysOut() {
        let layout = arrange([ChartCalendar.daily(7)]).timeline.layout(between: 0...300)
        #expect(layout.labels.map(\.text) == ["18 Dec", "20 Dec", "22 Dec", "Today"])
    }

    @Test
    func aYearHasMonths() {
        let layout = arrange([ChartCalendar.daily(365)]).timeline.layout(between: 0...800)
        #expect(texts(layout) == ["Jan", "Mar", "May", "Jul", "Sep", "Nov", "Today"])
    }

    @Test
    func aLabelSaysTheYearWhereItChanges() {
        let months = arrange([ChartCalendar.daily(420)]).timeline.layout(between: 0...800)
        #expect(texts(months) == ["Nov 2025", "Jan 2026", "Mar", "May", "Jul", "Sep", "Nov", "Today"])
        let years = arrange([ChartCalendar.daily(2_500)]).timeline.layout(between: 0...800)
        #expect(years.labels.map(\.text) == ["2021", "2022", "2023", "2024", "2025", "2026", "Today"])
        #expect(arrange([]).timeline.dayText(for: ChartCalendar.date(year: 2025, month: 12, day: 31)) == "31 Dec 2025")
    }

    @Test(arguments: [2, 3, 7, 10, 30, 62, 90, 200, 365, 420, 900, 1_500, 4_000], [240, 380, 560, 850, 1_400] as [CGFloat])
    func labelsNeverTouchAndEndToday(days: Int, width: CGFloat) {
        let layout = arrange([ChartCalendar.daily(days)]).timeline.layout(between: 7...width)
        let places = layout.labels.map(\.x)
        #expect(layout.labels.last?.text == "Today")
        #expect(places.last == width)
        #expect(places.allSatisfy { (7...width).contains($0) })
        #expect(zip(places, places.dropFirst()).allSatisfy { $1 - $0 > 55 })
        #expect(places.count <= 9)
    }

    @Test
    func aSingleDayShowsTimes() {
        let checks = [ChartCalendar.date(24, hour: 7, minute: 5), ChartCalendar.date(24, hour: 8), ChartCalendar.date(24)]
        let layout = arrange([checks]).timeline.layout(between: 0...600)
        #expect(layout.labels == [.init(x: 0, text: "Today, 07:05"), .init(x: 600, text: "Today, 09:00")])
    }

    @Test
    func aSingleCheckIsInTheMiddle() {
        let layout = arrange([[ChartCalendar.date(24)]]).timeline.layout(between: 0...600)
        #expect(layout.columns == [300])
        #expect(layout.labels == [.init(x: 300, text: "Today")])
        #expect(layout.hasRoomForDots)
    }

    @Test
    func thereAreNoLabelsWithoutChecks() {
        for checks in [[], [[]]] as [[[Date]]] {
            let layout = arrange(checks).timeline.layout(between: 0...600)
            #expect(layout.columns.isEmpty)
            #expect(layout.labels.isEmpty)
            #expect(layout.column(nearestTo: 40) == nil)
        }
    }

    // MARK: - Pointer

    @Test
    func thePointerFindsTheNearestCheck() {
        let layout = arrange([ChartCalendar.daily(7)]).timeline.layout(between: 0...600)
        #expect(layout.column(nearestTo: -20) == 0)
        #expect(layout.column(nearestTo: 149) == 1)
        #expect(layout.column(nearestTo: 151) == 2)
        #expect(layout.column(nearestTo: 900) == 6)
    }

    @Test
    func dotsNeedRoom() {
        #expect(arrange([ChartCalendar.daily(30)]).timeline.layout(between: 0...800).hasRoomForDots)
        #expect(!arrange([ChartCalendar.daily(365)]).timeline.layout(between: 0...800).hasRoomForDots)
    }

    /// Some versions of macOS write "Sept".
    private func texts(_ layout: HistoryTimeline.Layout) -> [String] {
        layout.labels.map { $0.text == "Sept" ? "Sep" : $0.text }
    }

    private func arrange(_ checks: [[Date]]) -> (timeline: HistoryTimeline, columns: [[Int]]) {
        HistoryTimeline.arranging(checks, now: now, calendar: ChartCalendar.gmt)
    }
}
