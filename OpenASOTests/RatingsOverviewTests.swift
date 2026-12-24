import Foundation
import Testing
@testable import OpenASO

/// The change of a number over a period.
struct RatingsTrendTests {
    private func trend(
        _ checks: [AppRatings.Check], _ period: Period, today: Date = .june(30), metric: RatingsMetric = .ratingCount
    ) -> RatingsTrend {
        RatingsTrend(metric, of: checks, period: period, today: today)
    }

    /// "26 Aug" or "Aug 26", as this Mac writes it.
    private func short(_ date: Date) -> String {
        date.formatted(.dateTime.day().month(.abbreviated))
    }

    @Test
    func aPeriodBeginsWithTheCheckOfItsFirstDay() {
        let trend = trend((1...30).map { .june($0, count: 100 + $0) }, .last7Days)
        #expect(trend.points.map(\.date) == (23...30).map { .june($0) })
        #expect(trend.change == .by(7))
        #expect(trend.comparedWith == .june(23))
        #expect(trend.changeText == "7 in the last 7 days")
        #expect(trend.value == 130)
    }

    @Test
    func aShorterHistoryNamesItsFirstDay() {
        let checks: [AppRatings.Check] = [.june(20, count: 100), .june(25, count: 5_031)]
        #expect(trend(checks, .last30Days).changeText == "\(4_931.formatted()) since \(short(.june(20)))")
        #expect(trend(checks, .allTime).changeText == "\(4_931.formatted()) since \(short(.june(20)))")
        // Another year is not left out.
        let nextYear = Date.june(25).addingTimeInterval(365 * 86_400)
        #expect(trend(checks, .allTime, today: nextYear).changeText?.hasSuffix("2026") == true)
    }

    @Test
    func aGapAtTheBeginningIsNotHidden() {
        // Nobody looked on the 23rd, so the change counts from the check before.
        let trend = trend([.june(1, count: 90), .june(14, count: 100), .june(28, count: 130), .june(30, count: 131)], .last7Days)
        #expect(trend.points.map(\.value) == [100, 130, 131])
        #expect(trend.changeText == "31 since \(short(.june(14)))")
    }

    @Test
    func withoutASecondCheckThereIsNoChange() {
        let new = trend([.june(30, count: 100)], .last7Days)
        #expect(new.change == .new)
        #expect(new.changeText == nil)
        #expect(new.value == 100)

        let old = trend([.june(1, count: 90), .june(14, count: 100)], .last7Days)
        #expect(old.change == .notChecked)
        #expect(old.changeText == nil)
        #expect(old.value == 100)

        #expect(trend([], .last7Days).change == nil)
        #expect(trend([.june(1, count: nil), .june(2, count: nil)], .allTime).change == nil)
    }

    @Test
    func theSameNumberIsNoChange() {
        let trend = trend([.june(23, count: 100), .june(30, count: 100)], .last7Days)
        #expect(trend.change == .by(0))
        #expect(trend.changeText == "No change in the last 7 days")
    }

    @Test
    func theChangeOfAnAverageFitsTheRoundedNumbers() {
        // On the page this goes from 4.90 to 4.95.
        let trend = trend(
            [.june(23, count: 10, average: 4.904), .june(30, count: 10, average: 4.948)], .last7Days, metric: .averageRating
        )
        #expect(trend.change == .by(0.05))
        #expect(trend.changeText == "\(0.05.formatted()) in the last 7 days")
    }

    @Test
    func anAverageCountsFromItsFirstValue() {
        let checks: [AppRatings.Check] = [.june(23, count: 0), .june(25, count: 1, average: 5), .june(30, count: 2, average: 4)]
        #expect(trend(checks, .last7Days).changeText == "2 in the last 7 days")
        #expect(trend(checks, .last7Days, metric: .averageRating).changeText == "\(1.0.formatted(.number.precision(.fractionLength(2)))) since \(short(.june(25)))")
    }

