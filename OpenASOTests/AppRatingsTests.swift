import Foundation
import SwiftData
import Testing
@testable import OpenASO

@MainActor
struct AppRatingsTests {
    // MARK: - All countries together

    @Test
    func theTotalDoesNotFallWhenOnlySomeCountriesWereChecked() {
        // Adding an app looks up all countries, the refresh on the next day only those with keywords.
        let codes = ["us", "gb", "ca", "au", "br", "in", "fr", "de", "es", "nl", "it", "nz", "ch"]
        let ratings = AppRatings(Dictionary(uniqueKeysWithValues: codes.enumerated().map { index, code in
            let first = AppRatings.Check.june(1, count: 1_000 + index, average: 4.5)
            return (code, index < 3 ? [first, .june(2, count: 1_010 + index, average: 4.5)] : [first])
        }))

        #expect(ratings.worldwide.map(\.rating.count) == [13_078, 13_108])
        #expect(ratings.worldwide.allSatisfy { isClose($0.rating.average, 4.5) })
        #expect(ratings.worldwide.map(\.date) == [.june(1), .june(2)])
    }

    @Test
    func aCountryThatArrivesLaterDoesNotMakeTheLineJump() {
        let ratings = AppRatings([
            "us": [.june(1, count: 1_000, average: 4), .june(2, count: 1_001, average: 4), .june(3, count: 1_002, average: 4)],
            "de": [.june(2, count: 500, average: 1), .june(3, count: 498, average: 1)]
        ])

        #expect(ratings.worldwide.map(\.rating.count) == [1_500, 1_501, 1_500])
        // Also not the line of the average.
        #expect(isClose(ratings.worldwide.first?.rating.average, 4_500 / 1_500))
        #expect(isClose(ratings.worldwide.last?.rating.average, (4_008 + 498) / 1_500))
    }

    @Test
    func aCountryKeepsItsLastRatingsUntilTheNextCheck() {
        let ratings = AppRatings([
            "us": [.june(1, count: 100, average: 4), .june(5, count: 140, average: 4)],
            "de": (1...4).map { .june($0, count: $0 * 10, average: 4) }
        ])
        #expect(ratings.worldwide.map(\.rating.count) == [110, 120, 130, 140, 180])
    }

    @Test
    func theAverageCountsEveryRatingOnce() {
        let ratings = AppRatings([
            "us": [.june(1, count: 300, average: 4)],
            "de": [.june(1, count: 100, average: 2)],
            // Without a number or an average it cannot weigh in.
            "fr": [.june(1, count: 50, average: nil)],
            "jp": [.june(1, count: nil, average: 1)]
        ])
        #expect(ratings.worldwide.map(\.rating.count) == [450])
        #expect(isClose(ratings.worldwide.first?.rating.average, 3.5))
    }

    @Test
    func theTotalOfNothingIsEmpty() {
        #expect(AppRatings.empty.worldwide.isEmpty)
        #expect(AppRatings(["us": []]).countries.isEmpty)
        #expect(AppRatings(["us": [.june(1, count: nil, average: 4)]]).worldwide.map(\.rating) == [.init(count: nil, average: nil)])
    }

    // MARK: - One country

    @Test
    func theLastCheckOfADayCounts() {
        let ratings = AppRatings([
            "us": [.june(2, hour: 18, count: 12), .june(1, count: 9), .june(2, hour: 8, count: 10)],
            "de": [.june(2, hour: 9, count: 5)]
        ])
        #expect(ratings.checks(in: "us") == [.june(1, count: 9), .june(2, hour: 18, count: 12)])
        #expect(ratings.checks(in: "fr").isEmpty)
        // The day of the total ends with the last check of any country.
        #expect(ratings.checks(in: nil) == [.june(1, count: 14), .june(2, hour: 18, count: 17)])
    }

