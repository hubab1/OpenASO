import Foundation
import Testing
@testable import OpenASO

/// The App Store's search page shows only its first apps. All others come from
/// Apple's search service.
@MainActor
struct AppStoreFirstAppsTests {
    @Test
    func readsAPageThatDoesNotTellWhatFollows() async throws {
        let page = try await search(try Self.page(results: [
            Self.app(10, name: "First Notes", tagline: "Summaries of every call", rating: 4.8, ratingCount: "6.2M"),
            ["$kind": "EditorialSearchResult", "resultType": "editorial"],
            ["$kind": "AppSearchResult", "resultType": "ad", "lockup": ["adamId": "77", "title": "Ad"]],
            Self.app(20, name: "Second Notes", rating: 0, ratingCount: ""),
            ["$kind": "AppEventSearchResult", "resultType": "appEvent", "lockup": ["adamId": "30", "title": "Third Notes"]],
        ]))

        #expect(page.source == .appStoreWebFirst(3))
        #expect(page.items.map(\.appStoreID) == [10, 20, 30])
        #expect(page.items.map(\.position) == [1, 2, 3])
        #expect(page.items[0].subtitle == "Summaries of every call")
        #expect(page.items[0].ratingCount == 6_200_000)
        // The page writes the category where an app without a subtitle has none.
        #expect(page.items[1].subtitle == nil)
        #expect(page.items[1].ratingCount == 0)
        #expect(page.items.allSatisfy { !$0.hasFullDetails })
    }

    @Test(arguments: [
        ("384", 384), ("3,288", 3_288), ("274.186", 274_186), ("1.234.567", 1_234_567),
        ("15K", 15_000), ("2.7k", 2_700), ("1,2M", 1_200_000), ("", 0), ("soon", nil), ("-5", nil),
    ] as [(String, Int?)])
    func readsRatingCountsOfDifferentCountries(text: String, count: Int?) async throws {
        let page = try await search(try Self.page(results: [Self.app(10, ratingCount: text)]))
        #expect(page.items.first?.ratingCount == count)
    }

    @Test(arguments: [
        ["contentOffsetWithinResultsShelf": 1],
        ["results": [["id": "10", "type": "apps"], ["id": "30", "type": "apps"]]],
        ["results": [["id": "30", "type": "future-kind"]]],
        ["results": "next"],
    ] as [[String: any Sendable]])
    func keepsTheFirstAppsWhenTheListOfTheOthersCannotBeUsed(nextPage: [String: any Sendable]) async throws {
        let page = try await search(try Self.page(
            results: [Self.app(30), Self.app(20)],
            nextPage: nextPage
        ))
        #expect(page.source == .appStoreWebFirst(2))
        #expect(page.items.map(\.appStoreID) == [30, 20])
    }

    @Test
    func putsThePageInFrontOfTheSearchService() async throws {
        let service = FixedRankingProvider(.success(Self.servicePage([10, 20, 30, 40])))
        let page = try await joined(
            try Self.page(results: [Self.app(30, tagline: "From the page"), Self.app(99), Self.app(10)]),
            service
        )

        #expect(page.items.map(\.appStoreID) == [30, 99, 10, 20, 40])
        #expect(page.items.map(\.position) == [1, 2, 3, 4, 5])
        #expect(page.source == .appStoreWebFirst(3))
        #expect(page.fallbackContext == nil)

        // The search service knows the version, the page knows the subtitle.
        #expect(page.items[0].version == "3.0")
        #expect(page.items[0].subtitle == "From the page")
        #expect(page.items.map(\.hasFullDetails) == [true, false, true, true, true])
        #expect(await service.requestedLimits == [SearchRankingCrawl.fullKeywordRankingLimit])
    }