    @Test
    func voiceOverHearsOneSentence() {
        let checks: [AppRatings.Check] = [.june(20, count: 18_061, average: 4.9), .june(30, count: 22_992, average: 4.95)]
        let since = "since \(Date.june(20).formatted(.dateTime.day().month(.wide)))"
        #expect(trend(checks, .last30Days).spokenText() == "\(22_992.formatted()) ratings, \(4_931.formatted()) more \(since)")
        #expect(trend(checks, .last30Days, metric: .averageRating).spokenText() == "Average rating \(4.95.formatted()), up \(0.05.formatted()) \(since)")

        let fewer: [AppRatings.Check] = [.june(23, count: 3, average: 5), .june(30, count: 1, average: 5)]
        #expect(trend(fewer, .last7Days).spokenText(place: "in Germany") == "1 rating in Germany, 2 fewer in the last 7 days")
        #expect(trend(fewer, .last7Days, metric: .averageRating).spokenText(place: "in Germany").hasSuffix(", no change in the last 7 days"))
        #expect(trend([.june(1, count: 3), .june(2, count: 3)], .last7Days).spokenText() == "3 ratings, not checked in the last 7 days")
        #expect(trend([.june(30, count: 3)], .last7Days).spokenText() == "3 ratings")
        #expect(trend([], .last7Days).spokenText(place: "in Japan") == "Number of ratings in Japan not known")
    }
}

/// The numbers and the table.
struct RatingsOverviewTests {
    private let ratings = AppRatings([
        "us": [.june(1, count: 1_000, average: 4), .june(23, count: 1_100, average: 4), .june(30, count: 1_130, average: 4.1)],
        "de": [.june(1, count: 200, average: 5), .june(20, count: 210, average: 5), .june(29, count: 205, average: 4.8)],
        "fr": [.june(1, count: 300, average: 3)],
        "jp": [.june(30, count: 40, average: 3)],
        "br": [.june(1, count: 5, average: 3), .june(30, count: 0, average: 0)],
        "it": [.june(30, count: 0, average: 0)]
    ])

    private func overview(_ countryCode: String? = nil, _ period: Period = .last7Days) -> RatingsOverview {
        RatingsOverview(ratings, countryCode: countryCode, period: period, today: .june(30))
    }

    @Test
    func theTableHasEveryCountryThatHasOrHadRatings() {
        let rows = overview().rows
        #expect(rows.map(\.id) == ["us", "fr", "de", "jp", "br"])
        #expect(rows.map(\.name).first == "United States")
        #expect(rows.map(\.count) == [1_130, 300, 205, 40, 0])
        #expect(rows.map(\.average) == [4.1, 3, 4.8, 3, nil])
        #expect(rows.map(\.checkedAt) == [.june(30), .june(1), .june(29), .june(30), .june(30)])
        #expect(rows.map(\.change) == [.by(30), .new, .by(-5), .new, .by(-5)])
        // Germany and Brazil were not checked when the period began.
        #expect(rows.map(\.comparedWith) == [.june(23), nil, .june(20), nil, .june(1)])
        #expect(overview("de").rows == rows)
    }

    @Test
    func theChangesOfTheCountriesAddUpToThatOfTheTotal() {
        for period in Period.allCases {
            let overview = overview(nil, period)
            #expect(overview.count.change == .by(overview.rows.compactMap(\.changeOfCount).reduce(0, +)))
            #expect(overview.count.value == overview.rows.compactMap(\.count).map(Double.init).reduce(0, +))
        }
    }

    @Test
    func theNumbersBelongToTheChosenCountry() {
        let germany = overview("de")
        #expect(germany.count.value == 205)
        #expect(germany.count.change == .by(-5))
        #expect(germany.average.value == 4.8)
        #expect(germany.charts[.ratingCount]?.points.map(\.value) == [210, 205])
        #expect(germany.lastCheck == .june(29))

        let spain = overview("es")
        #expect(spain.count.value == nil)
        #expect(spain.lastCheck == nil)
        #expect(spain.charts.isEmpty)
        #expect(spain.rows.count == 5)
    }

