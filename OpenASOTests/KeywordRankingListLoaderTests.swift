import Foundation
import SwiftData
import Testing
@testable import OpenASO

@MainActor
struct KeywordRankingListLoaderTests {
    @Test
    func productionDataSourceLoadsRealRankingAndEnrichmentJoins() async throws {
        let container = try makeInMemoryContainer()
        let modelContext = ModelContext(container)
        let appStoreID: Int64 = 10_001
        // Only the ratings of the last 30 days count.
        let observedAt = Date.now
        let query = KeywordQuery(term: "focus", storefront: "us", platform: .iphone)
        let crawl = RankingCrawlRecord(
            keyword: query.term,
            storefront: query.storefront,
            platform: query.platform,
            observedAt: observedAt,
            source: .appStoreWeb,
            resultCount: 300,
            query: query
        )
        try addRankedApp(
            position: 1,
            appStoreID: appStoreID,
            bundleID: "com.example.focus",
            name: "Ranking Name",
            subtitle: "Ranking Subtitle",
            sellerName: "Ranking Seller",
            to: crawl,
            in: modelContext
        )
        let storeApp = StoreApp(
            appStoreID: appStoreID,
            bundleID: "com.example.focus",
            name: "Catalog Name",
            subtitle: "Catalog Subtitle",
            sellerName: "Catalog Seller",
            iconURLString: "https://example.com/icon.png",
            supportedLanguageCodes: ["en", "fr"],
            supportedLanguageCodesSource: .appStoreWeb,
            supportedLanguageCodesFetchedAt: observedAt,
            defaultPlatform: .iphone
        )
        let metadata = AppStorefrontMetadata(
            appStoreID: appStoreID,
            storefront: "us",
            defaultPlatform: .iphone,
            name: "Localized Name",
            subtitle: "Localized Subtitle",
            sellerName: "Localized Seller",
            iconURLString: "https://example.com/localized-icon.png",
            storefrontLanguageCode: "en-US",
            servedLanguageCode: "en-US",
            isLocalized: true,
            source: .appStoreWeb,
            lastFetchedAt: observedAt,
            storeApp: storeApp
        )
        let screenshot = makeListingScreenshot(
            sortOrder: 0, url: "https://example.com/screenshot.png", width: 1_290, height: 2_796
        )

        modelContext.insert(Storefront(
            code: "us",
            name: "United States",
            flagEmoji: "🇺🇸",
            languageCode: "en-US"
        ))
        modelContext.insert(query)
        modelContext.insert(crawl)
        modelContext.insert(storeApp)
        modelContext.insert(metadata)
        try StorefrontListingStore.save(
            StorefrontListing(screenshots: [screenshot]), for: metadata, to: nil, in: modelContext
        )
        modelContext.insert(TrackedApp(appStoreID: appStoreID, storeApp: storeApp))
        modelContext.insert(LatestAppRating(
            appStoreID: appStoreID,
            storefront: "us",
            ratingCount: 1_250,
            averageRating: 4.8,
            observedAt: observedAt,
            storeApp: storeApp
        ))
        try insertRatings([(1_200, 4.7, -86_400), (1_250, 4.8, 0)].map { count, average, offset in
            RatingHistoryRecord(AppDailyRating(
                appStoreID: appStoreID,
                storefront: "us",
                ratingCount: count,
                averageRating: average,
                ratingDate: LatestAppRating.ratingDateString(for: observedAt.addingTimeInterval(offset)),
                observedAt: observedAt.addingTimeInterval(offset)
            ))
        }, in: modelContext)
        try modelContext.save()

        let dataSource = KeywordRankingListDataSource.production(
            backgroundModelStore: BackgroundModelStore(modelContainer: container),
            fallbackModelContext: modelContext
        )
        let snapshot = try await dataSource.load(
            crawlKey: crawl.observationKey,
            storefrontCode: " US ",
            includesScreenshots: true
        )

        let row = try #require(snapshot.rows.first)
        #expect(snapshot.items.map(\.appStoreID) == [appStoreID])
        #expect(row.position == 1)
        #expect(row.appName == "Localized Name")
        #expect(row.subtitle == "Localized Subtitle")
        #expect(row.sellerName == "Localized Seller")
        #expect(row.ratingCount == 1_250)
        #expect(row.averageRating == 4.8)
        #expect(row.screenshots.map(\.urlString) == ["https://example.com/screenshot.png"])
        #expect(row.newRatings.total == 50)
        #expect(row.countryLanguage.isLocalized == true)
        #expect(snapshot.trackedAppStoreIDs == [appStoreID])
        #expect(snapshot.includesScreenshots)
    }

