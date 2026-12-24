import Foundation
import SwiftData
import Testing
@testable import OpenASO

@MainActor
struct AppRatingsTests {
    // MARK: - Page

    @Test
    func theTotalsCountEveryRatingOnceAndCompareWithTheCheckBefore() throws {
        let ratings = AppRatings(
            latest: [
                makeLatest("de", count: 100, average: 5),
                makeLatest("fr", count: 200, average: 1),
                makeLatest("it", count: 0, average: nil),
                makeLatest("jp", count: nil, average: 4.5),
                makeLatest("us", count: 300, average: 4)
            ],
            history: [
                makeRecord("us", "2026-06-01", count: 100, average: 1),
                makeRecord("us", "2026-06-03", count: 300, average: 4),
                makeRecord("us", "2026-06-02", count: 200, average: 3),
                makeRecord("de", "2026-05-20", count: 90, average: 4.5),
                makeRecord("fr", "2026-06-03", count: 200, average: 1)
            ]
        )

        let page = RatingsDashboardModel(ratings, storefront: .all, searchText: "")
        #expect(page.rows.map(\.storefront) == ["us", "fr", "de", "jp"])
        #expect(page.rows.map(\.ratingCount) == [300, 200, 100, nil])
        #expect(page.rows.map(\.ratingCountTrend) == [100, nil, 10, nil])
        #expect(page.rows.map(\.averageRating) == [4, 1, 5, 4.5])
        #expect(page.rows.map(\.averageRatingTrend) == [1, nil, 0.5, nil])
        // (300 * 4 + 200 * 1 + 100 * 5) / 600
        #expect(page.ratingCount == 600)
        #expect(isClose(page.averageRating, 1_900 / 600))
        // Without France: (300 * 4 + 100 * 5) / 400 - (200 * 3 + 90 * 4.5) / 290
        #expect(page.ratingCountTrend == 110)
        #expect(isClose(page.averageRatingTrend, 4.25 - 1_005 / 290))
    }

    @Test
    func aCountryOrASearchLeavesTheOthersOut() {
        let ratings = AppRatings(
            latest: [
                makeLatest("de", count: 100, average: 5), makeLatest("us", count: 300, average: 4),
                makeLatest("ru", count: 20, average: 2)
            ],
            history: [makeRecord("de", "2026-06-01", count: 70, average: 4)]
        )
        func page(_ storefront: StorefrontFilter = .all, _ searchText: String = "") -> RatingsDashboardModel {
            RatingsDashboardModel(ratings, storefront: storefront, searchText: searchText)
        }

        let germany = page(.storefront(code: "de", title: "🇩🇪 Germany"))
        #expect(germany.rows.map(\.title) == ["Germany"])
        #expect(germany.ratingCount == 100)
        #expect(germany.ratingCountTrend == 30)
        #expect(germany.averageRatingTrend == 1)
        #expect(page(.all, " GERM ").rows == germany.rows)
        #expect(page(.all, "us").rows.map(\.storefront) == ["us", "ru"])

        let nothing = page(.storefront(code: "fr", title: "🇫🇷 France"))
        #expect(nothing.rows.isEmpty)
        #expect(nothing.ratingCount == 0)
        #expect(nothing.ratingCountTrend == nil)
        #expect(nothing.averageRating == nil)
        #expect(nothing.averageRatingTrend == nil)
    }

    @Test
    func anEarlierCheckOfTheSameDayIsAlsoABeforeValue() {
        let noon = Date(timeIntervalSince1970: 1_780_000_000)
        func previous(_ history: [RatingHistoryRecord]) -> AppRatings.Rating? {
            AppRatings(
                latest: [makeLatest("us", count: 300, average: 4, on: "2026-06-03", at: noon)], history: history
            ).countries["us"]?.previous
        }
        let morning = makeRecord("us", "2026-06-03", count: 290, average: 3, at: noon.addingTimeInterval(-3_600))
        let same = makeRecord("us", "2026-06-03", count: 300, average: 4, at: noon)
        let dayBefore = makeRecord("us", "2026-06-02", count: 200, average: 2, at: noon.addingTimeInterval(-86_400))

        #expect(previous([dayBefore, morning])?.count == 290)
        #expect(previous([dayBefore, same])?.count == 200)
        #expect(previous([same]) == nil)
        #expect(previous([]) == nil)
    }

    // MARK: - History

