import Foundation
import OSLog
import SwiftData

final class AppStorefrontReviewService: Sendable {
    private let fetcher: AppStorefrontReviewFetcher

    init(httpClient: HTTPClient) {
        self.fetcher = AppStorefrontReviewFetcher(httpClient: httpClient)
    }

    static func normalizedStorefronts(from storefronts: [String]) -> [String] {
        Array(Set(storefronts.map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }.filter { !$0.isEmpty })).sorted()
    }

    func fetchReviewPages(
        appStoreID: Int64,
        storefront: String,
        handlePage: ([AppStorefrontReviewResult]) async throws -> Bool
    ) async throws -> Int {
        try await fetcher.fetchReviewPages(
            appStoreID: appStoreID,
            storefront: storefront,
            handlePage: handlePage
        )
    }

    /// Loads the new reviews of a country. A download that did not reach the
    /// last page goes on where it stopped, also behind reviews that are stored.
    /// - Parameters:
    ///   - download: How far an earlier refresh came. It is changed after every page.
    ///   - storedCount: How many public reviews of the country are stored.
    ///   - save: Stores a page and returns how many of its reviews are new.
    /// - Returns: How many reviews were loaded.
    func downloadReviews(
        appStoreID: Int64,
        storefront: String,
        download: ReviewDownload,
        storedCount: () async throws -> Int,
        save: ([AppStorefrontReviewResult]) async throws -> Int,
        didAdvance: (ReviewDownload) async throws -> Void
    ) async throws -> Int {
        var download = download
        var earlierNextPage = download.nextPage
        var seenReviewIDs = Set<String>()
        var fetchedCount = 0
        var page: Int? = 1

        while let current = page {
            let feedPage = try await fetcher.fetchPage(page: current, appStoreID: appStoreID, storefront: storefront)
            let reviews = feedPage.reviews.filter { seenReviewIDs.insert($0.reviewID).inserted }
            var isNewPage = false
            if !reviews.isEmpty {
                fetchedCount += reviews.count
                isNewPage = try await save(reviews) == reviews.count
            }
            if download.isUnverified {
                download.isUnverified = false
                if let lastPage = feedPage.lastPage {
                    let storedCount = try await storedCount()
                    let isMissingReviews = storedCount <= (lastPage - 1) * PublicReviewFeed.pageSize
                    earlierNextPage = isMissingReviews ? storedCount / PublicReviewFeed.pageSize + 1 : nil
                }
            }

            if reviews.isEmpty || current >= feedPage.lastPage ?? PublicReviewFeed.pageCount {
                page = nil
            } else if isNewPage {
                page = current + 1
            } else {
                page = earlierNextPage.map { max(current + 1, $0) }
            }
            if let next = page, next > PublicReviewFeed.pageCount { page = nil }
            download.nextPage = page
            try await didAdvance(download)
        }
        return fetchedCount
    }

    func upsert(
        _ results: [AppStorefrontReviewResult],
        storeApp: StoreApp,
        in modelContext: ModelContext
    ) throws -> Int {
        let results = try PublicReviewCopies.withoutCopies(results, in: modelContext)
        let existingReviews = try fetchReviews(for: results, in: modelContext)
        var storedCount = 0
        for result in results {
            let reviewKey = AppStorefrontReview.makeReviewKey(
                appStoreID: result.appStoreID,
                storefront: result.storefront,
                reviewID: result.reviewID
            )
            let review: AppStorefrontReview
            if let existing = existingReviews[reviewKey] {
                review = existing
            } else {
                review = AppStorefrontReview(
                    appStoreID: result.appStoreID,
                    storefront: result.storefront,
                    reviewID: result.reviewID,
                    reviewerName: result.reviewerName,
                    title: result.title,
                    content: result.content,
                    rating: result.rating,
                    reviewedAt: result.reviewedAt,
                    version: result.version,
                    source: result.source,
                    observedAt: result.observedAt,
                    storeApp: storeApp
                )
                modelContext.insert(review)
                storedCount += 1
            }

            if review.title != result.title || review.content != result.content {
                review.clearTranslation()
            }

            updateIfChanged(&review.reviewerName, result.reviewerName)
            updateIfChanged(&review.title, result.title)
            updateIfChanged(&review.content, result.content)
            updateIfChanged(&review.rating, result.rating)
            updateIfChanged(&review.reviewedAt, result.reviewedAt)
            updateIfChanged(&review.version, result.version)
            if review.source != result.source {
                review.source = result.source
            }
            updateIfChanged(&review.observedAt, result.observedAt)
            if review.storeApp?.persistentModelID != storeApp.persistentModelID {
                review.storeApp = storeApp
            }
            updateIfChanged(&review.ascReviewID, result.ascReviewID)
            updateIfChanged(&review.developerResponseID, result.developerResponseID)
            updateIfChanged(&review.developerResponseBody, result.developerResponseBody)
            updateIfChanged(&review.developerResponseState, result.developerResponseState)
            updateIfChanged(&review.developerResponseModifiedAt, result.developerResponseModifiedAt)
        }

        return storedCount
    }

    private func updateIfChanged<Value: Equatable>(_ value: inout Value, _ newValue: Value) {
        if value != newValue {
            value = newValue
        }
    }

    private func fetchReviews(
        for results: [AppStorefrontReviewResult],
        in modelContext: ModelContext
    ) throws -> [String: AppStorefrontReview] {
        let reviewKeys = results.map {
            AppStorefrontReview.makeReviewKey(
                appStoreID: $0.appStoreID,
                storefront: $0.storefront,
                reviewID: $0.reviewID
            )
        }
        guard !reviewKeys.isEmpty else {
            return [:]
        }
        let descriptor = FetchDescriptor<AppStorefrontReview>(
            predicate: #Predicate { review in
                reviewKeys.contains(review.reviewKey)
            }
        )
        return Dictionary(uniqueKeysWithValues: try modelContext.fetch(descriptor).map { ($0.reviewKey, $0) })
    }
}

