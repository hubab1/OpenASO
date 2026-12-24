import Foundation
import Testing
@testable import OpenASO

@MainActor
struct KeywordWorkspaceProjectionTests {
    @Test
    func precomputesLongHistoryAndPreservesFilterSemantics() {
        let start = Date(timeIntervalSince1970: 1_900_000_000)
        let longHistory = (0..<10_000).reversed().map { index in
            summary(
                id: "history-\(index)",
                rank: index == 4_000 ? nil : 10 + index % 100,
                date: start.addingTimeInterval(TimeInterval(index * 60))
            )
        }
        let focusRow = makeRow(
            term: "Focus Timer", currentRank: 5, popularity: 80, difficulty: 40, trendSnapshots: longHistory
        )
        let habitRow = makeRow(
            term: "Habit Tracker",
            currentRank: 2,
            popularity: 20,
            difficulty: 70,
            trendSnapshots: [
                summary(id: "habit-old", rank: 2, date: start),
                summary(id: "habit-new", rank: 2, date: start.addingTimeInterval(60))
            ]
        )
        let unrankedRow = makeRow(
            term: "Pomodoro", currentRank: nil, popularity: nil, difficulty: nil, trendSnapshots: []
        )

        #expect(focusRow.trendSnapshots.first?.id == "history-0")
        #expect(focusRow.trendSnapshots.last?.id == "history-9999")
        #expect(focusRow.trendPoints.count == 9_999)
        #expect(focusRow.trendDelta == -99)

        let ordered = KeywordWorkspaceProjection.orderedRows([focusRow, unrankedRow, habitRow])
        #expect(ordered.map { $0.track.term } == ["Habit Tracker", "Focus Timer", "Pomodoro"])

        let filtered = KeywordWorkspaceProjection.filteredRows(
            ordered,
            filters: filters(searchText: "FOCUS", popularityRange: 50...100, changedOnly: true)
        )
        #expect(filtered.map { $0.track.term } == ["Focus Timer"])
    }

    @Test
    func filtersDropKeywordsWithoutValueOnlyWhenTheRangeWasChanged() {
        let rows = [
            makeKeywordRow("popular", ranks: [3, 1], popularity: 70, difficulty: 20),
            makeKeywordRow("unknown", ranks: [])
        ]

        #expect(KeywordWorkspaceProjection.filteredRows(rows, filters: filters()).count == 2)
        let popular = KeywordWorkspaceProjection.filteredRows(rows, filters: filters(popularityRange: 1...100))
        #expect(popular.map(\.track.term) == ["popular"])
        let changed = KeywordWorkspaceProjection.filteredRows(rows, filters: filters(changedOnly: true))
        #expect(changed.map(\.track.term) == ["popular"])
    }

    private func filters(
        searchText: String = "",
        popularityRange: ClosedRange<Double> = MetricFilterRange.popularity.defaultRange,
        changedOnly: Bool = false
    ) -> KeywordWorkspaceProjection.Filters {
        KeywordWorkspaceProjection.Filters(
            searchText: searchText,
            popularityRange: popularityRange,
            difficultyRange: MetricFilterRange.difficulty.defaultRange,
            positionRange: MetricFilterRange.position.defaultRange,
            changeRange: MetricFilterRange.change.defaultRange,
            showsOnlyChangedKeywords: changedOnly
        )
    }

    private func makeRow(
        term: String,
        currentRank: Int?,
        popularity: Int?,
        difficulty: Int?,
        trendSnapshots: [KeywordRankingCrawlSummary]
    ) -> KeywordWorkspaceRow {
        let row = makeKeywordRow(term, popularity: popularity, difficulty: difficulty)
        return KeywordWorkspaceRow(
            track: row.track,
            storefront: row.storefront,
            metrics: row.metrics,
            latestSnapshot: currentRank.map {
                summary(id: "latest-\(term)", rank: $0, date: Date(timeIntervalSince1970: 2_000_000_000))
            },
            trendSnapshots: trendSnapshots,
            rankingApps: []
        )
    }

