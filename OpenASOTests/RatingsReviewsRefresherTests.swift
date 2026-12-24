import Foundation
import SwiftData
import Testing
@testable import OpenASO

/// Refreshes of ratings and reviews through the whole app, with a fake App Store.
@MainActor
struct RatingsReviewsRefresherTests {
    private nonisolated static let allCountries = RatingsRefreshFixture.allCountries

    // MARK: - Order

    @Test
    func aNewKeywordIsCheckedWhileAllCountriesAreLoading() async throws {
        let store = FakeAppStore.apps(1...1)
        let fixture = try await RatingsRefreshFixture(store: store)
        await store.pause(afterLookups: 30)
        let long = Task { try await fixture.refresh(.countries(Set(Self.allCountries))) }
        try await waitUntil { await store.lookups.count > 30 }
        let searchCount = await store.searchCount

        let service = try #require(fixture.services.appDetailRefreshService)
        let keyword = try #require(try await fixture.requests(.keywords(["1::meeting notes::us::iphone"])).first)
        var isChecked = false
        let short = Task {
            let result = await service.refresh(keyword)
            isChecked = true
            return result
        }
        // It waits for the next country, or already went first.
        try await eventually { isChecked || fixture.services.refreshProgressStore.pendingAppRefreshCount == 1 }
        await store.pause(afterLookups: 40)
        await store.resumePaused()

        // Fewer than half of the countries were looked up by then.
        let result = await short.value
        #expect(!result.wasCancelled)
        #expect(result.keywordOutcomes.count == 1)
        #expect(await store.searchCount > searchCount)
        #expect(await store.lookups.count < 45)
        #expect(try await fixture.ratings().count < 45)

        await store.resume()
        let results = try await long.value
        #expect(results.first?.firstError == nil)
        #expect(results.first?.ratingOutcomes.count == Self.allCountries.count)
        // Every country was asked for and saved once.
        #expect(await store.lookups.sorted() == Self.allCountries.sorted())
        #expect(try await fixture.ratings().count == Self.allCountries.count)
        #expect(try await recordCount(fixture) == Self.allCountries.count)
        #expect(!fixture.services.refreshProgressStore.isRefreshRunning)
        #expect(fixture.services.refreshProgressStore.pendingAppRefreshCount == 0)
    }

    @Test(arguments: [
        AppDetailManualRefreshScope.app, .allCountries, .countries(Set(RatingsRefreshFixture.allCountries)), .allApps,
    ])
    func everyRefreshCanBeStopped(scope: AppDetailManualRefreshScope) async throws {
        let store = FakeAppStore.apps(1...2)
        let fixture = try await RatingsRefreshFixture(apps: 1...2, store: store)
        await store.pause(afterLookups: 0)
        let task = Task { try await fixture.refresh(scope) }
        try await waitUntil { await !store.lookups.isEmpty }
        let lookupCount = await store.lookups.count
        task.cancel()
        await store.resume()
        let results = try await task.value
        #expect(results.last?.wasCancelled == true)
        #expect(results.allSatisfy { $0.firstError == nil })
        #expect(await store.lookups.count <= max(lookupCount, 4))
        #expect(!fixture.services.refreshProgressStore.isRefreshRunning)
        #expect(fixture.services.refreshProgressStore.pendingAppRefreshCount == 0)

        // The next one works.
        #expect(try await fixture.refresh(.app).first?.wasCancelled == false)
    }

    // MARK: - Ratings

    @Test
    func eachCountryIsSavedAsSoonAsItIsThere() async throws {
        let store = FakeAppStore.apps(1...1)
        let fixture = try await RatingsRefreshFixture(store: store)
        await store.pause(afterLookups: 20)
        let task = Task { try await fixture.refresh(.countries(Set(Self.allCountries))) }
        try await waitUntil { try await fixture.ratings().count == 20 }
        // Stopping keeps them, and the page offers the others.
        task.cancel()
        await store.resume()
        _ = try await task.value
        #expect(try await fixture.ratings().count == 20)
        #expect(fixture.log.download(of: 1)?.checkedCountries.count == 20)
    }

    @Test
    func aCountryWithoutAnAnswerKeepsItsNumberAndItsDate() async throws {
        let store = FakeAppStore.apps(1...2)
        let fixture = try await RatingsRefreshFixture(apps: 1...2, keywordCountries: ["us", "de"], store: store)
        try await fixture.refresh(.allApps)
        let date = try await checkDate(of: "de", fixture)
        await store.setRatings(250, of: 1, in: "de")
        await store.setRatings(250, of: 1, in: "us")
        await store.fail(countries: ["de"])

        let results = try await fixture.refresh(.allApps)

        #expect(results.contains { $0.firstError != nil })
        #expect(try await fixture.ratings()["us"] == 250)
        #expect(try await fixture.ratings()["de"] == 100)
        #expect(try await checkDate(of: "de", fixture) == date)
    }

