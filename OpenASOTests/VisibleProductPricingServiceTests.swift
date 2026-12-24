import Foundation
import Testing
@testable import OpenASO

@MainActor
struct VisibleProductPricingServiceTests {
    private static let otterID: Int64 = 1_276_437_113

    @Test
    func listsEachPurchaseOnce() async throws {
        let checkedAt = Date(timeIntervalSince1970: 1_750_000_000)
        let service = VisibleProductPricingService(
            httpClient: Self.client(answering: AppStorePageFixtures.otterInUnitedStates),
            now: { checkedAt }
        )

        let result = try await service.products(for: Self.otterID, storefrontCode: "US")

        #expect(result.appStoreID == Self.otterID)
        #expect(result.storefrontCode == "us")
        #expect(result.observedAt == checkedAt)
        #expect(result.isPotentiallyIncomplete)
        #expect(!result.isTruncated)
        #expect(result.products == [
            VisibleProductPrice(name: "Otter Pro (monthly)", displayPrice: "$16.99"),
            VisibleProductPrice(name: "Otter Pro (yearly)", displayPrice: "$99.99"),
            VisibleProductPrice(name: "Otter Pro (Yearly)", displayPrice: "$99.99"),
            VisibleProductPrice(name: "Otter Business (monthly)", displayPrice: "$30.00"),
            VisibleProductPrice(name: "Otter Business (yearly)", displayPrice: "$239.99"),
        ])
    }

    @Test
    func capsVeryLongLists() async throws {
        let pairs = (1 ... 22)
            .map { #"{"$kind": "textPair", "leadingText": "Product \#($0)", "trailingText": "$\#($0).99"}"# }
            .joined(separator: ", ")
        let page = AppStorePageFixtures.page("""
        {"data": [
          {"$kind": "Lockup", "adamId": "10"},
          {"$kind": "Annotation", "items": [\(pairs)]}
        ]}
        """)
        let service = VisibleProductPricingService(httpClient: Self.client(answering: page))

        let result = try await service.products(for: 10, storefrontCode: "us")

        #expect(result.products.count == VisibleProductPricingService.maximumProductCount)
        #expect(result.products.last?.name == "Product 20")
        #expect(result.isTruncated)
    }

    @Test
    func asksForTheEnglishPageAndKeepsTheAnswerUntilForced() async throws {
        var requestCount = 0
        let client = MockHTTPClient { request in
            requestCount += 1
            #expect(request.url?.absoluteString == "https://apps.apple.com/gb/app/id\(Self.otterID)?l=en")
            #expect(request.value(forHTTPHeaderField: "User-Agent")?.isEmpty == false)
            return try Self.response(AppStorePageFixtures.otterInUnitedStates, to: request)
        }
        let service = VisibleProductPricingService(httpClient: client)

        let initial = try await service.products(for: Self.otterID, storefrontCode: "GBR")
        let cached = try await service.products(for: Self.otterID, storefrontCode: "gb")
        let refreshed = try await service.products(for: Self.otterID, storefrontCode: "gb", forceRefresh: true)

        #expect(cached == initial)
        #expect(refreshed.products == initial.products)
        #expect(requestCount == 2)
    }

    @Test
    func asksAgainAfterAPageThatCouldNotBeRead() async throws {
        let unreadablePage = AppStorePageFixtures.page(#"""
        {"data": [
          {"$kind": "Lockup", "adamId": "1276437113"},
          {"$kind": "OfferDisplayProperties", "adamId": "1276437113", "hasInAppPurchases": true}
        ]}
        """#)
        var pages = [unreadablePage, AppStorePageFixtures.otterInUnitedStates]
        let client = MockHTTPClient { request in
            try Self.response(pages.removeFirst(), to: request)
        }
        let service = VisibleProductPricingService(httpClient: client)

        await #expect(throws: VisibleProductPricingError.unreadablePurchases) {
            try await service.products(for: Self.otterID, storefrontCode: "us")
        }
        let result = try await service.products(for: Self.otterID, storefrontCode: "us")

        #expect(result.products.count == 5)
    }

    @Test
    func rejectsInvalidInputBeforeAsking() async {
        let client = MockHTTPClient { request in
            Issue.record("Unexpected request: \(String(describing: request.url))")
            throw OpenASOError.networkUnavailable
        }
        let service = VisibleProductPricingService(httpClient: client)

        await #expect(throws: VisibleProductPricingError.invalidAppStoreID) {
            try await service.products(for: 0, storefrontCode: "us")
        }
        await #expect(throws: VisibleProductPricingError.invalidStorefront) {
            try await service.products(for: 10, storefrontCode: "../us")
        }
    }

    private static func client(answering page: Data) -> MockHTTPClient {
        MockHTTPClient { request in try response(page, to: request) }
    }

    private static func response(_ page: Data, to request: URLRequest) throws -> (Data, URLResponse) {
        (page, makeHTTPURLResponse(url: try #require(request.url), statusCode: 200))
    }
}