    private func summary(id: String, rank: Int?, date: Date) -> KeywordRankingCrawlSummary {
        KeywordRankingCrawlSummary(id: id, rank: rank, searchedAt: date, source: .appStoreWeb, resultCount: 300)
    }
}

/// What the keyword page shows for the chosen period, filters and order.
@MainActor
struct KeywordWorkspacePageTests {
    private let now = Date.now

    @Test
    func thePeriodLimitsTheTrendButKeepsTheNewestRank() throws {
        let calendar = Calendar.current
        let daily = makeKeywordRow("daily", ranks: (1...100).reversed().map { $0 }, latestSearch: now)
        let archived = makeKeywordRow(
            "archived", ranks: [9, 4], latestSearch: try #require(calendar.date(byAdding: .day, value: -60, to: now))
        )

        for period in Period.allCases {
            let cutoff = period.start(endingAt: now, calendar: calendar)
            let keywords = RangedKeywords([daily, archived], since: cutoff, sortOrder: [])
            #expect(keywords.rows[0].trendSnapshots == daily.trendSnapshots.filter { $0.searchedAt >= cutoff ?? .distantPast })
            #expect(keywords.rows[0].currentRank == 1)
            #expect(keywords.rows[1].currentRank == 4)
            #expect(keywords.rows[1].latestSnapshot == archived.latestSnapshot)
            #expect(keywords.rows[1].trendDelta == ([.last7Days, .last30Days].contains(period) ? nil : 5))
        }
    }

    @Test
    func pageShowsTheChosenCountryDeviceAndSearch() {
        let rows = [
            makeKeywordRow("budget", ranks: [2]),
            makeKeywordRow("budget", platform: .ipad, ranks: [3]),
            makeKeywordRow("budget", storefront: "de", ranks: [4]),
            makeKeywordRow("savings", ranks: [5])
        ]
        func page(_ change: (inout KeywordWorkspaceOptions) -> Void) -> KeywordWorkspacePage {
            var options = KeywordWorkspaceOptions()
            change(&options)
            return makePage(rows, options: options)
        }

        let everything = page { _ in }
        #expect(everything.rows.count == 4)
        #expect(everything.showsPlatforms)
        #expect(everything.hasKeywords)

        let germany = page { $0.storefront = .storefront(code: "de", title: "Germany") }
        #expect(germany.rows.map(\.row.track.storefront) == ["de"])
        #expect(!germany.showsPlatforms)

        let tablets = page { $0.state.selectedPlatformFilter = .platform(.ipad) }
        #expect(tablets.rows.map(\.row.track.platform) == [.ipad])

        // Filters can hide everything in a country that has keywords.
        let filtered = page {
            $0.storefront = .storefront(code: "de", title: "Germany")
            $0.searchText = "savings"
        }
        #expect(filtered.rows.isEmpty)
        #expect(filtered.hasKeywords)
        #expect(!page { $0.storefront = .storefront(code: "fr", title: "France") }.hasKeywords)
    }

    @Test
    func chartShowsTheTenBestKeywordsUntilOthersAreChosen() {
        let rows = (1...14).map { index in
            makeKeywordRow("keyword \(index)", ranks: index == 14 ? [] : [40, 1 + index / 2], popularity: index)
        }
        let best = makePage(rows)
        #expect(best.chartSelection.placesByKeyword.count == 10)
        #expect(best.chart.lines.count == 10)
        // Two keywords share rank 6 and only one of them fits: the popular one.
        #expect(Set(best.chartSelection.placesByKeyword.keys) == Set((rows[0...8] + [rows[10]]).map { ExactText($0.id) }))

        var options = KeywordWorkspaceOptions()
        options.chartSelection = KeywordChartSelection(places: [rows[12].id, "", rows[2].id])
        let chosen = makePage(rows, options: options)
        #expect(chosen.chart.lines.map(\.keyword) == ["keyword 3", "keyword 13"])
        // The colour stays, whatever the order of the lines is.
        #expect(chosen.chart.lines.map(\.place) == [2, 0])
        #expect(chosen.rows.compactMap(\.chartPlace).sorted() == [0, 2])
        options.chartSelection = KeywordChartSelection()
        #expect(makePage(rows, options: options).chart.lines.isEmpty)
    }