    @Test
    func theHistoryOfAllCountriesAddsUpEachDay() {
        let ratings = AppRatings(latest: [], history: [
            makeRecord("us", "2026-06-02", count: 300, average: 4),
            makeRecord("de", "2026-06-02", count: 100, average: 2),
            makeRecord("fr", "2026-06-02", count: 50, average: nil),
            makeRecord("us", "2026-06-01", count: 200, average: 3),
            makeRecord("de", "2026-05-31", count: 0, average: 0)
        ])

        let counts = ratings.history(of: .ratingCount, in: .all)
        #expect(counts.map(\.value) == [200, 450])
        #expect(counts.map(\.date) == [noon(6, 1), noon(6, 2)])
        #expect(ratings.history(of: .averageRating, in: .all).map(\.value) == [3, 3.5])

        let germany = StorefrontFilter.storefront(code: "de", title: "🇩🇪 Germany")
        #expect(ratings.history(of: .ratingCount, in: germany).map(\.value) == [0, 100])
        #expect(ratings.history(of: .averageRating, in: germany).map(\.date) == [noon(5, 31), noon(6, 2)])
        #expect(ratings.history(of: .ratingCount, in: .storefront(code: "jp", title: "🇯🇵 Japan")).isEmpty)
    }

    @Test
    func theRatingsOfAnAppComeFromItsArchiveAndItsLatestValues() async throws {
        let modelStore = BackgroundModelStore(modelContainer: try ModelContainerFactory.makeModelContainer(isStoredInMemoryOnly: true))
        try await modelStore.write { modelContext in
            for appStoreID in Int64(1)...2 {
                modelContext.insert(LatestAppRating(
                    appStoreID: appStoreID, storefront: "us", ratingCount: 30, averageRating: 4, ratingDate: "2026-06-03"
                ))
                try insertRatings([("2026-06-01", 10), ("2026-06-03", 30)].map { day, count in
                    RatingHistoryRecord(AppDailyRating(
                        appStoreID: appStoreID, storefront: "us", ratingCount: count, averageRating: 4, ratingDate: day
                    ))
                }, in: modelContext)
            }
        }
        let model = AppRatingsStore(modelStore: modelStore).ratings(for: 2)
        #expect(model.ratings == nil)
        await model.reload()
        #expect(model.ratings?.countries["us"]?.previous?.count == 10)
        #expect(model.ratings?.history(of: .ratingCount, in: .all).map(\.value) == [10, 30])
    }

    // MARK: - Chart

    @Test
    func theChartEndsAboveTheHighestValue() throws {
        let history = makeHistory(days: 3) { Double(850 + $0 * 10) }
        let counts = try #require(RatingsHistoryChart(history, metric: .ratingCount, timeFrame: .lastMonth))
        #expect(counts.points == history)
        #expect(counts.valueTicks.map(\.value) == [0, 250, 500, 750, 1_000])
        #expect(counts.valueTicks.map(\.label).prefix(2) == ["0", "250"])

        func values(_ metric: RatingsMetric, _ value: Double) -> ClosedRange<Double>? {
            RatingsHistoryChart(makeHistory(days: 1) { _ in value }, metric: metric, timeFrame: .lastMonth)?.values
        }
        #expect(values(.ratingCount, 0) == 0...100)
        #expect(values(.ratingCount, 1_001) == 0...2_000)
        #expect(values(.ratingCount, 2_000) == 0...2_000)
        #expect(values(.averageRating, 4.5) == 3.5...5)
        #expect(values(.averageRating, 0.5) == 0...1.5)
        #expect(RatingsHistoryChart([], metric: .ratingCount, timeFrame: .lastMonth) == nil)
    }