    /// Apple reads a plain "+" as a space, and "c++" would find the apps for "c".
    @Test
    func aPlusSignReachesBothSearches() async throws {
        var queries: [String?] = []
        let provider = SearchRankingProviderFactory.makeProduction(httpClient: MockHTTPClient { request in
            queries.append(request.url?.query())
            throw URLError(.cannotConnectToHost)
        })

        await #expect(throws: SearchRankingProviderError.self) {
            _ = try await provider.search(keyword: "c++ & more", storefrontCode: "us", platform: .iphone, limit: 200)
        }
        #expect(queries == [
            "term=c%2B%2B%20%26%20more",
            "term=c%2B%2B%20%26%20more&entity=software&country=us&limit=200",
        ])
    }

    @Test
    func joinedListEndsAtTheLimit() async throws {
        let service = FixedRankingProvider(.success(Self.servicePage(Array(1...200))))
        let page = try await joined(
            try Self.page(results: (1001...1011).map { Self.app($0) } + [Self.app(5)]),
            service
        )

        #expect(page.items.count == 200)
        #expect(page.items.map(\.position) == Array(1...200))
        #expect(Set(page.items.map(\.appStoreID)).count == 200)
        #expect(page.items[11].appStoreID == 5)
        #expect(page.items[12].appStoreID == 1)
        #expect(page.items.last?.appStoreID == 189)
    }

    @Test
    func aPageThatIsLongEnoughNeedsNoSecondRequest() async throws {
        let service = FixedRankingProvider(.success(Self.servicePage([1])))
        let page = try await joined(
            try Self.page(results: (1...12).map { Self.app($0) }),
            service,
            limit: 10
        )

        #expect(page.items.map(\.appStoreID) == Array(1...10))
        #expect(page.source == .appStoreWeb)
        #expect(await service.requestedLimits.isEmpty)
    }

    @Test
    func aPageWithoutAppsLeavesAllRanksToTheSearchService() async throws {
        let service = FixedRankingProvider(.success(Self.servicePage([10, 20])))
        let page = try await joined(try Self.page(results: []), service)

        #expect(page.items.map(\.appStoreID) == [10, 20])
        #expect(page.source == .appStoreWebFirst(0))
        #expect(page.source.origin(ofRank: 1) == .iTunesFallback)
    }

    @Test(arguments: [
        (URLError(.timedOut) as any Error, SearchRankingFailureCategory.transport(code: URLError.timedOut.rawValue)),
        (URLError(.notConnectedToInternet), .transport(code: URLError.notConnectedToInternet.rawValue)),
        (OpenASOError.rateLimited, .httpStatus(429)),
        (OpenASOError.decodingFailed, .response(.decodingFailed)),
    ])
    func missingRestIsNotAFinishedCheck(error: any Error, category: SearchRankingFailureCategory) async throws {
        let provider = Self.provider(
            try Self.page(results: [Self.app(30), Self.app(10)]),
            FixedRankingProvider(.failure(error))
        )
        do {
            _ = try await provider.search(
                keyword: "meeting notes", storefrontCode: "us", platform: .iphone, limit: 200
            )
            Issue.record("Two apps were reported as the whole list.")
        } catch SearchRankingProviderError.restUnavailable(let firstApps, let cause) {
            #expect(firstApps.items.map(\.appStoreID) == [30, 10])
            #expect(firstApps.source == .appStoreWebFirst(2))
            #expect(firstApps.fallbackContext == cause)
            #expect(cause == SearchRankingFailureContext(provider: .iTunesFallback, category: category))
        }
    }

    @Test
    func cancellingTheSecondRequestStaysACancellation() async throws {
        let provider = Self.provider(
            try Self.page(results: [Self.app(30)]),
            FixedRankingProvider(.failure(CancellationError()))
        )
        await #expect(throws: CancellationError.self) {
            _ = try await provider.search(
                keyword: "meeting notes", storefrontCode: "us", platform: .iphone, limit: 200
            )
        }
    }

    @Test
    func listsShowTheFirstAppsButNeverCallAnAppMissing() async throws {
        let provider = Self.provider(
            try Self.page(results: [Self.app(30), Self.app(10)]),
            FixedRankingProvider(.failure(OpenASOError.rateLimited))
        )
        for appStoreID in [nil, 10] as [Int64?] {
            let page = try await provider.searchForList(
                keyword: "meeting notes", storefrontCode: "us", platform: .iphone, limit: 25, rankOf: appStoreID
            )
            #expect(page.items.map(\.appStoreID) == [30, 10])
        }
        await #expect(throws: SearchRankingProviderError.self) {
            _ = try await provider.searchForList(
                keyword: "meeting notes", storefrontCode: "us", platform: .iphone, limit: 25, rankOf: 40
            )
        }
    }

    private func search(_ html: Data) async throws -> SearchRankingPage {
        try await Self.webProvider(html).search(
            keyword: "meeting notes", storefrontCode: "us", platform: .iphone, limit: 200
        )
    }

    private func joined(
        _ html: Data,
        _ service: FixedRankingProvider,
        limit: Int = SearchRankingCrawl.fullKeywordRankingLimit
    ) async throws -> SearchRankingPage {
        try await Self.provider(html, service).search(
            keyword: "meeting notes", storefrontCode: "us", platform: .iphone, limit: limit
        )
    }

    private static func provider(
        _ html: Data,
        _ service: FixedRankingProvider
    ) -> PrimaryFallbackSearchRankingProvider {
        PrimaryFallbackSearchRankingProvider(primary: webProvider(html), fallback: service)
    }

    private static func webProvider(_ html: Data) -> AppStoreWebRankingProvider {
        AppStoreWebRankingProvider(httpClient: MockHTTPClient { request in
            (html, makeHTTPURLResponse(url: try #require(request.url), statusCode: 200))
        })
    }

    private static func servicePage(_ appStoreIDs: [Int64]) -> SearchRankingPage {
        SearchRankingPage(
            items: appStoreIDs.enumerated().map { index, id in
                SearchRankingItem(
                    position: index + 1,
                    appStoreID: id,
                    bundleID: "example.\(id)",
                    name: "App \(id)",
                    sellerName: "Example",
                    version: "3.0"
                )
            },
            source: .iTunesFallback
        )
    }

    private static func app(
        _ id: Int64,
        name: String? = nil,
        tagline: String? = nil,
        rating: Double = 4.5,
        ratingCount: String = "12"
    ) -> [String: any Sendable] {
        var lockup: [String: any Sendable] = [
            "adamId": String(id),
            "title": name ?? "App \(id)",
            "subtitle": tagline ?? "Productivity",
            "rating": rating,
            "ratingCount": ratingCount,
        ]
        lockup["developerTagline"] = tagline
        return ["$kind": "AppSearchResult", "resultType": "content", "lockup": lockup]
    }

    private static func page(
        results: [[String: any Sendable]],
        nextPage: [String: any Sendable]? = nil
    ) throws -> Data {
        var content: [String: any Sendable] = [
            "$kind": "SearchResultsPage",
            "shelves": [[
                "id": "SearchResults.shelfId",
                "$kind": "Shelf",
                "contentType": "searchResult",
                "items": results,
            ] as [String: any Sendable]],
        ]
        content["nextPage"] = nextPage
        let json = try JSONSerialization.data(withJSONObject: ["data": [[
            "intent": [
                "$kind": "SearchResultsPageIntent",
                "term": "meeting notes",
                "storefront": "us",
                "platform": "iphone",
            ],
            "data": content,
        ] as [String: any Sendable]]])
        return Data(#"<html><script type="application/json" id="serialized-server-data">"#.utf8)
            + json
            + Data("</script></html>".utf8)
    }
}

private actor FixedRankingProvider: SearchRankingProvider {
    private let result: Result<SearchRankingPage, any Error>
    private(set) var requestedLimits: [Int] = []

    init(_ result: Result<SearchRankingPage, any Error>) {
        self.result = result
    }

    func search(
        keyword: String,
        storefrontCode: String,
        platform: AppPlatform,
        limit: Int
    ) async throws -> SearchRankingPage {
        requestedLimits.append(limit)
        return try result.get()
    }
}