    @Test
    func aMissingChartHasAReason() {
        #expect(overview("de").charts.count == 2)
        // Japan has one day, Italy no ratings, and France only an old check.
        #expect(overview("jp").missingChart(of: .ratingCount) == .oneDay)
        #expect(overview("it").missingChart(of: .ratingCount) == .noRatings)
        #expect(overview("it").missingChart(of: .averageRating) == .noRatings)
        let france = AppRatings(["fr": [.june(1, count: 300, average: 3), .june(2, count: 301, average: 3)]])
        #expect(RatingsOverview(france, period: .last7Days, today: .june(30)).missingChart(of: .averageRating) == .notChecked)
        // Nothing is known about Spain.
        #expect(overview("es").missingChart(of: .ratingCount) == .unknownCountry(StorefrontCatalog.country("es")))
    }

    @Test
    func theTotalKnowsItsOldestPart() {
        #expect(overview().oldestCheck == .june(1))
        #expect(overview().lastCheck == .june(30))
        #expect(overview("de").oldestCheck == nil)

        // A refresh of many countries takes a while.
        let together = AppRatings(["us": [.june(30, count: 1)], "de": [.june(30, hour: 9, count: 1)]])
        #expect(RatingsOverview(together, period: .allTime).oldestCheck == nil)
        let apart = AppRatings(["us": [.june(30, count: 1)], "de": [.june(30, hour: 7, count: 1)]])
        #expect(RatingsOverview(apart, period: .allTime).oldestCheck == .june(30, hour: 7))
        // A country without ratings adds nothing to the total.
        let empty = AppRatings(["us": [.june(30, count: 1)], "de": [.june(1, count: 0)]])
        #expect(RatingsOverview(empty, period: .allTime).oldestCheck == nil)
    }

    @Test
    func countriesWithoutAChangeAreLastInBothDirections() {
        func sorted(_ order: SortOrder) -> [String] {
            overview().rows.sorted(using: KeyPathComparator(
                \RatingsOverview.Row.changeOfCount, comparator: MissingLastComparator(), order: order
            )).map(\.id)
        }
        #expect(sorted(.forward) == ["de", "br", "us", "fr", "jp"])
        #expect(sorted(.reverse) == ["us", "de", "br", "fr", "jp"])
    }

    @Test
    func aCopiedRowFitsASpreadsheet() {
        let cells = overview().rows.map { $0.copiedText.components(separatedBy: "\t") }
        #expect(cells[2].prefix(4) == ["Germany", "205", "-5", RatingsMetric.averageRating.text(4.8)])
        #expect(cells[2].last == DisplayText.moment(.june(29)))
        #expect(cells[1][2] == "New")
        #expect(cells.allSatisfy { $0.count == 5 })
    }

    @Test
    func someCountriesNeedAnArticle() {
        #expect(CountryNames.inSentence("us") == "the United States")
        #expect(CountryNames.inSentence("de") == "Germany")
    }
}

/// The scale and the dates of the chart.
struct RatingsChartTests {
    private func chart(_ values: [Double], metric: RatingsMetric = .ratingCount) throws -> RatingsChart {
        let checks = values.enumerated().map { index, value in
            AppRatings.Check.june(
                1 + index, count: metric == .ratingCount ? Int(value) : 10, average: metric == .ratingCount ? 4 : value
            )
        }
        return try #require(RatingsChart(RatingsTrend(metric, of: checks, period: .allTime, today: .june(30))))
    }

    @Test
    func theScaleFitsTheValuesWithSomeSpace() throws {
        let chart = try chart([18_061, 20_000, 22_992])
        #expect(chart.valueTicks.map(\.value) == [18_000, 20_000, 22_000, 24_000])
        #expect(chart.valueTicks.map(\.label) == [18_000, 20_000, 22_000, 24_000].map { short($0, digits: 0) })
        #expect(chart.values.lowerBound < 18_000)
        #expect(chart.values.upperBound == 24_000)
    }

    @Test
    func neighbouringLinesAreAtLeastOneRatingApart() throws {
        #expect(try chart([3, 4]).valueTicks.map(\.value) == [3, 4])
        #expect(try chart([0, 1]).valueTicks.map(\.value) == [0, 1])
        #expect(try chart([404, 404]).valueTicks.map(\.value) == [403, 404, 405])
        #expect(try chart([0, 0]).valueTicks.map(\.value) == [0, 1])
    }