    @Test
    func theChartBeginsWithTheTimeFrameOrTheFirstValue() throws {
        let history = makeHistory(days: 400) { Double($0) }
        let last = try #require(history.last?.date)

        let week = try #require(RatingsHistoryChart(history, metric: .ratingCount, timeFrame: .last7Days))
        #expect(week.points == history.suffix(8))
        // Days begin at midnight, and the last value gets a line of its own only on another day.
        #expect(week.dateTicks.map(\.date) == (0...7).map { startOfDay(last, minus: 7 - $0) })

        let month = try #require(RatingsHistoryChart(history, metric: .ratingCount, timeFrame: .lastMonth))
        #expect(month.dateTicks.last?.date == last)
        #expect(zip(month.dateTicks, month.dateTicks.dropFirst()).dropLast().allSatisfy {
            Calendar.current.dateComponents([.day], from: $0.date, to: $1.date).day == 7
        })

        let short = try #require(RatingsHistoryChart(history.suffix(3), metric: .ratingCount, timeFrame: .lastYear))
        #expect(short.points.count == 3)
        #expect(short.dates == history[397].date...last)
    }

    // MARK: - Loading

    @Test
    func theLoadThatStartedLastWins() async throws {
        let loads = ManualLoads<AppRatings>()
        let model = AppRatingsModel(appStoreID: 1) { try await loads.load() }
        let first = Task { await model.reload() }
        try await eventually { loads.count == 1 }
        let second = Task { await model.reload() }
        try await eventually { loads.count == 2 }

        let new = AppRatings(latest: [makeLatest("us", count: 2, average: 4)], history: [])
        loads.finish(1, with: .success(new))
        await second.value
        loads.finish(0, with: .success(.empty))
        await first.value
        #expect(model.ratings == new)

        let third = Task { await model.reload() }
        try await eventually { loads.count == 3 }
        loads.finish(2, with: .failure(OpenASOError.providerUnavailable("No database.")))
        await third.value
        #expect(model.loadError != nil)
        #expect(model.ratings == new)
    }

    @Test
    func anOlderLoadCannotHideANewerError() async throws {
        let loads = ManualLoads<AppRatings>()
        let model = AppRatingsModel(appStoreID: 1) { try await loads.load() }
        let older = Task { await model.reload() }
        try await eventually { loads.count == 1 }
        let newer = Task { await model.reload() }
        try await eventually { loads.count == 2 }

        loads.finish(1, with: .failure(OpenASOError.providerUnavailable("No database.")))
        await newer.value
        loads.finish(0, with: .success(.empty))
        await older.value
        #expect(model.ratings == .empty)
        #expect(model.loadError != nil)
    }

    @Test
    func theStoreKeepsTheRatingsOfTheLastApps() async throws {
        let store = AppRatingsStore(modelStore: nil)
        let first = store.ratings(for: 1)
        for appStoreID in Int64(2)...8 { _ = store.ratings(for: appStoreID) }
        #expect(store.ratings(for: 1) === first)
        for appStoreID in Int64(2)...9 { _ = store.ratings(for: appStoreID) }
        #expect(store.ratings(for: 1) !== first)

        await first.reload()
        #expect(first.ratings == nil)
        #expect(first.loadError != nil)
    }

    private func isClose(_ value: Double?, _ expected: Double) -> Bool {
        value.map { abs($0 - expected) < 1e-9 } ?? false
    }

    private func noon(_ month: Int, _ day: Int) -> Date? {
        Calendar.current.date(from: DateComponents(year: 2026, month: month, day: day, hour: 12))
    }

    private func startOfDay(_ date: Date, minus days: Int) -> Date? {
        Calendar.current.date(byAdding: .day, value: -days, to: Calendar.current.startOfDay(for: date))
    }

    /// One value a day at noon. The first one has number 0.
    private func makeHistory(days: Int, value: (Int) -> Double) -> [RatingHistoryPoint] {
        (0..<days).compactMap { day in
            Calendar.current.date(from: DateComponents(year: 2025, month: 1, day: 1 + day, hour: 12)).map {
                RatingHistoryPoint(date: $0, value: value(day))
            }
        }
    }
}

private func makeLatest(
    _ storefront: String, count: Int?, average: Double?, on ratingDate: String = "2026-06-03", at date: Date = .distantPast
) -> LatestAppRating {
    LatestAppRating(
        appStoreID: 1, storefront: storefront, ratingCount: count, averageRating: average,
        ratingDate: ratingDate, observedAt: date
    )
}

private func makeRecord(
    _ storefront: String, _ ratingDate: String, count: Int?, average: Double?, at date: Date = .distantPast
) -> RatingHistoryRecord {
    RatingHistoryRecord(AppDailyRating(
        appStoreID: 1, storefront: storefront, ratingCount: count, averageRating: average,
        ratingDate: ratingDate, observedAt: date
    ))
}

/// Loads that end when a test says so.
@MainActor
final class ManualLoads<Value: Sendable> {
    private var continuations: [CheckedContinuation<Value, any Error>] = []

    var count: Int { continuations.count }

    func load() async throws -> Value {
        try await withCheckedThrowingContinuation { continuations.append($0) }
    }

    func finish(_ index: Int, with result: Result<Value, any Error>) {
        continuations[index].resume(with: result)
    }
}