    @Test
    func aCountryThatFailsIsNoProblemOfAnAppWithoutRatingsThere() async throws {
        let store = FakeAppStore(ratings: ["us": [1: 10, 2: 10], "fr": [1: 10]])
        let fixture = try await RatingsRefreshFixture(apps: 1...2, store: store)
        for country in ["us", "fr"] { try await fixture.refresh(.country(country)) }
        await store.fail(countries: ["fr"])

        let results = try await fixture.refreshAtNight()

        #expect(results.map { $0.ratingOutcomes.count { $0.error != nil } } == [1, 0])
    }

    @Test
    func offlineTheRefreshAsksOnlyAFewTimes() async throws {
        let store = FakeAppStore.apps(1...1)
        let fixture = try await RatingsRefreshFixture(keywordCountries: [], store: store)
        await store.fail(isOffline: true)
        let result = try #require(try await fixture.refresh(.countries(Set(Self.allCountries))).first)
        #expect(result.firstError?.isOffline == true)
        #expect(await store.requestCount <= 5)
        #expect(fixture.log.download(of: 1)?.checkedCountries.isEmpty != false)
    }

    @Test
    func anAppThatWasDeletedDuringTheRunStaysDeleted() async throws {
        let store = FakeAppStore.apps(1...2)
        let fixture = try await RatingsRefreshFixture(apps: 1...2, store: store)
        let requests = try await fixture.requests(.allApps)
        try await fixture.modelStore.write { modelContext in
            for app in try modelContext.fetch(FetchDescriptor<TrackedApp>(predicate: #Predicate { $0.appStoreID == 2 })) {
                modelContext.delete(app)
            }
            for app in try modelContext.fetch(FetchDescriptor<StoreApp>(predicate: #Predicate { $0.appStoreID == 2 })) {
                modelContext.delete(app)
            }
        }
        let service = try #require(fixture.services.appDetailRefreshService)
        for request in requests where request.refreshRatings && request.app.appStoreID == 1 {
            #expect(await service.refresh(request).firstError == nil)
        }
        #expect(try await fixture.ratings(of: 1)["us"] == 100)
        #expect(try await fixture.ratings(of: 2).isEmpty)
    }

    // MARK: - Reviews

    @Test
    func aDownloadThatFailedGoesOnWhereItStopped() async throws {
        let store = FakeAppStore(ratings: ["us": [1: 400]], reviews: ["us": [1: 230]])
        let fixture = try await RatingsRefreshFixture(store: store)
        await store.fail(reviewPages: ["us": 3])
        let failed = try #require(try await fixture.refresh(.app).first)
        #expect(failed.reviewOutcomes.first?.error != nil)
        #expect(try await fixture.reviews() == ["us": 100])
        #expect(fixture.log.download(of: 1)?.reviews["us"]?.lacksOlderReviews == true)

        // Meanwhile two people wrote a review.
        await store.setReviews(232, of: 1, in: "us")
        await store.fail()
        await store.resetCounts()
        try await fixture.refresh(.countries(["us"]))

        #expect(try await fixture.reviews() == ["us": 232])
        #expect(await store.reviewPages == ["us 1 page 1", "us 1 page 3", "us 1 page 4", "us 1 page 5"])
        #expect(fixture.log.download(of: 1)?.reviews["us"]?.lacksOlderReviews == false)

        await store.resetCounts()
        try await fixture.refresh(.app)
        #expect(await store.reviewPages == ["us 1 page 1"])
    }

    /// The first download, and one of many new reviews after everything was loaded.
    @Test(arguments: [0, 60], 1...4)
    func aDownloadThatWasStoppedIsCompletedLater(earlierCount: Int, stopsAtPage: Int) async throws {
        let store = FakeAppStore(ratings: ["us": [1: 100]], reviews: ["us": [1: earlierCount]])
        let fixture = try await RatingsRefreshFixture(store: store)
        if earlierCount > 0 { try await fixture.refresh(.app) }
        await store.setRatings(400, of: 1, in: "us")
        await store.setReviews(280, of: 1, in: "us")
        await store.resetCounts()

        let task = Task { try await fixture.refresh(.app) }
        try await waitUntil { await store.reviewPages.count >= stopsAtPage }
        task.cancel()
        _ = try? await task.value

        try await fixture.refresh(.app)
        #expect(try await fixture.reviews() == ["us": 280])
        #expect(fixture.log.download(of: 1)?.reviews["us"]?.nextPage == nil)
    }

    @Test
    func refreshingOnlyTheRatingsLeavesTheKeywordsAlone() async throws {
        let store = FakeAppStore.apps(1...1)
        let fixture = try await RatingsRefreshFixture(store: store)
        let requests = try await fixture.requests(.ratingsOfAllCountries)
        #expect(requests.count == 1)
        #expect(requests.allSatisfy { $0.trackIdentityKeys.isEmpty })

        try await fixture.refresh(.ratingsOfAllCountries)
        #expect(try await fixture.ratings().count == Self.allCountries.count)
        #expect(await store.searchCount == 0)
    }

    @Test
    func theDownloadEndsWithTheTenthPage() async throws {
        let store = FakeAppStore(ratings: ["us": [1: 9_000]], reviews: ["us": [1: 700]])
        let fixture = try await RatingsRefreshFixture(store: store)
        let result = try #require(try await fixture.refresh(.app).first)
        #expect(result.firstError == nil)
        #expect(await store.reviewPages == (1...10).map { "us 1 page \($0)" })
        #expect(try await fixture.reviews() == ["us": 500])
        #expect(fixture.log.download(of: 1)?.reviews["us"]?.nextPage == nil)
    }

    @Test
    func anEarlierVersionThatStoppedTooSoonIsCompleted() async throws {
        let store = FakeAppStore(
            ratings: Dictionary(uniqueKeysWithValues: Self.allCountries.map { ($0, [1: 400]) }), reviews: ["us": [1: 230]]
        )
        let fixture = try await RatingsRefreshFixture(store: store)
        // It stored the ratings of all countries, and the newest two pages of reviews.
        await store.fail(reviewPages: ["us": 3])
        try await fixture.refresh(.allCountries)
        fixture.log.update(1) { $0 = RatingsDownload(
            assumedFrom: Dictionary(uniqueKeysWithValues: Self.allCountries.map { ($0, 400) }), allCountries: Set(Self.allCountries)
        ) }
        await store.fail()

        try await fixture.refresh(.app)

        #expect(try await fixture.reviews()["us"] == 230)
        #expect(fixture.log.download(of: 1)?.reviews["us"] == ReviewDownload(ratingCount: 400))
    }

    @Test
    func reviewsAreOnlyLoadedWhereThereAreNewRatings() async throws {
        let store = FakeAppStore(
            ratings: ["us": [1: 10], "de": [1: 20], "fr": [1: 30]], reviews: ["us": [1: 1], "de": [1: 2], "fr": [1: 3]]
        )
        let fixture = try await RatingsRefreshFixture(store: store)
        try await fixture.refresh(.countries(["us", "de", "fr", "jp"]))
        #expect(await store.reviewPages == ["fr 1 page 1", "de 1 page 1", "us 1 page 1"])
        #expect(try await fixture.reviews() == ["us": 1, "de": 2, "fr": 3])

        await store.resetCounts()
        await store.setRatings(21, of: 1, in: "de")
        await store.setRatings(29, of: 1, in: "fr")
        try await fixture.refreshAtNight()
        #expect(await store.reviewPages == ["de 1 page 1", "us 1 page 1"])
    }

    // MARK: - Apple Ads

    @Test
    func aNightWithoutAppleAdsIsASuccess() async throws {
        let fixture = try await RatingsRefreshFixture(store: .apps(1...1))
        #expect(!fixture.services.hasAppleAdsPopularityConnection)
        let result = try #require(try await fixture.refreshAtNight().first)
        #expect(result.firstError == nil)
        #expect(result.keywordOutcomes.map(\.error) == [nil])
        #expect(result.ratingOutcomes.allSatisfy { $0.error == nil })
    }

    @Test
    func anExpiredSignInIsOneProblemOfTheNight() async throws {
        let fixture = try await RatingsRefreshFixture(apps: 1...3, keywordCountries: ["us", "de"], store: .apps(1...3))
        let session = AppleAdsWebSession(cookieHeader: "XSRF-TOKEN-CM=token", xsrfToken: "token", updatedAt: .now)
        try fixture.services.appleAdsWebSessionStore.save(session)
        fixture.services.appleAdsWebSessionStore.markReconnectRequired(for: session)

        let results = try await fixture.refreshAtNight()

        #expect(results.count == 3)
        #expect(results.count { $0.firstError != nil } == 1)
        #expect(results.flatMap(\.keywordOutcomes).allSatisfy { $0.error == nil })
    }

    // MARK: - Helpers

    private func waitUntil(_ condition: () async throws -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(20)
        while try await !condition() {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    /// How many ratings the history has.
    private func recordCount(_ fixture: RatingsRefreshFixture) async throws -> Int {
        try await fixture.modelStore.read { modelContext in
            try modelContext.fetch(FetchDescriptor<RatingHistoryChunk>()).reduce(0) { $0 + $1.recordCount }
        }
    }

    private func checkDate(of country: String, _ fixture: RatingsRefreshFixture) async throws -> Date {
        try await fixture.modelStore.read { modelContext in
            let ratings = try modelContext.fetch(FetchDescriptor<LatestAppRating>(
                predicate: #Predicate { $0.appStoreID == 1 && $0.storefront == country }
            ))
            return try #require(ratings.first).observedAt
        }
    }
}
