import Foundation
import SwiftData
import Testing
@testable import OpenASO

struct ReviewPageTests {
    private let modelStore: BackgroundModelStore

    init() throws {
        modelStore = BackgroundModelStore(modelContainer: try ModelContainerFactory.makeModelContainer(isStoredInMemoryOnly: true))
    }

    private func store(_ makeReviews: @Sendable () -> [AppStorefrontReview]) async throws {
        try await modelStore.write { modelContext in
            for review in makeReviews() { modelContext.insert(review) }
        }
    }

    private func load(_ filter: ReviewFilter, count: Int? = 25) async throws -> ReviewPage {
        try await modelStore.read { try ReviewPage.load(filter, count: count, in: $0) }
    }

    private func ids(_ filter: ReviewFilter) async throws -> [String] {
        try await load(filter).reviews.map(\.reviewID)
    }

    @Test
    func aPageHasTheNewestReviewsThatMatchAndCountsAll() async throws {
        try await store {
            (0..<6).map { index in
                makeStoredReview(index, storefront: index == 5 ? "gb" : index == 0 ? "usa" : "us", rating: index == 4 ? 4 : 5)
            } + [makeStoredReview(7, appStoreID: 1_230)] // Its key follows those of the first app.
        }

        let everything = try await load(ReviewFilter(appStoreID: 123))
        #expect(everything.reviews.map(\.reviewID) == ["5", "4", "3", "2", "1", "0"])
        #expect(everything.summary.countText == "6 reviews")

        let filter = ReviewFilter(appStoreID: 123, storefrontCode: "us", stars: ReviewStars([5]))
        let firstTwo = try await load(filter, count: 2)
        #expect(firstTwo.reviews.map(\.reviewID) == ["3", "2"])
        #expect(firstTwo.summary.countText == "4 of 6 reviews")
        #expect(try await load(filter, count: nil).reviews.map(\.reviewID) == ["3", "2", "1", "0"])

        #expect(try await load(ReviewFilter(appStoreID: 123, period: .last7Days)).summary.countText == "0 of 6 reviews")
        #expect(try await load(ReviewFilter(appStoreID: 12)) == .empty)
    }

    @Test
    func severalLevelsOfStarsCanBeShownTogether() async throws {
        try await store { (1...5).map { makeStoredReview($0, rating: $0) } }

        #expect(try await ids(ReviewFilter(appStoreID: 123, stars: .oneAndTwo)) == ["2", "1"])
        #expect(try await ids(ReviewFilter(appStoreID: 123, stars: ReviewStars([1, 3, 5]))) == ["5", "3", "1"])
        #expect(try await ids(ReviewFilter(appStoreID: 123, stars: .all)).count == 5)
    }

    @Test
    func theCountryIsKnownToHaveReviewsWhateverElseLimitsTheList() async throws {
        try await store { [makeStoredReview(1, storefront: "de", rating: 5)] }

        let germany = try await load(ReviewFilter(appStoreID: 123, storefrontCode: "de", stars: .oneAndTwo))
        #expect(germany.reviews.isEmpty)
        #expect(germany.summary.countryHasReviews)
        #expect(try await !load(ReviewFilter(appStoreID: 123, storefrontCode: "fr")).summary.countryHasReviews)
        #expect(try await load(ReviewFilter(appStoreID: 123)).summary.countryHasReviews)
    }

    // MARK: - Search

    @Test
    func theSearchLooksInTitleTextTranslationAndAnswer() async throws {
        try await store {
            let translatedTitle = makeStoredReview(3)
            translatedTitle.translatedTitle = "Works with Google"
            let translatedText = makeStoredReview(4)
            translatedText.translatedContent = "google calendar"
            let answer = makeStoredReview(5)
            answer.developerResponseBody = "GOOGLE sign-in is back."
            return [
                makeStoredReview(0), makeStoredReview(1, title: "Google login"), makeStoredReview(2, content: "It asks for google."),
                translatedTitle, translatedText, answer
            ]
        }

        let page = try await load(ReviewFilter(appStoreID: 123, searchText: "google"))
        #expect(page.reviews.map(\.reviewID) == ["5", "4", "3", "2", "1"])
        #expect(page.summary.countText == "5 of 6 reviews")
        #expect(try await ids(ReviewFilter(appStoreID: 123, searchText: "outlook")).isEmpty)
    }

