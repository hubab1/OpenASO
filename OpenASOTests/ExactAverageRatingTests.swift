import Foundation
import SwiftData
import Testing
@testable import OpenASO

/// An average may only move when somebody rated the app, whatever answer of
/// Apple it comes from.
@MainActor
struct ExactAverageRatingTests {
    /// 2 July 2026, 12:00 UTC
    private let noon = Date(timeIntervalSince1970: 1_782_993_600)

    @Test(arguments: [
        ([81_083, 4_948, 1_627, 902, 2_442], 91_002, 4.7728),
        ([10_494, 1_004, 355, 151, 514], 12_518, 4.66265),
        ([3, 1, 0, 0, 0], 4, 4.75),
    ])
    func starCountsGiveTheAverageOfTheLookup(stars: [Double], total: Int, average: Double) throws {
        let counts = try #require(AppStoreRatingCounts(appStoreDescendingCounts: stars))

        #expect(counts.total == total)
        #expect(counts.average == average)
    }

    @Test
    func anAppWithoutRatingsHasNoAverage() throws {
        let counts = try #require(AppStoreRatingCounts(appStoreDescendingCounts: [0, 0, 0, 0, 0]))
        #expect(counts.total == 0)
        #expect(counts.average == nil)

        let modelContext = try makeModelContext()
        try store(count: 0, average: 0, at: noon, in: modelContext)
        let history = try RatingHistoryStore.fetch(appStoreIDs: [1], in: modelContext)
        #expect(history.map(\.ratingCount) == [0])
        #expect(history.map(\.averageRating) == [nil])
    }

