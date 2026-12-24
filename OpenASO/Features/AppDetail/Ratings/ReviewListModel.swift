import Foundation
import Observation

/// The newest reviews that match a filter. More are read while the list scrolls.
@Observable
@MainActor
final class ReviewListModel {
    typealias Load = @Sendable (_ filter: ReviewFilter, _ count: Int) async throws -> ReviewPage

    enum State: Equatable {
        case loading
        case loaded
        case failed(ErrorText)
    }

    private static let firstCount = 25

    private(set) var reviews: [AppStoreReviewValue] = []
    private(set) var summary = ReviewSummary()
    private(set) var state = State.loading
    /// Which reviews are in the list. Nil until the first ones of an app were read.
    private(set) var shownFilter: ReviewFilter?
    /// Changes when the reviews of another filter take over.
    private(set) var listID = 0

    let translator = ReviewTranslator()
    /// The last request for the cursor that the search field answered.
    @ObservationIgnored var answeredSearchRequest = 0

    @ObservationIgnored private let load: Load
    @ObservationIgnored private var filter: ReviewFilter?
    /// How many reviews the list should have.
    @ObservationIgnored private var count = firstCount
    @ObservationIgnored private var lastLoad = 0
    /// Reviews that changed while a load was running, which may not know about it.
    @ObservationIgnored private var changes: [AppStoreReviewValue.ID: AppStoreReviewValue] = [:]

    init(load: @escaping Load) {
        self.load = load
    }

    convenience init(modelStore: BackgroundModelStore?) {
        self.init { filter, count in
            guard let modelStore else {
                throw OpenASOError.providerUnavailable("The background model store is unavailable.")
            }
            return try await modelStore.read { try ReviewPage.load(filter, count: count, in: $0) }
        }
    }

    var hasMore: Bool { reviews.count < summary.matchingCount }

    /// Whether the list still has the reviews of the filter before.
    var isOutdated: Bool { state == .loading && !reviews.isEmpty }

    /// Reads the reviews, also when the filter is the same. Until then the old
    /// ones stay, unless they belong to another app.
    func show(_ newFilter: ReviewFilter) async {
        if newFilter != filter {
            if newFilter.appStoreID != filter?.appStoreID {
                translator.stop()
                shownFilter = nil
                show(.empty)
            }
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
        // The end of the list, which asks for this, can leave the screen while the
        // reviews are read. Its task then ends, and nothing would ask for them again.
        await Task { await read() }.value
    }

    /// Shows a translation or an answer without reading the list again.
    func update(_ review: AppStoreReviewValue) {
        changes[review.id] = review
        reviews = applyingChanges(to: reviews)
    }

    /// Only the load that started last counts, whatever order they end in.
    private func read() async {
        guard let filter else { return }
        lastLoad += 1
        let number = lastLoad
        changes = [:]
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
            // A cancelled load is followed by another one when the page comes back.
            guard number == lastLoad, !Task.isCancelled else { return }
            // Reviews of another filter must not stay under this one.
            if filter != shownFilter { show(.empty) }
            state = .failed(ErrorText("The saved reviews could not be read.", details: ErrorText(error).message))
        }
    }

    private func show(_ page: ReviewPage) {
        let newReviews = applyingChanges(to: page.reviews)
        if reviews != newReviews { reviews = newReviews }
        if summary != page.summary { summary = page.summary }
    }

    private func applyingChanges(to reviews: [AppStoreReviewValue]) -> [AppStoreReviewValue] {
        guard !changes.isEmpty else { return reviews }
        return reviews.map { review in
            guard var changed = changes[review.id] else { return review }
            // Only a load finds out the language of a review.
            changed.assumedLanguageCode = changed.assumedLanguageCode ?? review.assumedLanguageCode
            changed.assumedLanguageConfidence = changed.assumedLanguageConfidence ?? review.assumedLanguageConfidence
            return changed
        }
    }
}
