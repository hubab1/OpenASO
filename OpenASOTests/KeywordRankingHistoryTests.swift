import Foundation
import SwiftData
import Testing
@testable import OpenASO

@MainActor
struct KeywordRankingHistoryTests {
    // MARK: - Period

    @Test
    func aPeriodStartsAtTheSameTimeOfItsFirstDay() throws {
        let now = ChartCalendar.now
        let start = try #require(Period.last7Days.start(endingAt: now, calendar: ChartCalendar.gmt))
        let row = makeKeywordRow("ai notes", checks: [
            ChartCheck(rank: 30, date: start.addingTimeInterval(-60)),
            ChartCheck(rank: 20, date: start),
            ChartCheck(rank: 10, date: now)
        ])
        #expect(makeHistory(row, .last7Days).points.map(\.rank) == [20, 10])
        #expect(makeHistory(row, .last30Days).points.map(\.rank) == [30, 20, 10])
        #expect(makeHistory(row, .allTime).points.count == 3)
    }

    @Test
    func aPeriodWithoutChecksIsEmpty() {
        let history = makeHistory(makeKeywordRow("ai notes", checks: [
            ChartCheck(rank: 11, date: ChartCalendar.date(year: 2026, month: 11, day: 2))
        ]), .last30Days)
        #expect(history.points.isEmpty)
        #expect(history.figures.isEmpty)
        #expect(history.scale == nil)
        #expect(history.loss == nil)
    }

    // MARK: - Figures

    @Test
    func theSheetSaysTheRankNowAndTheBestAndTheFirstOne() {
        let ranks: [Int?] = [17] + Array(repeating: 18, count: 19) + [16] + Array(repeating: 20, count: 8) + [19]
        let history = makeHistory(makeKeywordRow("ai notes", checks: ChartCheck.daily(ranks)), .last30Days)
        #expect(texts(history.figures) == ["Now #19", "Best #16", "30 days ago #17"])
        #expect(history.loss == nil)
        #expect(history.summary == "Found in 30 of 30 checks")
        #expect(history.scale?.ranks == [16, 17, 18, 19, 20])
    }

    @Test
    func aShortHistorySaysItsFirstDay() {
        let row = makeKeywordRow("ai notes", checks: ChartCheck.daily([9, 8, 4]))
        #expect(texts(makeHistory(row, .last30Days).figures) == ["Now #4", "Best #4", "22 Dec #9"])
        #expect(texts(makeHistory(row, .allTime).figures) == ["Now #4", "Best #4", "22 Dec #9"])
    }