    @Test
    func theSearchIgnoresCaseAccentsAndTheKindOfApostrophe() async throws {
        try await store {
            [
                makeStoredReview(1, content: "Die Übersicht fehlt"),
                makeStoredReview(2, content: "It doesn’t work"),
                makeStoredReview(3, content: "It doesn't work")
            ]
        }

        #expect(try await ids(ReviewFilter(appStoreID: 123, searchText: "ubersicht")) == ["1"])
        #expect(try await ids(ReviewFilter(appStoreID: 123, searchText: "Doesn't")) == ["3", "2"])
        #expect(try await ids(ReviewFilter(appStoreID: 123, searchText: "doesn’t")) == ["3", "2"])
    }

    @Test
    func searchCountryStarsAndNeedsReplyWorkTogether() async throws {
        try await store {
            let answered = makeStoredReview(4, storefront: "de", rating: 1, content: "Google fehlt")
            answered.developerResponseBody = "Danke"
            return [
                makeStoredReview(1, storefront: "de", rating: 1, content: "Google fehlt"),
                makeStoredReview(2, storefront: "de", rating: 5, content: "Google klappt"),
                makeStoredReview(3, storefront: "us", rating: 1, content: "Google is missing"),
                answered
            ]
        }

        #expect(try await ids(ReviewFilter(
            appStoreID: 123, storefrontCode: "de", stars: .oneAndTwo, needsReply: true, searchText: "google"
        )) == ["1"])
    }

    // MARK: - App Store Connect

    private func makePublicReview(
        _ number: Int, storefront: String = "de", title: String, content: String, reviewer: String
    ) -> AppStorefrontReview {
        makeStoredReview(
            number, storefront: storefront, title: title, content: content, reviewer: reviewer,
            source: .iTunesCustomerReviewsRSS
        )
    }

    @Test
    func aReviewFromBothPlacesIsShownOnce() async throws {
        try await store {
            [
                makeStoredReview(1, storefront: "de", title: "Super", content: "Gut", reviewer: "Maya"),
                // The same one from the public App Store, where it has another ID.
                makePublicReview(101, title: " Super", content: "Gut ", reviewer: "Maya "),
                // Other reviews, although nearly everything is the same.
                makePublicReview(102, storefront: "fr", title: "Super", content: "Gut", reviewer: "Maya"),
                makePublicReview(103, title: "Prima", content: "Gut", reviewer: "Maya"),
                makePublicReview(104, title: "Super", content: "Gut", reviewer: "Noah"),
                makePublicReview(105, title: "Super", content: "Noch besser", reviewer: "Maya")
            ]
        }

        let page = try await load(ReviewFilter(appStoreID: 123))
        #expect(page.reviews.map(\.reviewID) == ["105", "104", "103", "102", "1"])
        #expect(page.summary.countText == "5 reviews")
        #expect(page.summary.hasAppStoreConnectReviews)
        #expect(try await load(ReviewFilter(appStoreID: 123, storefrontCode: "de")).summary.matchingCount == 4)
    }

    @Test
    func onlyReviewsFromAppStoreConnectCanNeedAReply() async throws {
        try await store { [makeStoredReview(1, source: .iTunesCustomerReviewsRSS), makeStoredReview(2, source: .iTunesCustomerReviewsRSS)] }
        let filter = ReviewFilter(appStoreID: 123, needsReply: true)
        let publicReviews = try await load(filter)
        #expect(publicReviews.reviews.count == 2)
        #expect(!publicReviews.summary.hasAppStoreConnectReviews)

        try await store {
            let answered = makeStoredReview(4)
            answered.developerResponseBody = "Thanks"
            return [makeStoredReview(3), answered]
        }
        #expect(try await ids(filter) == ["3"])
    }

    // MARK: - Apple's limit

    @Test
    func fullPublicListsAreFound() async throws {
        try await store {
            (0..<460).map { makeStoredReview($0, storefront: "us", source: .iTunesCustomerReviewsRSS) }
                + (500..<520).map { makeStoredReview($0, storefront: "de", source: .iTunesCustomerReviewsRSS) }
        }

        #expect(try await load(ReviewFilter(appStoreID: 123)).summary.reachesPublicLimit)
        #expect(try await load(ReviewFilter(appStoreID: 123, storefrontCode: "us")).summary.reachesPublicLimit)
        #expect(try await !load(ReviewFilter(appStoreID: 123, storefrontCode: "de")).summary.reachesPublicLimit)

        // App Store Connect has all reviews.
        try await store { [makeStoredReview(900)] }
        #expect(try await !load(ReviewFilter(appStoreID: 123)).summary.reachesPublicLimit)
    }
}