    @Test
    func otherCountriesShowNamesOfTheUnitedStatesButNeverItsScreenshots() async throws {
        let container = try makeInMemoryContainer()
        let modelContext = ModelContext(container)
        let storeApp = StoreApp(
            appStoreID: 7,
            bundleID: nil,
            name: "Shared Name",
            sellerName: "Example",
            iconURLString: nil,
            defaultPlatform: .iphone
        )
        let metadata = AppStorefrontMetadata(
            appStoreID: 7,
            storefront: "us",
            defaultPlatform: .iphone,
            name: "US Name",
            source: .appStoreWeb,
            storeApp: storeApp
        )
        modelContext.insert(storeApp)
        modelContext.insert(metadata)
        let screenshot = makeListingScreenshot(sortOrder: 0, url: "https://example.com/screenshot.png")
        try StorefrontListingStore.save(
            StorefrontListing(screenshots: [screenshot]), for: metadata, to: nil, in: modelContext
        )
        let check = try modelContext.insertRankingCheck([(7, "Name in the Check"), (8, "Only in the Check")])

        // Without a store in the background the list comes from the main context.
        let snapshot = try await KeywordRankingListDataSource.production(
            backgroundModelStore: nil,
            fallbackModelContext: modelContext
        ).load(crawlKey: check.observationKey, storefrontCode: "gb", includesScreenshots: true)

        #expect(snapshot.rows.map(\.appName) == ["US Name", "Only in the Check"])
        #expect(snapshot.rows.allSatisfy { $0.screenshots.isEmpty })
        #expect(snapshot.rows.map(\.countryLanguage.isLocalized) == [nil, nil])
        #expect(snapshot.trackedAppStoreIDs.isEmpty)
    }

    @Test
    func loaderChecksCancellationBetweenFetchStages() throws {
        let container = try makeInMemoryContainer()
        let modelContext = ModelContext(container)
        let check = try modelContext.insertRankingCheck([(42, "Notes")])
        var checkpointCount = 0

        #expect(throws: CancellationError.self) {
            _ = try KeywordRankingListLoader.load(
                crawlKey: check.observationKey,
                storefrontCode: "us",
                includesScreenshots: false,
                in: modelContext,
                checkCancellation: {
                    checkpointCount += 1
                    if checkpointCount == 5 {
                        throw CancellationError()
                    }
                }
            )
        }