    @Test
    func anOldRankIsNotCalledNow() {
        let checks = [18, 19, 20].map { ChartCheck(rank: $0 - 10, date: ChartCalendar.date($0)) }
        #expect(texts(makeHistory(makeKeywordRow("ai notes", checks: checks), .last30Days).figures)
            == ["20 Dec #10", "Best #8", "18 Dec #8"])
    }

    @Test
    func twoChecksOnOneDayAreToldApart() {
        let row = makeKeywordRow("ai notes", checks: [
            ChartCheck(rank: 9, date: ChartCalendar.date(24, hour: 7)), ChartCheck(rank: 3, date: ChartCalendar.date(24))
        ])
        #expect(texts(makeHistory(row, .last7Days).figures) == ["Now #3", "Best #3", "Today, 07:00 #9"])
    }

    @Test
    func aSingleCheckHasNoFirstRank() {
        let history = makeHistory(makeKeywordRow("ai notes", checks: ChartCheck.daily([5])), .last7Days)
        #expect(texts(history.figures) == ["Now #5", "Best #5"])
        #expect(history.summary == "Found in 1 of 1 check")
    }

    // MARK: - Lost keywords

    @Test
    func aLostKeywordSaysSinceWhen() {
        let ranks: [Int?] = [32, 28, 22] + Array(repeating: nil, count: 10)
        let history = makeHistory(makeKeywordRow("voice to text notes", checks: ChartCheck.daily(ranks)), .last30Days)
        #expect(history.loss == "Not ranked since 15 Dec, was #22 before")
        #expect(texts(history.figures) == ["Now Not ranked", "Best #22", "12 Dec #32"])
        #expect(history.summary == "Found in 3 of 13 checks")
        #expect(history.points.filter { $0.rank == nil }.count == 10)
    }

    @Test
    func theLossCanBeOlderThanThePeriod() {
        let ranks: [Int?] = [22] + Array(repeating: nil, count: 20)
        let history = makeHistory(makeKeywordRow("voice to text notes", checks: ChartCheck.daily(ranks)), .last7Days)
        #expect(history.loss == "Not ranked since 5 Dec, was #22 before")
        #expect(history.scale == nil)
        #expect(texts(history.figures) == ["Now Not ranked", "7 days ago Not ranked"])
        #expect(makeHistory(makeKeywordRow("ai notes", checks: ChartCheck.daily([4, nil])), .last7Days).loss
            == "Not ranked since today, was #4 before")
    }

    @Test
    func aKeywordThatWasNeverFoundWasNotLost() {
        #expect(makeHistory(makeKeywordRow("ai notes", checks: ChartCheck.daily([nil, nil])), .last7Days).loss == nil)
        #expect(makeHistory(makeKeywordRow("ai notes", checks: ChartCheck.daily([4, nil, 6])), .last7Days).loss == nil)
    }

    // MARK: - Uncertain steps

    @Test
    func daysWithoutACheckAreUncertain() {
        let checks = [10, 11, 14, 15].map { ChartCheck(rank: $0, date: ChartCalendar.date($0)) }
        let history = makeHistory(makeKeywordRow("ai notes", checks: checks), .last30Days)
        #expect(history.points.map(\.isUncertain) == [false, false, true, false])
        #expect(history.timeline.end == 14)
    }

    @Test
    func ranksOfTheSearchServiceAreMarkedAndExplained() {
        let page = ChartCheck.daily([11, 11, 12])
        let row = makeKeywordRow("ai notes", platform: .ipad, checks: [
            page[0], ChartCheck(rank: 8, date: page[1].date, source: .iTunesFallback), page[2]
        ])
        let history = makeHistory(row, .last7Days)
        #expect(history.points.map(\.isUncertain) == [false, true, true])
        #expect(history.points.map(\.isFromSearchService) == [false, true, false])
        #expect(texts(history.figures) == ["Now #12", "Best #8*", "22 Dec #11"])
        #expect(history.note == "* From Apple's search service. An iPad can show another order.")
        #expect(makeHistory(makeKeywordRow("ai notes", checks: page), .last7Days).note == nil)
    }

    // MARK: - Chart

    @Test
    func checksWithoutTheAppAreInTheBand() throws {
        let row = makeKeywordRow("ai notes", checks: ChartCheck.daily([4, nil, 30]))
        let history = makeHistory(row, .last7Days)
        let geometry = KeywordRankingHistoryGeometry(history, size: CGSize(width: 800, height: 300))
        let band = try #require(geometry.band)
        let positions = history.points.map(geometry.position)
        #expect(band.contains(positions[1]))
        #expect(positions[0].y < positions[2].y && positions[2].y < band.minY)
        #expect(positions.map(\.x) == geometry.timeline.columns)

        let found = makeHistory(makeKeywordRow("ai notes", checks: ChartCheck.daily([4, 30])), .last7Days)
        #expect(KeywordRankingHistoryGeometry(found, size: CGSize(width: 800, height: 300)).band == nil)
    }

    @Test
    func theLabelOfALostRankCoversNoLine() throws {
        let label = CGSize(width: 90, height: 16)
        // A narrow peak lies below the label, between the last ranks.
        let ranks: [Int?] = Array(repeating: 40, count: 60) + [5] + Array(repeating: 40, count: 4) + [nil, nil]
        let history = makeHistory(makeKeywordRow("ai notes", checks: ChartCheck.daily(ranks)), .last90Days)
        let geometry = KeywordRankingHistoryGeometry(history, size: CGSize(width: 800, height: 300))
        let last = try #require(history.points.last { $0.rank != nil })
        let peak = geometry.position(of: history.points[60])
        #expect(abs(geometry.top(ofLabel: label, at: last.column, above: history.points) - (peak.y - 25)) < 0.01)

        // At the right edge the label moves to the left and still stays above the falling line.
        let falling = makeHistory(makeKeywordRow("ai notes", checks: ChartCheck.daily([1, 100])), .last7Days)
        let wide = KeywordRankingHistoryGeometry(falling, size: CGSize(width: 800, height: 300))
        let left = wide.left(ofLabel: label.width, at: 1)
        #expect(left + label.width == wide.plot.maxX)
        let (start, end) = (wide.position(of: falling.points[0]), wide.position(of: falling.points[1]))
        let crossing = start.y + (end.y - start.y) * (left - start.x) / (end.x - start.x)
        #expect(abs(wide.top(ofLabel: label, at: 1, above: falling.points) - (crossing - 25)) < 0.01)
        #expect(wide.left(ofLabel: label.width, at: 0) == wide.plot.minX)
    }

    private func makeHistory(_ row: KeywordWorkspaceRow, _ period: Period) -> KeywordRankingHistory {
        KeywordRankingHistory(row, period: period, now: ChartCalendar.now, calendar: ChartCalendar.gmt)
    }

    private func texts(_ figures: [KeywordRankingHistory.Figure]) -> [String] {
        figures.map { "\($0.title) \($0.value)" }
    }

    // MARK: - Rows

    @Test
    func trendAccessibilityDescribesEachDirection() {
        #expect(makeWorkspaceRow(ranks: [10]).trendAccessibilityText == "Not enough history to determine a ranking trend.")
        #expect(makeWorkspaceRow(ranks: [10, 5]).trendAccessibilityText == "Up 5 positions.")
        #expect(makeWorkspaceRow(ranks: [5, 6]).trendAccessibilityText == "Down 1 position.")
        #expect(makeWorkspaceRow(ranks: [5, 5]).trendAccessibilityText == "Ranking unchanged.")
    }

    @Test
    func unknownLegacyRankingSourcesDefaultToConservativeFallback() {
        let trackedApp = TrackedApp(
            appStoreID: 100,
            bundleID: "com.example.app",
            name: "Example",
            sellerName: "Example",
            defaultPlatform: .iphone
        )
        let query = KeywordQuery(term: "weather", storefront: "us", platform: .iphone)
        let track = TrackedAppKeyword(
            term: query.term,
            storefront: query.storefront,
            platform: query.platform,
            trackedApp: trackedApp,
            query: query
        )
        let snapshot = TrackedKeywordDailyRanking(
            rank: 3,
            searchedAt: .now,
            source: .appStoreWeb,
            resultCount: 10,
            keywordTrack: track
        )
        let crawl = RankingCrawlRecord(
            keyword: query.term,
            storefront: query.storefront,
            platform: query.platform,
            observedAt: .now,
            source: .appStoreWeb,
            resultCount: 10,
            query: query
        )

        snapshot.sourceRaw = "legacy-unknown-source"
        crawl.sourceRaw = "legacy-unknown-source"

        #expect(snapshot.source == .iTunesFallback)
        #expect(crawl.source == .iTunesFallback)
    }

    private func makeWorkspaceRow(ranks: [Int?]) -> KeywordWorkspaceRow {
        let trackedApp = TrackedApp(
            appStoreID: 100,
            bundleID: "com.example.app",
            name: "Example",
            sellerName: "Example",
            defaultPlatform: .iphone
        )
        let query = KeywordQuery(term: "weather", storefront: "us", platform: .iphone)
        let track = TrackedAppKeyword(
            term: query.term,
            storefront: query.storefront,
            platform: query.platform,
            trackedApp: trackedApp,
            query: query
        )
        let snapshots = ranks.enumerated().map { index, rank in
            makeSummary(
                id: "trend-\(index)",
                rank: rank,
                date: Date(timeIntervalSince1970: TimeInterval(1_900_000_000 + index))
            )
        }
        return KeywordWorkspaceRow(
            track: track,
            storefront: nil,
            metrics: Optional<KeywordDailyMetric>.none,
            latestSnapshot: snapshots.last,
            trendSnapshots: snapshots,
            rankingApps: []
        )
    }
}

private func makeSummary(id: String, rank: Int?, date: Date) -> KeywordRankingCrawlSummary {
    KeywordRankingCrawlSummary(
        id: id,
        rank: rank,
        searchedAt: date,
        source: .appStoreWeb,
        resultCount: 100
    )
}