    @Test
    func averagesHaveTwoDigitsAndEndAtFive() throws {
        #expect(try chart([4.904, 4.951], metric: .averageRating).valueTicks.map(\.value) == [4.9, 4.92, 4.94, 4.96])
        #expect(try chart([4.948, 4.953], metric: .averageRating).valueTicks.map(\.value) == [4.94, 4.95, 4.96])
        #expect(try chart([4.948, 4.953], metric: .averageRating).valueTicks.map(\.label).first == RatingsMetric.averageRating.text(4.94))
        #expect(try chart([5, 5], metric: .averageRating).valueTicks.map(\.value) == [4.99, 5])
        #expect(try chart([1, 5], metric: .averageRating).valueTicks.map(\.value) == [1, 2, 3, 4, 5])
    }

    /// "24K" or "2.56M", as this Mac writes it.
    private func short(_ value: Double, digits: Int) -> String {
        value.formatted(.number.notation(.compactName).precision(.fractionLength(digits)))
    }

    private func labels(_ values: Double...) throws -> [String] {
        try chart(values).valueTicks.map(\.label)
    }

    @Test
    func aShortLabelNeverHidesADigit() throws {
        #expect(try labels(22_938, 22_992) == [22_920, 22_940, 22_960, 22_980, 23_000].map { $0.formatted() })
        #expect(try labels(1_034_100, 1_035_900).first == 1_034_000.formatted())
        // Below 10,000 the full number is just as short.
        #expect(try labels(2_036, 3_980) == [2_000, 2_500, 3_000, 3_500, 4_000].map { $0.formatted() })
        #expect(try labels(120, 480).allSatisfy { !$0.contains("K") })
    }

    @Test
    func theLabelsOfAChartHaveTheSameNumberOfDigits() throws {
        #expect(try labels(22_810, 23_390) == [22_800, 23_000, 23_200, 23_400].map { short($0, digits: 1) })
        #expect(try labels(2_561_000, 2_618_000) == [2_560_000, 2_580_000, 2_600_000, 2_620_000].map { short($0, digits: 2) })
        #expect(try labels(0, 19_000) == ["0"] + [5_000, 10_000, 15_000, 20_000].map { short($0, digits: 0) })
        // Thousands and millions each have their own.
        #expect(try labels(800_000, 1_200_000) == [800_000, 900_000].map { short($0, digits: 0) }
            + [1_000_000, 1_100_000, 1_200_000].map { short($0, digits: 1) })
    }

    @Test
    func aSingleDayHasNoLine() {
        let day = RatingsTrend(.ratingCount, of: [.june(1, count: 5)], period: .allTime, today: .june(1))
        #expect(RatingsChart(day) == nil)
    }

    @Test
    func thePointerFindsTheNearestCheck() throws {
        let chart = try chart([1, 2, 3])
        #expect(chart.point(nearestTo: .june(2, hour: 3))?.value == 2)
        #expect(chart.point(nearestTo: .june(20))?.value == 3)
        #expect(chart.point(nearestTo: .distantPast)?.value == 1)
        #expect(chart.summary.hasPrefix("From 1 on "))
    }

    // MARK: Dates

    private func dateTicks(from first: Date, to last: Date, today: Date, atMost count: Int) throws -> [RatingsChart.DateTick] {
        let checks = [first, last].map { AppRatings.Check(date: $0, rating: .init(count: 1, average: 4)) }
        let trend = RatingsTrend(.ratingCount, of: checks, period: .allTime, today: today)
        return try #require(RatingsChart(trend)).dateTicks(atMost: count)
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0) -> Date {
        Calendar.current.date(from: DateComponents(year: year, month: month, day: day, hour: hour)) ?? .distantPast
    }

    @Test
    func theFirstDayIsWrittenInFullAndTheLastOneIsToday() throws {
        let (first, last) = (date(2026, 8, 26, hour: 10), date(2026, 12, 24, hour: 10))
        let ticks = try dateTicks(from: first, to: last, today: last, atMost: 5)
        let day = Date.FormatStyle.dateTime.day().month(.abbreviated)

        #expect(ticks.map(\.date) == [first] + (9...12).map { date(2026, $0, 1) } + [last])
        #expect(ticks.map(\.label) == [DisplayText.day(first)] + (9...12).map { date(2026, $0, 1).formatted(day) } + ["Today"])

        let nextDay = last.addingTimeInterval(86_400)
        #expect(try dateTicks(from: first, to: last, today: nextDay, atMost: 5).last?.label == last.formatted(day))
    }

    @Test
    func anotherYearIsNamed() throws {
        let ticks = try dateTicks(from: date(2026, 10, 20), to: date(2027, 2, 10), today: date(2027, 3, 1), atMost: 5)
        let day = Date.FormatStyle.dateTime.day().month(.abbreviated)
        #expect(ticks.dropFirst().map(\.label) == [
            date(2026, 11, 1).formatted(day), date(2026, 12, 1).formatted(day),
            date(2027, 1, 1).formatted(day.year()), date(2027, 2, 1).formatted(day), date(2027, 2, 10).formatted(day)
        ])
    }

    @Test
    func thereAreNeverMoreRoundDatesThanRoom() throws {
        for days in [2, 5, 8, 14, 30, 45, 90, 200, 365, 420, 800, 2_000, 6_000] {
            for count in 1...8 {
                let last = date(2026, 12, 24, hour: 10)
                let ticks = try dateTicks(from: last.addingTimeInterval(-Double(days) * 86_400), to: last, today: last, atMost: count)
                // The two ends come on top, and an uneven start can add one more.
                #expect(ticks.count <= count + 3, "\(days) days, \(count) dates")
                #expect(ticks.map(\.date) == ticks.map(\.date).sorted())
            }
        }
        let quarters = try dateTicks(from: date(2025, 2, 3), to: date(2026, 2, 3), today: date(2026, 2, 3), atMost: 4)
        #expect(quarters.map(\.date).dropFirst().dropLast() == [date(2025, 4, 1), date(2025, 7, 1), date(2025, 10, 1), date(2026, 1, 1)])
    }
}

