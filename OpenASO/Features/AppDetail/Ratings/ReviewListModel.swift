import Foundation
import Observation
import SwiftData

/// Which reviews the list shows.
struct ReviewFilter: Hashable, Sendable {
    let appStoreID: Int64
    var storefrontCode: String?
    var period = Period.allTime
    var rating = ReviewRatingFilter.all
    /// Nil for reviews from everywhere.
    var source: AppStorefrontReviewSource?

    /// Whether the person asked for some reviews only, besides the country.
    var isLimited: Bool { period != .allTime || rating != .all }
}

/// The newest reviews that match a filter. More are read while the list scrolls.
@Observable
@MainActor
final class ReviewListModel {
    typealias Load = @Sendable (_ filter: ReviewFilter, _ count: Int) async throws -> ReviewPage

    enum State {
        case loading
        case loaded
        case failed
    }

    private static let firstCount = 25

    private(set) var reviews: [AppStoreReviewValue] = []
    private(set) var totalCount = 0
    private(set) var state = State.loading
    /// Changes when the reviews of another filter take over.
    private(set) var listID = 0

    @ObservationIgnored private let load: Load
    @ObservationIgnored private var filter: ReviewFilter?
    @ObservationIgnored private var shownFilter: ReviewFilter?
    /// How many reviews the list should have.
    @ObservationIgnored private var count = firstCount
    @ObservationIgnored private var lastLoad = 0

    init(load: @escaping Load) {
        self.load = load
    }

    convenience init(modelStore: BackgroundModelStore?) {
        self.init { filter, count in
            guard let modelStore else {
                throw OpenASOError.providerUnavailable("Reviews are unavailable until the model store is ready.")
            }
            return try await modelStore.read { try ReviewPage.load(filter, count: count, in: $0) }
        }
    }

    var hasMore: Bool { reviews.count < totalCount }

    /// Reads the reviews, also when the filter is the same. Until then the old
    /// ones stay, unless they belong to another app.
    func show(_ newFilter: ReviewFilter) async {
        if newFilter != filter {
            if newFilter.appStoreID != filter?.appStoreID { show(.empty) }
            filter = newFilter
            count = Self.firstCount
            state = .loading
        }
        await read()
    }

    func retry() async {
        state = .loading
        await read()
    }

    /// Call this when a review comes on screen. More are then there before the
    /// list ends.
    func didShow(_ review: AppStoreReviewValue) async {
        guard reviews.suffix(10).first?.id == review.id else { return }
        await loadMore()
    }

    /// Reads twice as many. Even a long list then only takes a few steps, and
    /// each of them sees one state of the database.
    func loadMore() async {
        guard hasMore, filter == shownFilter, count == reviews.count else { return }
        count *= 2
        await read()
    }

    /// Shows a translation or an answer without reading the list again.
    func update(_ review: AppStoreReviewValue) {
        guard let index = reviews.firstIndex(where: { $0.id == review.id }) else { return }
        reviews[index] = review
    }

    /// Only the load that started last counts, whatever order they end in.
    private func read() async {
        guard let filter else { return }
        lastLoad += 1
        let number = lastLoad
        do {
            let page = try await load(filter, count)
            guard number == lastLoad else { return }
            if filter != shownFilter {
                shownFilter = filter
                listID += 1
            }
            show(page)
            state = .loaded
        } catch {
            guard number == lastLoad else { return }
            // Reviews of another filter must not stay under this one.
            if filter != shownFilter { show(.empty) }
            state = .failed
        }
    }

    private func show(_ page: ReviewPage) {
        if reviews != page.reviews { reviews = page.reviews }
        if totalCount != page.totalCount { totalCount = page.totalCount }
    }
}

struct ReviewPage: Equatable, Sendable {
    static let empty = ReviewPage(reviews: [], totalCount: 0)

    let reviews: [AppStoreReviewValue]
    let totalCount: Int

    /// The newest `count` reviews.
    static func load(_ filter: ReviewFilter, count: Int, in modelContext: ModelContext) throws -> ReviewPage {
        let keys = StoredKeyRange(childrenOf: String(filter.appStoreID))
        let (firstKey, endKey) = (keys.first, keys.end)
        let storefronts = filter.storefrontCode.map(StorefrontCatalog.storefrontCodeAliases) ?? []
        let cutoffDate = filter.period.start() ?? .distantPast
        let rating = filter.rating.rating ?? 0
        let sourceRaw = filter.source?.rawValue ?? ""
        // One predicate for all of this takes the compiler too long.
        let isInRange = #Predicate<AppStorefrontReview> { review in
            review.reviewKey >= firstKey && review.reviewKey < endKey && review.reviewedAt >= cutoffDate
        }
        var descriptor = FetchDescriptor<AppStorefrontReview>(
            predicate: #Predicate { review in
                isInRange.evaluate(review)
                    && (storefronts.isEmpty || storefronts.contains(review.storefront))
                    && (rating == 0 || review.rating == rating)
                    && (sourceRaw.isEmpty || review.sourceRaw == sourceRaw)
            },
            sortBy: [SortDescriptor(\.reviewedAt, order: .reverse), SortDescriptor(\.reviewKey)]
        )
        descriptor.fetchLimit = count
        let reviews = try modelContext.fetch(descriptor).map(AppStoreReviewValue.init)
        descriptor.fetchLimit = nil
        return ReviewPage(
            reviews: reviews,
            totalCount: reviews.count < count ? reviews.count : try modelContext.fetchCount(descriptor)
        )
    }
}

struct AppStoreReviewValue: Identifiable, Hashable, Sendable {
    let reviewKey: String
    let appStoreID: Int64
    let storefront: String
    let reviewID: String
    let reviewerName: String
    let title: String
    let content: String
    let rating: Int
    let reviewedAt: Date
    let version: String?
    let sourceRaw: String
    let ascReviewID: String?
    let developerResponseID: String?
    let developerResponseBody: String?
    let developerResponseState: String?
    let developerResponseModifiedAt: Date?
    let translatedTitle: String?
    let translatedContent: String?
    let translationLanguage: String?
    let translatedAt: Date?
    let translationProviderRaw: String?
    let translationModelID: String?
    let assumedLanguageCode: String?
    let assumedLanguageConfidence: Double?

    var id: String { reviewKey }

    init(_ review: AppStorefrontReview) {
        self.reviewKey = review.reviewKey
        self.appStoreID = review.appStoreID
        self.storefront = StorefrontCatalog.normalizedStorefrontCode(review.storefront)
        self.reviewID = review.reviewID
        self.reviewerName = review.reviewerName
        self.title = review.title
        self.content = review.content
        self.rating = review.rating
        self.reviewedAt = review.reviewedAt
        self.version = review.version
        self.sourceRaw = review.sourceRaw
        self.ascReviewID = review.ascReviewID
        self.developerResponseID = review.developerResponseID
        self.developerResponseBody = review.developerResponseBody
        self.developerResponseState = review.developerResponseState
        self.developerResponseModifiedAt = review.developerResponseModifiedAt
        self.translatedTitle = review.translatedTitle
        self.translatedContent = review.translatedContent
        self.translationLanguage = review.translationLanguage
        self.translatedAt = review.translatedAt
        self.translationProviderRaw = review.translationProviderRaw
        self.translationModelID = review.translationModelID
        self.assumedLanguageCode = review.assumedLanguageCode
        self.assumedLanguageConfidence = review.assumedLanguageConfidence
    }

    var source: AppStorefrontReviewSource {
        AppStorefrontReviewSource(rawValue: sourceRaw) ?? .iTunesCustomerReviewsRSS
    }
}