        #expect(checkpointCount == 5)
    }

    @Test
    func repeatedBackgroundReadSeesExternalContextUpdate() async throws {
        let container = try makeInMemoryContainer()
        let setupContext = ModelContext(container)
        let appStoreID: Int64 = 77
        setupContext.insert(StoreApp(
            appStoreID: appStoreID,
            bundleID: "com.example.freshness",
            name: "Before",
            sellerName: "Example",
            iconURLString: nil,
            defaultPlatform: .iphone
        ))
        let check = try setupContext.insertRankingCheck([(appStoreID, "Name in the Check")])
        let dataSource = KeywordRankingListDataSource.production(
            backgroundModelStore: BackgroundModelStore(modelContainer: container),
            fallbackModelContext: setupContext
        )
        let first = try await dataSource.load(
            crawlKey: check.observationKey,
            storefrontCode: "us",
            includesScreenshots: false
        )
        #expect(first.rows.first?.appName == "Before")

        let writerContext = ModelContext(container)
        let targetAppStoreID = appStoreID
        let descriptor = FetchDescriptor<StoreApp>(
            predicate: #Predicate { app in
                app.appStoreID == targetAppStoreID
            }
        )
        let writerApp = try #require(try writerContext.fetch(descriptor).first)
        writerApp.name = "After"
        try writerContext.save()

        let second = try await dataSource.load(
            crawlKey: check.observationKey,
            storefrontCode: "us",
            includesScreenshots: false
        )
        #expect(second.rows.first?.appName == "After")
    }

    @Test
    func ratingHistoryFetchIsBoundedToLatestSnapshotsPerApp() throws {
        let container = try makeInMemoryContainer()
        let modelContext = ModelContext(container)
        let baseDate = Date(timeIntervalSince1970: 1_900_000_000)

        func rating(_ appStoreID: Int64, _ storefront: String, day: Int, count: Int?) -> RatingHistoryRecord {
            let observedAt = baseDate.addingTimeInterval(TimeInterval(day * 86_400))
            return RatingHistoryRecord(AppDailyRating(
                appStoreID: appStoreID,
                storefront: storefront,
                ratingCount: count,
                averageRating: count == nil ? nil : 4,
                ratingDate: LatestAppRating.ratingDateString(for: observedAt),
                observedAt: observedAt
            ))
        }
        try insertRatings(
            (0..<45).flatMap { [rating(1, "us", day: $0, count: $0), rating(1, "gb", day: $0, count: 1_000 + $0)] }
                + (45..<50).map { rating(1, "us", day: $0, count: nil) }
                + (0..<8).map { rating(2, "us", day: $0, count: 100 + $0) },
            in: modelContext
        )
        try modelContext.save()

        let checksByID = try KeywordRankingListLoader.ratingChecksByID(
            storefront: "us",
            appStoreIDs: [2, 1, 1],
            in: modelContext
        )

        let firstAppChecks = try #require(checksByID[1])
        #expect(firstAppChecks.count == KeywordRankingListLoader.ratingSnapshotLimit)
        #expect(firstAppChecks.first?.ratingCount == 14)
        #expect(firstAppChecks.last?.ratingCount == 44)
        let secondAppChecks = try #require(checksByID[2])
        #expect(secondAppChecks.map(\.ratingCount) == Array(100..<108))
    }

    @Test
    func modelTransitionsThroughLoadingFailureAndRetryWhileRetainingScreenshots() async {
        let controlled = ControlledRankingListDataSource()
        let model = KeywordRankingListModel()
        let dataSource = makeDataSource(controlledBy: controlled)
        let request = loadID(includesScreenshots: true)
        let retainedScreenshotURL = "https://example.com/retained.png"
        let screenshotSnapshot = snapshot(
            name: "With Screenshots",
            screenshotURL: retainedScreenshotURL
        )
        let recoveredSnapshot = snapshot(
            name: "Recovered",
            screenshotURL: "https://example.com/recovered.png"
        )

        let initialTask = Task { @MainActor in
            await model.load(request: request, using: dataSource)
        }
        await controlled.waitForRequestCount(1)
        #expect(model.isLoading)
        #expect(model.snapshot?.items.count == nil)
        controlled.succeedRequest(at: 0, with: screenshotSnapshot)
        await initialTask.value
        #expect(model.snapshot?.items.first?.name == "With Screenshots")
        #expect(model.snapshot?.rows.first?.screenshots.map(\.urlString) == [retainedScreenshotURL])
        #expect(model.includesScreenshots)

        let failingTask = Task { @MainActor in
            await model.load(request: request, using: dataSource)
        }
        await controlled.waitForRequestCount(2)
        #expect(model.isLoading)
        #expect(model.snapshot?.items.first?.name == "With Screenshots")
        controlled.failRequest(at: 1)
        await failingTask.value
        #expect(model.error != nil)
        #expect(model.snapshot?.items.first?.name == "With Screenshots")
        #expect(model.snapshot?.rows.first?.screenshots.map(\.urlString) == [retainedScreenshotURL])
        #expect(model.includesScreenshots)

        let retryTask = Task { @MainActor in
            await model.load(request: request, using: dataSource)
        }
        await controlled.waitForRequestCount(3)
        #expect(model.isLoading)
        #expect(model.error == nil)
        #expect(model.snapshot?.items.first?.name == "With Screenshots")
        #expect(model.snapshot?.rows.first?.screenshots.map(\.urlString) == [retainedScreenshotURL])
        controlled.succeedRequest(at: 2, with: recoveredSnapshot)
        await retryTask.value
        #expect(!model.isLoading)
        #expect(model.error == nil)
        #expect(model.snapshot?.items.first?.name == "Recovered")
        #expect(model.includesScreenshots)
    }

    @Test
    func theAppsOfAnotherCheckDisappearWhenACheckCannotBeLoaded() async {
        let model = KeywordRankingListModel()
        let loadedSnapshot = snapshot(name: "Newest")
        await model.load(request: loadID(), using: KeywordRankingListDataSource { _, _, _ in loadedSnapshot })
        #expect(model.snapshot?.items.count == 1)

        await model.load(request: loadID(crawlKey: "older"), using: KeywordRankingListDataSource { _, _, _ in
            throw ControlledRankingListError.expected
        })

        #expect(model.error != nil)
        #expect(model.snapshot == nil)
    }

    @Test
    func canceledStaleFailureCannotReplaceFreshLoadedState() async {
        let controlled = ControlledRankingListDataSource()
        let model = KeywordRankingListModel()
        let dataSource = makeDataSource(controlledBy: controlled)
        let staleRequest = loadID(crawlKey: "stale")
        let freshRequest = loadID(crawlKey: "fresh")
        let freshSnapshot = snapshot(name: "Fresh")

        let staleTask = Task { @MainActor in
            await model.load(request: staleRequest, using: dataSource)
        }
        await controlled.waitForRequestCount(1)
        staleTask.cancel()

        let freshTask = Task { @MainActor in
            await model.load(request: freshRequest, using: dataSource)
        }
        await controlled.waitForRequestCount(2)
        controlled.succeedRequest(at: 1, with: freshSnapshot)
        await freshTask.value
        #expect(model.snapshot?.items.first?.name == "Fresh")
        #expect(model.error == nil)

        controlled.failRequest(at: 0)
        await staleTask.value
        #expect(model.snapshot?.items.first?.name == "Fresh")
        #expect(model.error == nil)
        #expect(!model.isLoading)
    }

    @Test
    func preCancelledStaleLoadCannotInvalidateFreshPendingRequest() async {
        let controlled = ControlledRankingListDataSource()
        let model = KeywordRankingListModel()
        let freshDataSource = makeDataSource(controlledBy: controlled)
        let freshRequest = loadID(crawlKey: "fresh")
        let staleRequest = loadID(crawlKey: "stale")
        let freshSnapshot = snapshot(name: "Fresh")
        let staleSnapshot = snapshot(name: "Stale")
        let staleDataSource = KeywordRankingListDataSource { _, _, _ in
            staleSnapshot
        }

        let freshTask = Task { @MainActor in
            await model.load(request: freshRequest, using: freshDataSource)
        }
        await controlled.waitForRequestCount(1)
        #expect(model.isLoading)

        let startGate = ControlledStartGate()
        let staleTask = Task { @MainActor in
            await startGate.wait()
            await model.load(
                request: staleRequest,
                using: staleDataSource
            )
        }
        await startGate.waitUntilWaiting()
        staleTask.cancel()
        startGate.open()
        await staleTask.value

        #expect(model.isLoading)
        #expect(model.snapshot == nil)

        controlled.succeedRequest(at: 0, with: freshSnapshot)
        await freshTask.value
        #expect(model.snapshot?.items.first?.name == "Fresh")
        #expect(model.error == nil)
        #expect(!model.isLoading)
    }

    private func makeDataSource(
        controlledBy controlled: ControlledRankingListDataSource
    ) -> KeywordRankingListDataSource {
        KeywordRankingListDataSource { _, _, _ in try await controlled.load() }
    }

    private func loadID(
        crawlKey: String = "check",
        includesScreenshots: Bool = false
    ) -> KeywordRankingListLoader.LoadID {
        KeywordRankingListLoader.LoadID(
            crawlKey: crawlKey,
            checkedAt: Date(timeIntervalSince1970: 0),
            storefrontCode: "us",
            includesScreenshots: includesScreenshots
        )
    }

    private func snapshot(
        name: String,
        screenshotURL: String? = nil
    ) -> KeywordRankingListLoader.Snapshot {
        .sample(
            [.sample(1, rank: 1, name: name, screenshots: screenshotURL.map { [$0] } ?? [])],
            includesScreenshots: screenshotURL != nil
        )
    }

    private func makeInMemoryContainer() throws -> ModelContainer {
        try ModelContainerFactory.makeModelContainer(isStoredInMemoryOnly: true)
    }
}

