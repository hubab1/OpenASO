import Testing
@testable import OpenASO

/// Apple answers about twenty requests a minute, so every kind of refresh has its limit.
@MainActor
struct RefreshRequestCountTests {
    /// Each app has ratings in 60 countries, 20 reviews in each of them and keywords in three.
    private func makeFixture(apps: Int64) async throws -> RatingsRefreshFixture {
        try await RatingsRefreshFixture(apps: 1...apps, keywordCountries: ["us", "de", "jp"], store: .apps(1...apps))
    }

    /// Checks the requests since the last call.
    private func expect(
        _ fixture: RatingsRefreshFixture, lookups: Int, reviewPages: Int, sourceLocation: SourceLocation = #_sourceLocation
    ) async {
        #expect(await fixture.store.lookups.count == lookups, sourceLocation: sourceLocation)
        #expect(await fixture.store.reviewPages.count == reviewPages, sourceLocation: sourceLocation)
        await fixture.store.resetCounts()
    }

    @Test
    func aNewAppNeedsTwoRequests() async throws {
        let fixture = try await makeFixture(apps: 1)
        await fixture.services.refreshNewApps([try await fixture.snapshot()], storefrontCode: "us")?.value
        await expect(fixture, lookups: 1, reviewPages: 1)
        #expect(try await fixture.ratings() == ["us": 100])
    }

    @Test
    func tenNewAppsShareTheLookup() async throws {
        let fixture = try await makeFixture(apps: 10)
        var apps: [AppDetailRefreshAppSnapshot] = []
        for id in Int64(1)...10 { apps.append(try await fixture.snapshot(id)) }
        await fixture.services.refreshNewApps(apps, storefrontCode: "us")?.value
        #expect(await fixture.store.lookupSizes == [10])
        await expect(fixture, lookups: 1, reviewPages: 10)
        #expect(try await fixture.ratings(of: 10) == ["us": 100])
    }

    @Test
    func refreshOnlyLooksAtTheCountriesWithKeywordsAndTheOneOnScreen() async throws {
        let fixture = try await makeFixture(apps: 1)
        for _ in 0..<2 {
            try await fixture.refresh(.app)
            await expect(fixture, lookups: 3, reviewPages: 3)
        }
        try await fixture.refresh(.app, shownCountry: "fr")
        await expect(fixture, lookups: 4, reviewPages: 4)
        try await fixture.refresh(.keywords(["1::meeting notes::us::iphone"]))
        await expect(fixture, lookups: 0, reviewPages: 0)
    }

    @Test
    func allCountriesOfOneApp() async throws {
        let fixture = try await makeFixture(apps: 1)
        let countryCount = RatingsRefreshFixture.allCountries.count
        try await fixture.refresh(.allCountries)
        await expect(fixture, lookups: countryCount, reviewPages: 40)
        // The 20 countries that were left out, and the three with keywords.
        try await fixture.refresh(.allCountries)
        await expect(fixture, lookups: countryCount, reviewPages: 23)
        try await fixture.refresh(.allCountries)
        await expect(fixture, lookups: countryCount, reviewPages: 3)
    }

    /// The lookups stay the same whatever the number of apps.
    @Test(arguments: [Int64(1), 10])
    func anOrdinaryNightAndRefreshAllApps(appCount: Int64) async throws {
        let fixture = try await makeFixture(apps: appCount)
        try await fixture.refresh(.allCountries)
        for _ in 0..<2 { try await fixture.refresh(.allApps) }
        await fixture.store.resetCounts()

        try await fixture.refreshAtNight()
        await expect(fixture, lookups: 60, reviewPages: Int(appCount) * 3)
        try await fixture.refresh(.allApps)
        await expect(fixture, lookups: 60, reviewPages: Int(appCount) * 3)

        // A new rating in one more country costs one page.
        await fixture.store.setRatings(101, of: appCount, in: "fr")
        await fixture.store.setReviews(21, of: appCount, in: "fr")
        try await fixture.refreshAtNight()
        await expect(fixture, lookups: 60, reviewPages: Int(appCount) * 3 + 1)
        #expect(try await fixture.reviews(of: appCount)["fr"] == 21)
    }

    @Test
    func twoHundredAppsFitInOneLookup() async throws {
        let store = FakeAppStore.apps(1...201)
        let service = AppStorefrontRatingService(httpClient: store)
        try await service.checkRatings(of: Array(1...200), in: ["us"]) { @MainActor country in
            #expect(country.outcomes.values.allSatisfy { $0.result?.ratingCount == 100 })
        }
        #expect(await store.lookupSizes == [200])
        try await service.checkRatings(of: Array(1...201), in: ["us"]) { @MainActor country in
            #expect(country.outcomes.count == 201)
        }
        #expect(await store.lookupSizes == [200, 200, 1])
    }
}