struct AppStorefrontReviewRefreshOutcome: Sendable {
    let storefront: String
    let fetchedReviews: Int
    let storedReviews: Int
    let error: OpenASOError?
}

struct AppStorefrontReviewResult: Sendable, Hashable {
    let appStoreID: Int64
    let storefront: String
    let reviewID: String
    let reviewerName: String
    let title: String
    let content: String
    let rating: Int
    let reviewedAt: Date
    let version: String?
    let source: AppStorefrontReviewSource
    let observedAt: Date
    let ascReviewID: String?
    let developerResponseID: String?
    let developerResponseBody: String?
    let developerResponseState: String?
    let developerResponseModifiedAt: Date?

    init(
        appStoreID: Int64,
        storefront: String,
        reviewID: String,
        reviewerName: String,
        title: String,
        content: String,
        rating: Int,
        reviewedAt: Date,
        version: String?,
        source: AppStorefrontReviewSource,
        observedAt: Date,
        ascReviewID: String? = nil,
        developerResponseID: String? = nil,
        developerResponseBody: String? = nil,
        developerResponseState: String? = nil,
        developerResponseModifiedAt: Date? = nil
    ) {
        self.appStoreID = appStoreID
        self.storefront = storefront
        self.reviewID = reviewID
        self.reviewerName = reviewerName
        self.title = title
        self.content = content
        self.rating = rating
        self.reviewedAt = reviewedAt
        self.version = version
        self.source = source
        self.observedAt = observedAt
        self.ascReviewID = ascReviewID
        self.developerResponseID = developerResponseID
        self.developerResponseBody = developerResponseBody
        self.developerResponseState = developerResponseState
        self.developerResponseModifiedAt = developerResponseModifiedAt
    }
}

private struct AppStorefrontReviewFetcher: Sendable {
    private let httpClient: HTTPClient

    init(httpClient: HTTPClient) {
        self.httpClient = httpClient
    }

    func fetchReviewPages(
        appStoreID: Int64,
        storefront: String,
        handlePage: ([AppStorefrontReviewResult]) async throws -> Bool
    ) async throws -> Int {
        let normalizedStorefront = storefront.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var seenReviewIDs = Set<String>()
        var fetchedCount = 0

        for page in 1 ... PublicReviewFeed.pageCount {
            let feedPage = try await fetchPage(
                page: page,
                appStoreID: appStoreID,
                storefront: normalizedStorefront
            )
            let newReviews = feedPage.reviews.filter { review in
                seenReviewIDs.insert(review.reviewID).inserted
            }
            guard !newReviews.isEmpty else {
                break
            }

            fetchedCount += newReviews.count
            guard try await handlePage(newReviews), page < feedPage.lastPage ?? PublicReviewFeed.pageCount else {
                break
            }
        }

        return fetchedCount
    }