    /// A CSV file can bring any number.
    @Test
    func extremePopularityOnlyDecidesTheOrder() {
        let popularities = [Int.min, .max] + Array(1...9)
        let rows = popularities.map { makeKeywordRow("keyword \($0)", ranks: [1], popularity: $0) }
        #expect(Set(makePage(rows).chartSelection.placesByKeyword.keys) == Set(rows.dropFirst().map { ExactText($0.id) }))
    }

    @Test
    func rowsFollowTheTableOrder() {
        let rows = [
            makeKeywordRow("b", ranks: [1], popularity: 10),
            makeKeywordRow("a", ranks: [2], popularity: 30),
            makeKeywordRow("c", ranks: [3], popularity: 20)
        ]
        func terms(_ order: KeyPathComparator<KeywordTablePresentationRow>, inChart places: [String]? = nil) -> [String] {
            let selection = places.map(KeywordChartSelection.init)
            return makePage(rows, options: .init(chartSelection: selection, sortOrder: [order])).rows.map(\.row.track.term)
        }

        #expect(terms(.init(\.positionSortValue)) == ["b", "a", "c"])
        #expect(terms(.init(\.keywordSortValue, comparator: .localizedStandard)) == ["a", "b", "c"])
        #expect(terms(.init(\.popularitySortValue, order: .reverse)) == ["a", "c", "b"])
        #expect(terms(.init(\.chartSelectionSortValue), inChart: [rows[2].id]) == ["c", "b", "a"])
        #expect(terms(.init(\.chartSelectionSortValue, order: .reverse), inChart: [rows[0].id]) == ["a", "c", "b"])
    }

    @Test
    func summaryCountsRanksAndChanges() {
        let rows = [
            makeKeywordRow("up", ranks: [8, 5]),
            makeKeywordRow("down", ranks: [20, 25]),
            makeKeywordRow("same", ranks: [90, 90]),
            // Not among the 200 results counts as the place after the last one.
            makeKeywordRow("lost", ranks: [100, nil]),
            makeKeywordRow("new", ranks: [30]),
            makeKeywordRow("never searched")
        ]
        let summary = makePage(rows).summary

        #expect(summary.top5Count == 1)
        #expect(summary.top25Count == 1)
        #expect(summary.top100Count == 2)
        #expect(summary.outsideTop100Count == 1)
        #expect(summary.improvedCount == 1)
        #expect(summary.declinedCount == 2)
        #expect(summary.unchangedCount == 1)

        // The chart keeps the last known rank of "lost".
        #expect(summary.chartedCount == 5)
        #expect(summary.bestRank == 5)
        #expect(summary.bestKeyword == "up")
        #expect(summary.medianRank == 30)
        #expect(summary.changedCount == 2)
    }

    @Test
    func anEmptyPageHasNoChart() {
        let page = makePage([])
        #expect(!page.hasKeywords)
        #expect(page.rows.isEmpty)
        #expect(page.chart.lines.isEmpty)
        #expect(page.summary == KeywordWorkspaceSummary(rows: [], charted: []))
    }

    private func makePage(
        _ rows: [KeywordWorkspaceRow], options: KeywordWorkspaceOptions = .init()
    ) -> KeywordWorkspacePage {
        KeywordWorkspacePage(RangedKeywords(rows, since: nil, sortOrder: options.sortOrder), options: options)
    }
}

struct KeywordRankingChartTests {
    private let calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()

