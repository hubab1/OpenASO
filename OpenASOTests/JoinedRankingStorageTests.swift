import Foundation
import SwiftData
import Testing
@testable import OpenASO

/// What is saved for a check whose first ranks are from the App Store's page
/// and whose other ranks are from Apple's search service.
@MainActor
struct JoinedRankingStorageTests {
    private static let morning = Date(timeIntervalSince1970: 1_800_000_000)

    @Test
    func secondCheckOfTheDayReplacesTheFirstOneWhenThePageGotLonger() throws {
        let store = try Fixture()
        try store.save(first: 1, items: [Self.item(1, id: 30), Self.item(2, id: 842_842_640)], at: Self.morning)
        try store.save(
            first: 2,
            items: [Self.item(1, id: 842_842_640), Self.item(2, id: 30), Self.item(3, id: 40)],
            at: Self.morning.addingTimeInterval(3_600)
        )

        let checks = try store.context.fetch(FetchDescriptor<RankingCrawlRecord>())
        let ranks = try store.context.fetch(FetchDescriptor<TrackedKeywordDailyRanking>())
        #expect(checks.map(\.source) == [.appStoreWebFirst(2)])
        #expect(checks.first?.resultCount == 3)
        #expect(ranks.map(\.source) == [.appStoreWebFirst(2)])
        #expect(ranks.map(\.rank) == [1])
        #expect(ranks.first?.source.isFromAppStorePage(rank: ranks.first?.rank) == true)
        let list = try RankingResultStore.list(of: #require(checks.first), in: store.context)
        #expect(list.apps.map(\.appStoreID) == [842_842_640, 30, 40])
    }

    @Test
    func roundedRatingsOfThePageStayOutOfTheHistory() throws {
        let store = try Fixture()
        try store.save(
            first: 1,
            items: [
                Self.item(1, id: 30, ratingCount: 15_000, averageRating: 4.8, hasFullDetails: false),
                Self.item(2, id: 40, ratingCount: 15_312, averageRating: 4.77281),
            ],
            at: Self.morning
        )

        let ratings = try store.context.fetch(FetchDescriptor<LatestAppRating>())
        #expect(ratings.map(\.appStoreID) == [40])
        #expect(ratings.first?.ratingCount == 15_312)
        #expect(ratings.first?.source == .iTunesSearch)
    }

    @Test
    func anAppThatOnlyThePageKnowsKeepsItsSavedDetails() throws {
        let store = try Fixture()
        try store.save(first: 0, items: [Self.item(1, id: 30, version: "3.0")], at: Self.morning)
        #expect(try store.metadata(of: 30).source == .iTunesSearch)

        try store.save(
            first: 1,
            items: [Self.item(1, id: 30, name: "Short name", hasFullDetails: false)],
            at: Self.morning.addingTimeInterval(86_400)
        )
        let metadata = try store.metadata(of: 30)
        #expect(metadata.name == "App 30")
        #expect(metadata.version == "3.0")
        #expect(metadata.source == .iTunesSearch)
    }

    /// Its details are loaded later, because the search page has only a few.
    @Test
    func aNewAppThatOnlyThePageKnowsIsMarkedAsIncomplete() throws {
        let store = try Fixture()
        try store.save(first: 1, items: [Self.item(1, id: 30, hasFullDetails: false)], at: Self.morning)
        #expect(try store.metadata(of: 30).source == .appStoreWebSearch)
    }

    private static func item(
        _ position: Int,
        id: Int64,
        name: String? = nil,
        version: String? = nil,
        ratingCount: Int? = nil,
        averageRating: Double? = nil,
        hasFullDetails: Bool = true
    ) -> SearchRankingItem {
        SearchRankingItem(
            position: position,
            appStoreID: id,
            bundleID: "example.\(id)",
            name: name ?? "App \(id)",
            sellerName: "Example",
            version: version,
            ratingCount: ratingCount,
            averageRating: averageRating,
            hasFullDetails: hasFullDetails
        )
    }

    private struct Fixture {
        let context: ModelContext
        private let track: TrackedAppKeyword
        private let coordinator: RankingRefreshCoordinator

        @MainActor
        init() throws {
            context = ModelContext(try ModelContainerFactory.makeModelContainer(isStoredInMemoryOnly: true))
            let app = TrackedApp(
                appStoreID: 842_842_640,
                bundleID: "com.google.Docs",
                name: "Google Docs",
                sellerName: "Google",
                defaultPlatform: .iphone
            )
            let query = try KeywordQuery.fetchOrInsert(
                term: "meeting notes", storefront: "us", platform: .iphone, in: context
            )
            track = TrackedAppKeyword(
                term: "meeting notes", storefront: "us", platform: .iphone, trackedApp: app, query: query
            )
            app.keywordTracks.append(track)
            context.insert(app)
            context.insert(track)
            try context.save()

            let client = MockHTTPClient { _ in throw OpenASOError.networkUnavailable }
            coordinator = RankingRefreshCoordinator(
                rankingProvider: ITunesSearchFallbackProvider(httpClient: client),
                appCatalogService: AppCatalogService(appResolver: DefaultAppResolver(httpClient: client))
            )
        }

        func save(first count: Int, items: [SearchRankingItem], at date: Date) throws {
            try coordinator.persistRankingPage(
                RankingRefreshPageResult(
                    request: RankingRefreshRequest(track: track),
                    page: SearchRankingPage(items: items, source: .appStoreWebFirst(count)),
                    searchedAt: date,
                    observedHour: nil,
                    submissionCount: 1,
                    winningCount: 1,
                    confidence: nil
                ),
                in: context
            )
        }

        func metadata(of appStoreID: Int64) throws -> AppStorefrontMetadata {
            try #require(context.fetch(FetchDescriptor<AppStorefrontMetadata>(
                predicate: #Predicate { $0.appStoreID == appStoreID }
            )).first)
        }
    }
}