    /// A page behind the last one is empty, also when Apple refuses to answer for it.
    func fetchPage(
        page: Int,
        appStoreID: Int64,
        storefront: String
    ) async throws -> ReviewFeedPage {
        var request = URLRequest(url: try makeReviewsURL(page: page, appStoreID: appStoreID, storefront: storefront))
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await httpClient.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw OpenASOError.unexpectedResponse }
        guard (200 ..< 300).contains(response.statusCode) else {
            if page > 1, response.statusCode == 400 || response.statusCode == 404 {
                return ReviewFeedPage(reviews: [], lastPage: nil)
            }
            throw OpenASOError.status(response.statusCode, from: request.url?.host())
        }
        let payload = try Self.decoder.decode(CustomerReviewsFeedResponse.self, from: data)
        let observedAt = Date()
        let reviews = payload.feed.entries.map {
            AppStorefrontReviewResult(
                appStoreID: appStoreID,
                storefront: storefront,
                reviewID: $0.id.label,
                reviewerName: $0.author.name.label,
                title: $0.title.label,
                content: $0.content.label,
                rating: Int($0.rating.label) ?? 0,
                reviewedAt: Self.reviewDate(from: $0.updated.label) ?? observedAt,
                version: $0.version?.label,
                source: .iTunesCustomerReviewsRSS,
                observedAt: observedAt
            )
        }
        .filter { (1...5).contains($0.rating) && !$0.reviewID.isEmpty }
        return ReviewFeedPage(reviews: reviews, lastPage: payload.feed.lastPage)
    }

    private func makeReviewsURL(page: Int, appStoreID: Int64, storefront: String) throws -> URL {
        var components = URLComponents(string: "https://itunes.apple.com/rss/customerreviews/page=\(page)/id=\(appStoreID)/sortby=mostrecent/json")!
        components.queryItems = [
            URLQueryItem(name: "cc", value: storefront)
        ]

        guard let url = components.url else {
            throw OpenASOError.unexpectedResponse
        }
        return url
    }

    private static let decoder = JSONDecoder()

    private static func reviewDate(from value: String) -> Date? {
        try? Date(value, strategy: .iso8601)
    }
}

private struct ReviewFeedPage {
    let reviews: [AppStorefrontReviewResult]
    /// Nil when the feed does not say how many pages it has.
    let lastPage: Int?
}

private struct CustomerReviewsFeedResponse: Decodable {
    let feed: CustomerReviewsFeed
}

private struct CustomerReviewsFeed: Decodable {
    let entry: OneOrMany<CustomerReviewEntry>?
    let link: OneOrMany<CustomerReviewsLink>?

    var entries: [CustomerReviewEntry] {
        entry?.values ?? []
    }

    /// Its link looks like "…/customerreviews/page=4/id=…". It is empty without reviews.
    var lastPage: Int? {
        guard let last = link?.values.first(where: { $0.attributes.rel == "last" })?.attributes.href,
              let page = last.firstMatch(of: /\/page=(\d+)\//).flatMap({ Int($0.1) }), page > 0
        else { return nil }
        return min(page, PublicReviewFeed.pageCount)
    }
}

private struct CustomerReviewsLink: Decodable {
    struct Attributes: Decodable {
        let rel: String?
        let href: String?
    }

    let attributes: Attributes
}

private struct CustomerReviewEntry: Decodable {
    let author: CustomerReviewAuthor
    let updated: LabeledValue
    let rating: LabeledValue
    let version: LabeledValue?
    let id: LabeledValue
    let title: LabeledValue
    let content: LabeledValue

    enum CodingKeys: String, CodingKey {
        case author
        case updated
        case rating = "im:rating"
        case version = "im:version"
        case id
        case title
        case content
    }
}

private struct CustomerReviewAuthor: Decodable {
    let name: LabeledValue
}

private struct LabeledValue: Decodable {
    let label: String
}

private enum OneOrMany<Value: Decodable>: Decodable {
    case one(Value)
    case many([Value])

    var values: [Value] {
        switch self {
        case .one(let value):
            return [value]
        case .many(let values):
            return values
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let values = try? container.decode([Value].self) {
            self = .many(values)
        } else {
            self = .one(try container.decode(Value.self))
        }
    }
}
