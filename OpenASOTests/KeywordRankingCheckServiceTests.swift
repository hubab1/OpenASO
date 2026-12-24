import Foundation
import SwiftData
import Testing
@testable import OpenASO

@MainActor
struct KeywordRankingCheckServiceTests {
    private let container: ModelContainer
    private let context: ModelContext
    private let keyword = RankedKeyword(term: " Meeting Notes ", storefrontCode: "US", platform: .iphone)

    init() throws {
        container = try ModelContainerFactory.makeModelContainer(isStoredInMemoryOnly: true)
        context = ModelContext(container)
    }

    private struct Provider: SearchRankingProvider {
        let appIDs: [Int64]
        var error: (any Error)?

        func search(
            keyword: String, storefrontCode: String, platform: AppPlatform, limit: Int
        ) async throws -> SearchRankingPage {
            if let error { throw error }
            let items = appIDs.enumerated().map { index, id in
                SearchRankingItem(
                    position: index + 1, appStoreID: id, bundleID: nil, name: "App \(id)", sellerName: nil
                )
            }
            return SearchRankingPage(items: items, source: .appStoreWeb)
        }
    }

    /// Nothing here loads the details of an app.
    private struct Resolver: AppResolver {
        func resolve(appStoreID: Int64, storefrontCode: String) async throws -> ResolvedApp {
            throw OpenASOError.appNotFound
        }

        func searchApps(named query: String, storefrontCode: String, limit: Int) async throws -> [ResolvedApp] { [] }
    }

    private func service(_ provider: Provider) -> KeywordRankingCheckService {
        KeywordRankingCheckService(
            store: BackgroundModelStore(modelContainer: container),
            coordinator: RankingRefreshCoordinator(
                rankingProvider: provider, appCatalogService: AppCatalogService(appResolver: Resolver())
            )
        )
    }

    private func trackKeyword(appID: Int64) throws {
        let query = try KeywordQuery.fetchOrInsert(
            term: "meeting notes", storefront: "us", platform: .iphone, in: context
        )
        let app = TrackedApp(
            appStoreID: appID, bundleID: nil, name: "App \(appID)", sellerName: nil, defaultPlatform: .iphone
        )
        context.insert(app)
        context.insert(TrackedAppKeyword(
            term: "meeting notes", storefront: "us", platform: .iphone, trackedApp: app, query: query
        ))
        try context.save()
    }

    @Test
    func aKeywordThatNoAppTracksGetsItsOwnCheck() async throws {
        let service = service(Provider(appIDs: [10, 20, 30]))
        #expect(try await service.savedChecks(of: keyword, appStoreID: 20).isEmpty)

        try await service.check(keyword)

        let checks = try await service.savedChecks(of: keyword, appStoreID: 20)
        let check = try #require(checks.first)
        #expect(checks.count == 1)
        #expect(check.rank == 2)
        #expect(check.resultCount == 3)
        #expect(try await service.savedChecks(of: keyword, appStoreID: nil).first?.rank == nil)
        let list = try KeywordRankingListLoader.load(
            crawlKey: check.id, storefrontCode: "us", includesScreenshots: false, in: ModelContext(container)
        )
        #expect(list.rows.map(\.appStoreID) == [10, 20, 30])
    }

    @Test
    func theCheckOfATrackedKeywordCountsForEveryAppThatTracksIt() async throws {
        try trackKeyword(appID: 20)
        try trackKeyword(appID: 40)

        try await service(Provider(appIDs: [10, 20, 30])).check(keyword)

        let tracks = try ModelContext(container).fetch(FetchDescriptor<TrackedAppKeyword>())
        let ranks = Dictionary(uniqueKeysWithValues: tracks.map { track in
            (track.trackedApp.appStoreID, track.snapshots.map(\.rank))
        })
        #expect(ranks == [20: [2], 40: [nil]])
        #expect(try ModelContext(container).fetchCount(FetchDescriptor<RankingCrawlRecord>()) == 1)
    }

    @Test
    func aFailedCheckSavesNothingAndPassesTheReasonOn() async throws {
        let service = service(Provider(appIDs: [], error: OpenASOError.rateLimited))

        await #expect(throws: OpenASOError.rateLimited) { try await service.check(keyword) }
        #expect(try await service.savedChecks(of: keyword, appStoreID: nil).isEmpty)
    }

    @Test
    func aRequestThatWasStoppedCountsAsStopped() async {
        let service = service(Provider(appIDs: [], error: URLError(.cancelled)))

        await #expect(throws: CancellationError.self) { try await service.check(keyword) }
    }
}