    @Test
    func aPageGivesRoundedStarCountsAndNotItsShortAverage() {
        let html = """
        <script type="application/json" id="serialized-server-data">
        {"ratingAverage":4.8,"totalNumberOfRatings":91002,\
        "ratingCounts":[81083,4948,1626.9999999999998,902.0000000000001,2442]}
        </script>
        """

        #expect(AppStorefrontRatingParser().ratingCounts(in: html) == AppStoreRatingCounts(
            oneStar: 2_442, twoStar: 902, threeStar: 1_627, fourStar: 4_948, fiveStar: 81_083
        ))
    }

    @Test
    func aPageWithoutStarCountsHasNoRatings() {
        let html = """
        <script type="application/ld+json">{"aggregateRating":{"ratingValue":4.8,"reviewCount":91002}}</script>
        <figcaption>4.8 out of 5</figcaption><p>91K Ratings</p>
        """

        #expect(AppStorefrontRatingParser().ratingCounts(in: html) == nil)
    }

    @Test
    func aPageBetweenTwoLookupsDoesNotMoveTheAverage() throws {
        let modelContext = try makeModelContext()
        let counts = try #require(AppStoreRatingCounts(appStoreDescendingCounts: [81_083, 4_948, 1_627, 902, 2_442]))

        try store(count: 91_002, average: 4.7728, at: noon, in: modelContext)
        try store(counts, at: noon.addingTimeInterval(86_400), in: modelContext)
        try store(count: 91_002, average: 4.7728, at: noon.addingTimeInterval(2 * 86_400), in: modelContext)

        let history = try RatingHistoryStore.fetch(appStoreIDs: [1], in: modelContext)
        #expect(history.map(\.averageRating) == [4.7728, 4.7728, 4.7728])
        #expect(history.map(\.ratingCount) == [91_002, 91_002, 91_002])
    }

    @Test
    func aValueWithoutARatingCountReplacesNone() throws {
        let modelContext = try makeModelContext()

        try store(count: 91_002, average: 4.7728, at: noon, in: modelContext)
        try store(count: nil, average: 4.8, at: noon.addingTimeInterval(3_600), in: modelContext)
        try store(count: nil, average: 4.8, at: noon.addingTimeInterval(86_400), in: modelContext)

        let history = try RatingHistoryStore.fetch(appStoreIDs: [1], in: modelContext)
        let latest = try #require(try modelContext.fetch(FetchDescriptor<LatestAppRating>()).first)
        #expect(history.map(\.ratingCount) == [91_002])
        #expect(history.map(\.averageRating) == [4.7728])
        #expect(latest.ratingCount == 91_002)
        #expect(latest.averageRating == 4.7728)
    }

    @Test
    func aRatingCountReplacesAValueWithoutOne() throws {
        let modelContext = try makeModelContext()

        try store(count: nil, average: 4.8, at: noon, in: modelContext)
        try store(count: 91_002, average: 4.7728, at: noon.addingTimeInterval(3_600), in: modelContext)

        let history = try RatingHistoryStore.fetch(appStoreIDs: [1], in: modelContext)
        let latest = try #require(try modelContext.fetch(FetchDescriptor<LatestAppRating>()).first)
        #expect(history.map(\.averageRating) == [4.7728])
        #expect(latest.ratingCount == 91_002)
    }

    @Test
    func roundedAveragesOfOlderVersionsAreReadExactly() throws {
        let modelContext = try makeModelContext()
        try insertRatings([
            makeRoundedRating(day: "2026-07-01", at: noon.addingTimeInterval(-86_400)),
            makeRoundedRating(day: "2026-07-02", at: noon),
        ], in: modelContext)
        try modelContext.save()

        let history = try RatingHistoryStore.fetch(appStoreIDs: [1], in: modelContext)
        let recent = try RatingHistoryStore.recent(appStoreIDs: [1], limitPerApp: 10, in: modelContext)
        let page = try RatingHistoryStore.page(appStoreID: 1, limit: 10, in: modelContext)
        #expect(history.map(\.averageRating) == [4.7728, 4.7728])
        #expect(recent == history)
        #expect(page.records == history)
    }

    /// Before the first refresh after an update the latest rating is still the old one.
    @Test
    func theLatestRatingOfAnOlderVersionDoesNotMoveTheAverage() throws {
        let modelContext = try makeModelContext()
        let days = [
            makeRoundedRating(day: "2026-07-01", at: noon.addingTimeInterval(-86_400)),
            makeRoundedRating(day: "2026-07-02", at: noon),
        ]
        try insertRatings(days, in: modelContext)
        let latest = LatestAppRating(appStoreID: 1, storefront: "us", ratingCount: nil, averageRating: nil)
        days[1].apply(to: latest, storeApp: nil)
        modelContext.insert(latest)
        try modelContext.save()

        let ratings = try AppRatings.load(appStoreID: 1, in: modelContext)
        #expect(latest.averageRating == 4.8)
        #expect(ratings.checks(in: "us").map(\.rating.average) == [4.7728, 4.7728])
    }

    private func makeModelContext() throws -> ModelContext {
        ModelContext(try ModelContainerFactory.makeModelContainer(isStoredInMemoryOnly: true))
    }

    private func store(_ counts: AppStoreRatingCounts, at date: Date, in modelContext: ModelContext) throws {
        try store(count: counts.total, average: counts.average, counts: counts, at: date, in: modelContext)
    }

    private func store(
        count: Int?,
        average: Double?,
        counts: AppStoreRatingCounts? = nil,
        at date: Date,
        in modelContext: ModelContext
    ) throws {
        let result = AppStorefrontRatingResult(
            appStoreID: 1,
            storefront: "us",
            ratingCount: count,
            averageRating: average,
            ratingCounts: counts,
            observedAt: date,
            source: counts == nil ? .iTunesSearch : .appStorePage
        )
        try RatingHistoryStore.ingest([.init(result)], storeApps: [:], in: modelContext)
        try modelContext.save()
    }

    /// A day as it was stored with the page's own average.
    private func makeRoundedRating(day: String, at date: Date) -> RatingHistoryRecord {
        RatingHistoryRecord(AppDailyRating(
            appStoreID: 1,
            storefront: "us",
            ratingCount: 91_002,
            averageRating: 4.8,
            oneStarRatingCount: 2_442,
            twoStarRatingCount: 902,
            threeStarRatingCount: 1_627,
            fourStarRatingCount: 4_948,
            fiveStarRatingCount: 81_083,
            ratingDate: day,
            observedAt: date,
            source: .appStorePage
        ))
    }
}