@MainActor
struct RatingsLoadingTests {
    private func refresh(
        _ status: AppRefreshStepStatus, _ completed: Int, of total: Int = 174, failed: Int = 0,
        phase: AppRefreshPhase = .refreshingRatings
    ) -> AppRefreshProgress {
        let none = AppRefreshStepProgress.pending(total: 0)
        return AppRefreshProgress(
            id: UUID(), jobID: nil, appStoreID: 1, appName: "Granola", trigger: "test", startedAt: .june(1), phase: phase,
            keywordProgress: none, metricsProgress: none,
            ratingsProgress: AppRefreshStepProgress(status: status, completed: completed, total: total, failureCount: failed),
            reviewsProgress: none
        )
    }

    private func text(_ refresh: AppRefreshProgress?, checked: Int, app: Int64 = 1) -> String? {
        RatingsLoading(refresh, appStoreID: app, checkedCount: checked)?.text
    }

    @Test
    func theFirstRatingsShowHowFarTheyAre() {
        #expect(text(refresh(.running, 42), checked: 0) == "Loading ratings, 42 of 174 countries")
        #expect(text(refresh(.pending, 0), checked: 0) == "Loading ratings, 0 of 174 countries")
        #expect(text(refresh(.running, 0, of: 1), checked: 0) == "Loading ratings, 0 of 1 country")
        #expect(text(refresh(.running, 42), checked: 0, app: 2) == nil)
        #expect(text(nil, checked: 0) == nil)
        #expect(text(refresh(.completed, 174, phase: .completed), checked: 0) == nil)
        #expect(text(refresh(.skipped, 0, of: 0), checked: 0) == nil)
    }

    @Test
    func theyStillLoadUntilThePageHasThem() {
        let reviews = refresh(.completed, 174, phase: .refreshingReviews)
        #expect(text(reviews, checked: 0) == "Loading ratings, 174 of 174 countries")
        // Every country was checked and has none.
        #expect(text(reviews, checked: 174) == nil)
        // Nothing comes after failures only.
        #expect(text(refresh(.failed, 174, failed: 174), checked: 0) == nil)
    }

    /// The person asked for all of them again, and the page has nothing else to show.
    @Test
    func anotherRefreshOfAnAppWithoutRatingsShowsHowFarItIsToo() {
        #expect(text(refresh(.running, 42), checked: 174) == "Loading ratings, 42 of 174 countries")
    }
}