    @Test
    func whatACheckDidNotFindStaysAsItWas() {
        let ratings = AppRatings(["us": [
            .june(1, count: 10, average: 4), .june(2, count: 12, average: nil), .june(3, count: nil, average: 3)
        ]])
        #expect(ratings.checks(in: "us").map(\.rating) == [
            .init(count: 10, average: 4), .init(count: 12, average: 4), .init(count: 12, average: 3)
        ])
    }

    @Test
    func zeroStarsAreNoAverage() {
        // The developer started the ratings anew on the second day.
        let ratings = AppRatings(["us": [.june(1, count: 10, average: 4), .june(2, count: 0, average: 0)]])
        #expect(ratings.checks(in: "us").map(\.rating.average) == [4, nil])
        #expect(ratings.worldwide.map(\.rating) == [.init(count: 10, average: 4), .init(count: 0, average: nil)])
        #expect(ratings.counts.isEmpty)
    }

    @Test
    func countriesWithoutRatingsHaveNoCount() {
        let ratings = AppRatings([
            "us": [.june(1, count: 10), .june(2, count: 12)], "de": [.june(1, count: 0)], "jp": [.june(1, count: nil, average: 4)]
        ])
        #expect(ratings.counts == ["us": 12])
    }

    // MARK: - Database

    @Test
    func theLatestRatingsEndTheHistory() {
        let ratings = AppRatings(
            latest: [
                latest("us", .june(3), count: 30),
                latest("de", .june(2), count: 20),
                latest("fr", .june(3), count: 7)
            ],
            history: [
                record("us", .june(1), count: 10),
                record("de", .june(2), count: 20),
                record("de", .june(1), count: 18)
            ]
        )
        #expect(ratings.checks(in: "us").map(\.rating.count) == [10, 30])
        #expect(ratings.checks(in: "de").map(\.rating.count) == [18, 20])
        #expect(ratings.checks(in: "fr") == [.june(3, count: 7)])
    }

    @Test
    func theRatingsOfAnAppComeFromItsArchiveAndItsLatestValues() async throws {
        let modelStore = BackgroundModelStore(modelContainer: try ModelContainerFactory.makeModelContainer(isStoredInMemoryOnly: true))
        let days = [Date.june(1), .june(3)]
        try await modelStore.write { modelContext in
            for appStoreID in Int64(1)...2 {
                modelContext.insert(LatestAppRating(
                    appStoreID: appStoreID, storefront: "us", ratingCount: 30, averageRating: 4, observedAt: days[1]
                ))
                try insertRatings(zip(days, [10, 30]).map { day, count in
                    RatingHistoryRecord(AppDailyRating(
                        appStoreID: appStoreID, storefront: "us", ratingCount: count, averageRating: 4, observedAt: day
                    ))
                }, in: modelContext)
            }
        }
        let model = AppRatingsStore(modelStore: modelStore).ratings(for: 2)
        #expect(model.ratings == nil)
        await model.reload()
        #expect(model.ratings?.checks(in: "us") == [.june(1, count: 10), .june(3, count: 30)])
        #expect(model.ratings?.worldwide.map(\.rating.count) == [10, 30])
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

        let new = AppRatings(["us": [.june(1, count: 2)]])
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
    func theOverviewFollowsTheRatings() async throws {
        let loads = ManualLoads<AppRatings>()
        let model = AppRatingsModel(appStoreID: 1) { try await loads.load() }
        func rows(_ countryCode: String? = nil) -> [String] {
            model.overview(countryCode: countryCode, period: .allTime, today: .june(3)).rows.map(\.id)
        }
        #expect(rows().isEmpty)

        let first = Task { await model.reload() }
        try await eventually { loads.count == 1 }
        loads.finish(0, with: .success(AppRatings(["us": [.june(1, count: 2)], "de": [.june(1, count: 3)]])))
        await first.value
        #expect(rows() == ["de", "us"])
        #expect(rows("us") == ["de", "us"])
        #expect(model.overview(countryCode: "us", period: .allTime, today: .june(3)).count.value == 2)
        #expect(model.overview(countryCode: nil, period: .allTime, today: .june(3)).count.value == 5)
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

    // MARK: - Helpers

    private func latest(_ storefront: String, _ date: Date, count: Int?) -> LatestAppRating {
        LatestAppRating(appStoreID: 1, storefront: storefront, ratingCount: count, averageRating: 4, observedAt: date)
    }

    private func record(_ storefront: String, _ date: Date, count: Int?) -> RatingHistoryRecord {
        RatingHistoryRecord(AppDailyRating(
            appStoreID: 1, storefront: storefront, ratingCount: count, averageRating: 4, observedAt: date
        ))
    }

    private func isClose(_ value: Double?, _ expected: Double) -> Bool {
        value.map { abs($0 - expected) < 1e-9 } ?? false
    }
}

extension Date {
    /// A day of June 2026.
    static func june(_ day: Int, hour: Int = 9) -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 6, day: day, hour: hour)) ?? .distantPast
    }
}

extension AppRatings.Check {
    static func june(_ day: Int, hour: Int = 9, count: Int?, average: Double? = 4) -> AppRatings.Check {
        AppRatings.Check(date: .june(day, hour: hour), rating: .init(count: count, average: average))
    }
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