    @Test
    func aLineHasTheLastRankOfEachDayAndStaysLevelUntilToday() throws {
        let morning = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 1, hour: 8)))
        let chart = KeywordRankingChart(
            series: [KeywordRankingChartSeries(keyword: "budget", points: [
                .init(date: morning, rank: 9),
                .init(date: morning.addingTimeInterval(3_600), rank: 7),
                .init(date: morning.addingTimeInterval(86_400), rank: 4)
            ])],
            now: morning.addingTimeInterval(4 * 86_400),
            calendar: calendar
        )

        let line = try #require(chart.lines.first)
        #expect(line.points.map(\.rank) == [7, 4, 4])
        #expect(line.points.map { calendar.component(.day, from: $0.date) } == [1, 2, 5])
        #expect(line.points.allSatisfy { $0.date == calendar.startOfDay(for: $0.date) })
        #expect(chart.ranks == 3...8)
        #expect(chart.rankTicks == [4, 6, 7])
        #expect(line.platform == nil)
    }

    @Test
    func aSingleRankStillGetsADateRange() throws {
        let today = calendar.startOfDay(for: Date(timeIntervalSince1970: 2_000_000_000))
        let chart = KeywordRankingChart(
            series: [.init(keyword: "budget", points: [.init(date: today, rank: 1)])], now: today, calendar: calendar
        )
        #expect(chart.dates.lowerBound == today)
        #expect(chart.dates.upperBound > today)
        #expect(chart.lines.first?.points.count == 1)
    }

    @Test
    func longPeriodsGetFewDateLines() throws {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        for days in [1, 3, 7, 10, 30, 90, 200, 400, 1_500, 4_000] {
            let start = now.addingTimeInterval(TimeInterval(-days) * 86_400)
            let chart = KeywordRankingChart(
                series: [.init(keyword: "budget", points: [.init(date: start, rank: 3), .init(date: now, rank: 8)])],
                now: now, calendar: calendar
            )
            #expect((1...12).contains(chart.dateTicks.count), "\(days) days")
            #expect(chart.dateTicks.allSatisfy { chart.dates.contains($0.date) })
        }
    }

    @Test(arguments: [
        (6, ["2026-03-01", "2026-03-03", "2026-03-05", "2026-03-07"]),
        (45, ["2026-03-01", "2026-03-15", "2026-03-29", "2026-04-12"]),
        (300, ["2026-03-01", "2026-06-01", "2026-09-01", "2026-12-01"]),
        (400, ["2026-03-01", "2026-06-01", "2026-09-01", "2026-12-01", "2027-03-01"]),
        (1_500, ["2027-01-01", "2028-01-01", "2029-01-01", "2030-01-01"]),
        (5_000, ["2028-01-01", "2030-01-01", "2032-01-01", "2034-01-01", "2036-01-01", "2038-01-01"])
    ])
    func dateLinesAreWholeDaysWeeksMonthsOrYears(days: Int, expected: [String]) throws {
        let start = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 1)))
        let now = try #require(calendar.date(byAdding: .day, value: days, to: start))
        let chart = KeywordRankingChart(
            series: [.init(keyword: "budget", points: [.init(date: start, rank: 3), .init(date: now, rank: 8)])],
            now: now, calendar: calendar
        )

        #expect(chart.dateTicks.map { $0.date.formatted(.iso8601.year().month().day()) } == expected)
        // Months only need their year when there is more than one.
        let labelsHaveNumbers = chart.dateTicks.map { $0.label.contains(where: \.isNumber) }
        #expect(labelsHaveNumbers.allSatisfy { $0 == (days != 300) })
    }

    @Test
    func keywordsWithoutARankAreLeftOut() {
        let chart = KeywordRankingChart(series: [.init(keyword: "budget", points: [])])
        #expect(chart.lines.isEmpty)
        #expect(chart.dateTicks.isEmpty)
        #expect(chart.rankTicks.isEmpty)
    }
}
