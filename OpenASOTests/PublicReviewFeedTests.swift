import Foundation
import SwiftData
import Testing
@testable import OpenASO

@MainActor
struct PublicReviewFeedTests {
    @Test
    func aDownloadEndsAfterTheLastPageThatAppleShares() async throws {
        let feed = Feed(reviewCount: 700)

        let reviews = try await feed.download()

        #expect(reviews.count == 500)
        #expect(feed.requestedPages == Array(1 ... 10))
    }

    @Test
    func anEmptyPageIsTheEndOfTheDownload() async throws {
        let feed = Feed(reviewCount: 80)

        let reviews = try await feed.download()

        #expect(reviews.count == 80)
        #expect(feed.requestedPages == [1, 2, 3])
    }

    @Test
    func aPageThatFailsIsStillAnError() async throws {
        let feed = Feed(reviewCount: 700, limitedPage: 4)

        await #expect(throws: OpenASOError.rateLimited) {
            _ = try await feed.download()
        }
        #expect(feed.requestedPages == [1, 2, 3, 4])
    }

    @Test
    func aCountryWithAsManyReviewsAsAppleSharesIsAtTheLimit() throws {
        let modelContext = try makeModelContext()
        try insertReviews(500, storefront: "de", in: modelContext)
        try insertReviews(12, storefront: "gb", in: modelContext)
        try insertReviews(498, storefront: "us", in: modelContext)

        #expect(try PublicReviewFeed.storefrontsAtLimit(appStoreID: 1, in: modelContext) == ["de", "us"])
        #expect(try PublicReviewFeed.reachesLimit(appStoreID: 1, storefront: nil, in: modelContext))
        #expect(try PublicReviewFeed.reachesLimit(appStoreID: 1, storefront: "de", in: modelContext))
        #expect(try !PublicReviewFeed.reachesLimit(appStoreID: 1, storefront: "gb", in: modelContext))
    }

    @Test
    func manyCountriesWithFewReviewsAreNotAtTheLimit() throws {
        let modelContext = try makeModelContext()
        for storefront in ["at", "de", "fr", "gb", "us"] {
            try insertReviews(200, storefront: storefront, in: modelContext)
        }

        #expect(try PublicReviewFeed.storefrontsAtLimit(appStoreID: 1, in: modelContext).isEmpty)
    }

    @Test
    func reviewsOfOtherAppsAndFromAppStoreConnectDoNotCount() throws {
        let modelContext = try makeModelContext()
        try insertReviews(500, appStoreID: 11, storefront: "de", in: modelContext)
        try insertReviews(500, storefront: "de", source: .appStoreConnect, in: modelContext)
        try insertReviews(500, storefront: "us", in: modelContext)

        #expect(try PublicReviewFeed.storefrontsAtLimit(appStoreID: 1, in: modelContext) == ["us"])
    }

    @Test
    func theTextNamesTheLimit() {
        #expect(PublicReviewFeed.limitText == "Apple shares only the newest 500 public reviews per country.")
    }

    private func makeModelContext() throws -> ModelContext {
        ModelContext(try ModelContainerFactory.makeModelContainer(isStoredInMemoryOnly: true))
    }

    private func insertReviews(
        _ count: Int,
        appStoreID: Int64 = 1,
        storefront: String,
        source: AppStorefrontReviewSource = .iTunesCustomerReviewsRSS,
        in modelContext: ModelContext
    ) throws {
        for number in 0 ..< count {
            modelContext.insert(AppStorefrontReview(
                appStoreID: appStoreID,
                storefront: storefront,
                reviewID: "\(source.rawValue)-\(number)",
                reviewerName: "Maya",
                title: "Great app",
                content: "Works well.",
                rating: 5,
                reviewedAt: Date(timeIntervalSince1970: Double(number)),
                source: source
            ))
        }
        try modelContext.save()
    }
}

/// Answers like Apple's feed: 50 reviews on a page, no entries after the last
/// review, and an error for page 11.
@MainActor
private final class Feed {
    private let reviewCount: Int
    private let limitedPage: Int?
    private(set) var requestedPages: [Int] = []

    init(reviewCount: Int, limitedPage: Int? = nil) {
        self.reviewCount = reviewCount
        self.limitedPage = limitedPage
    }

    func download() async throws -> [AppStorefrontReviewResult] {
        let service = AppStorefrontReviewService(httpClient: MockHTTPClient { [self] request in
            try answer(to: request)
        })
        var reviews: [AppStorefrontReviewResult] = []
        let count = try await service.fetchReviewPages(appStoreID: 1, storefront: "us") { @MainActor page in
            reviews += page
            return true
        }
        #expect(count == reviews.count)
        return reviews
    }

    private func answer(to request: URLRequest) throws -> (Data, URLResponse) {
        let url = try #require(request.url)
        let page = try #require(url.path.firstMatch(of: #/page=(\d+)/#).flatMap { Int($0.1) })
        requestedPages.append(page)
        guard page <= 10 else {
            let error = "CustomerReviews RSS page depth is limited to 10"
            return (Data(error.utf8), makeHTTPURLResponse(url: url, statusCode: 400))
        }
        guard page != limitedPage else {
            return (Data(), makeHTTPURLResponse(url: url, statusCode: 429))
        }
        let numbers = (page - 1) * 50 ..< max((page - 1) * 50, min(page * 50, reviewCount))
        let entries = numbers.map { number in
            [
                "id": ["label": "\(number)"],
                "author": ["name": ["label": "Maya"]],
                "updated": ["label": "2026-05-01T12:00:00-07:00"],
                "im:rating": ["label": "5"],
                "title": ["label": "Great app"],
                "content": ["label": "Works well."],
            ] as [String: Any]
        }
        let feed = entries.isEmpty ? ["title": ["label": "Reviews"]] as [String: Any] : ["entry": entries]
        return (
            try JSONSerialization.data(withJSONObject: ["feed": feed]),
            makeHTTPURLResponse(url: url, statusCode: 200)
        )
    }
}