@MainActor
private final class ControlledStartGate {
    private var isWaiting = false
    private var waitingObservers: [CheckedContinuation<Void, Never>] = []
    private var releaseContinuation: CheckedContinuation<Void, Never>?

    func wait() async {
        isWaiting = true
        let observers = waitingObservers
        waitingObservers.removeAll()
        for observer in observers {
            observer.resume()
        }
        await withCheckedContinuation { continuation in
            releaseContinuation = continuation
        }
    }

    func waitUntilWaiting() async {
        guard !isWaiting else { return }
        await withCheckedContinuation { continuation in
            waitingObservers.append(continuation)
        }
    }

    func open() {
        let continuation = releaseContinuation
        releaseContinuation = nil
        continuation?.resume()
    }
}

@MainActor
private final class ControlledRankingListDataSource {
    private var requests: [CheckedContinuation<KeywordRankingListLoader.Snapshot, any Error>?] = []
    private var waiters: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []

    func load() async throws -> KeywordRankingListLoader.Snapshot {
        try await withCheckedThrowingContinuation { continuation in
            requests.append(continuation)
            resumeSatisfiedWaiters()
        }
    }

    func waitForRequestCount(_ count: Int) async {
        guard requests.count < count else { return }
        await withCheckedContinuation { continuation in
            waiters.append((count, continuation))
        }
    }

    func succeedRequest(at index: Int, with snapshot: KeywordRankingListLoader.Snapshot) {
        requests[index]?.resume(returning: snapshot)
        requests[index] = nil
    }

    func failRequest(at index: Int) {
        requests[index]?.resume(throwing: ControlledRankingListError.expected)
        requests[index] = nil
    }

    private func resumeSatisfiedWaiters() {
        var remaining: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []
        for waiter in waiters {
            if requests.count >= waiter.count {
                waiter.continuation.resume()
            } else {
                remaining.append(waiter)
            }
        }
        waiters = remaining
    }
}

private enum ControlledRankingListError: Error {
    case expected
}
