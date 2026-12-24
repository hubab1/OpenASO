import CryptoKit
import Foundation
import Testing
@testable import OpenASO

struct ReviewFilterTests {
    @Test
    func theClosedMenuSaysWhatIsTicked() {
        #expect(ReviewStars.all.title == "All Stars")
        #expect(ReviewStars([1]).title == "1 Star")
        #expect(ReviewStars([4]).title == "4 Stars")
        #expect(ReviewStars.oneAndTwo.title == "1, 2 Stars")
        #expect(ReviewStars([5, 1, 3]).title == "1, 3, 5 Stars")

        var filter = ReviewFilterState()
        filter.needsReply = true
        #expect(filter.menuTitle(offersNeedsReply: true) == "Needs Reply")
        #expect(filter.menuTitle(offersNeedsReply: false) == "All Stars")
        filter.stars = .oneAndTwo
        #expect(filter.menuTitle(offersNeedsReply: true) == "1, 2 Stars, Needs Reply")
    }

    @Test
    func tickingAllLevelsIsTheSameAsNone() {
        var stars = ReviewStars.all
        for level in 1...4 { stars = stars.toggling(level) }
        #expect(stars == ReviewStars([1, 2, 3, 4]))
        #expect(stars.toggling(5) == .all)
        #expect(ReviewStars([2]).toggling(2) == .all)
    }

    @Test @MainActor
    func theFilterFollowsTheChoicesOnThePage() {
        let options = AppDetailOptions()
        options.reviewSearchText = "  google "
        options.reviewFilters = ReviewFilterState(period: .last30Days, stars: .oneAndTwo, needsReply: true)

        #expect(ReviewFilter(appStoreID: 1, storefrontCode: "de", options: options, canReply: true) == ReviewFilter(
            appStoreID: 1, storefrontCode: "de", period: .last30Days, stars: .oneAndTwo, needsReply: true, searchText: "google"
        ))
        // Nobody can answer the reviews of another developer's app.
        #expect(!ReviewFilter(appStoreID: 1, storefrontCode: nil, options: options, canReply: false).needsReply)
    }
}

struct AppStoreReviewValueTests {
    @Test
    func theStateOfAnAnswerIsWrittenInPlainWords() {
        func text(_ state: String?) -> String? {
            let review = makeStoredReview(1)
            review.developerResponseBody = "Thanks"
            review.developerResponseState = state
            return AppStoreReviewValue(review).replyState?.text
        }

        #expect(text("PUBLISHED") == "Live on the App Store")
        #expect(text("PENDING_PUBLISH") == "Sent. Can take up to 24 hours to appear.")
        #expect(text("SOMETHING_NEW") == "Sent. Can take up to 24 hours to appear.")
        #expect(text(nil) == nil)
    }

    @Test
    func aCopiedReviewHasEverythingOnTheCard() {
        let review = makeStoredReview(1, storefront: "de", rating: 2, title: "Schade", content: "Google fehlt.", reviewer: "Maya")
        review.version = "2.4"
        let day = DisplayText.day(review.reviewedAt)
        #expect(AppStoreReviewValue(review).copyText(showsTranslation: false) == """
            Schade

            2 out of 5 stars · \(day) · Germany · Maya · Version 2.4

            Google fehlt.
            """)

        review.translatedTitle = "Too bad"
        review.translatedContent = "Google is missing."
        review.developerResponseBody = "It is back."
        #expect(AppStoreReviewValue(review).copyText(showsTranslation: true) == """
            Schade

            2 out of 5 stars · \(day) · Germany · Maya · Version 2.4

            Google fehlt.

            Translation:
            Too bad
            Google is missing.

            Developer Response:
            It is back.
            """)
    }

    @Test
    func aReviewWithoutACountryNamesNone() {
        #expect(AppStoreReviewValue(makeStoredReview(1, storefront: "")).country == nil)
        #expect(AppStoreReviewValue(makeStoredReview(1, storefront: "GBR")).country?.name == "United Kingdom")
    }
}

struct ReviewReplyTextTests {
    @Test
    func onlyANewTextCanBeSent() {
        var reply = ReviewReplyText(sentText: nil)
        #expect(!reply.canBeSent)
        reply.text = "  \n"
        #expect(!reply.canBeSent)
        #expect(!reply.hasChanges)
        reply.text = "Thanks"
        #expect(reply.canBeSent)
        #expect(reply.hasChanges)

        var edited = ReviewReplyText(sentText: "Thanks")
        #expect(edited.text == "Thanks")
        #expect(!edited.canBeSent)
        edited.text = "Thanks "
        #expect(!edited.hasChanges)
        edited.text = ""
        #expect(edited.hasChanges)
        #expect(!edited.canBeSent)
    }

    @Test
    func aReplyThatAppleRemovedCanBeSentAgain() {
        var reply = ReviewReplyText(sentText: "Thanks", wasRemoved: true)
        #expect(reply.canBeSent)
        #expect(!reply.hasChanges)
        reply.text = ""
        #expect(!reply.canBeSent)
    }

    @Test
    func theCountAppearsNearTheLimit() {
        var reply = ReviewReplyText(sentText: nil)
        reply.text = String(repeating: "a", count: 5_470)
        #expect(reply.countText == nil)
        reply.text = String(repeating: "a", count: 5_970)
        #expect(reply.countText == "\(5_970.formatted()) of \(5_970.formatted()) characters")
        #expect(reply.canBeSent)
        reply.text += "ab"
        #expect(reply.countText == "\(5_972.formatted()) of \(5_970.formatted()) characters. Shorten your reply by 2.")
        #expect(!reply.canBeSent)
    }
}

struct AppStoreConnectFailureTests {
    @Test(arguments: [
        OpenASOError.providerUnavailable("HTTP 401") as any Error,
        OpenASOError.providerUnavailable("App Store Connect private key must be PEM text or base64 DER."),
        CryptoKitError.incorrectParameterSize,
        CryptoKitASN1Error.invalidPEMDocument
    ])
    func aRefusedKeyLeadsToSettings(error: any Error) {
        let failure = AppStoreConnectFailure(error)
        #expect(failure.isAboutKey)
        #expect(failure.text.message == "App Store Connect didn't accept your key. Check it in Settings.")
        #expect(failure.text.details != nil)
    }

    @Test
    func everythingElseIsAPlainSentence() {
        let refused = AppStoreConnectFailure(OpenASOError.providerUnavailable("HTTP 403"))
        #expect(refused.isAboutKey)
        #expect(refused.text.message.hasPrefix("App Store Connect refused access with your key."))

        let offline = AppStoreConnectFailure(URLError(.notConnectedToInternet))
        #expect(!offline.isAboutKey)
        #expect(offline.text.message == "App Store Connect can't be reached. Check your internet connection and try again.")

        let broken = AppStoreConnectFailure(OpenASOError.providerUnavailable("HTTP 500"))
        #expect(!broken.isAboutKey)
        #expect(broken.text == ErrorText(
            "App Store Connect didn't answer as expected. Try again in a few minutes.", details: "HTTP 500"
        ))
    }
}

struct ReviewEmptyStateTests {
    private let stored = ReviewSummary(matchingCount: 0, totalCount: 163, countryHasReviews: true)

    private func state(_ change: (inout ReviewFilter) -> Void, summary: ReviewSummary? = nil) -> ReviewEmptyState {
        var filter = ReviewFilter(appStoreID: 1)
        change(&filter)
        return ReviewEmptyState(filter: filter, summary: summary ?? stored)
    }

    @Test
    func anAppWithoutReviewsOffersARefresh() {
        let state = state({ $0.storefrontCode = "de"; $0.searchText = "google" }, summary: ReviewSummary())
        #expect(state.title == "No Reviews Yet")
        #expect(state.actions == [.refresh])
    }

    @Test
    func aCountryWithoutReviewsOffersAllCountries() {
        var summary = stored
        summary.countryHasReviews = false
        let germany = state({ $0.storefrontCode = "de"; $0.stars = .oneAndTwo }, summary: summary)
        #expect(germany.title == "No reviews in Germany yet")
        #expect(germany.actions == [.showAllCountries])
        #expect(state({ $0.storefrontCode = "us" }, summary: summary).title == "No reviews in the United States yet")
    }

    @Test
    func aSearchWithoutAMatchOffersToClearIt() {
        let search = state { $0.searchText = "google" }
        #expect(search.title == "No reviews contain “google”")
        #expect(search.text == nil)
        #expect(search.actions == [.clearSearch])

        let inGermany = state { $0.searchText = "google"; $0.storefrontCode = "de" }
        #expect(inGermany.text == "Only reviews in Germany were searched.")
        #expect(inGermany.actions == [.clearSearch, .showAllCountries])

        let withStars = state { $0.searchText = "google"; $0.stars = .oneAndTwo }
        #expect(withStars.actions == [.clearSearch, .showAllReviews])
    }

    @Test
    func filtersWithoutAMatchOfferAllReviews() {
        let stars = state { $0.stars = .oneAndTwo; $0.storefrontCode = "de" }
        #expect(stars.title == "No Matching Reviews")
        #expect(stars.text == "Period or stars leave out all reviews in Germany.")
        #expect(stars.actions == [.showAllReviews])

        let answered = state { $0.needsReply = true }
        #expect(answered.title == "No Reviews Need a Reply")
        #expect(answered.actions == [.showAllReviews])
    }

    @Test
    func aRunningRefreshOfTheAppIsNamed() {
        func progress(_ status: AppRefreshStepStatus, phase: AppRefreshPhase = .refreshingReviews, total: Int = 10) -> AppRefreshProgress {
            let none = AppRefreshStepProgress.pending(total: 0)
            return AppRefreshProgress(
                id: UUID(), jobID: nil, appStoreID: 1, appName: "Granola", trigger: "manual", startedAt: .now, phase: phase,
                keywordProgress: none, metricsProgress: none, ratingsProgress: none,
                reviewsProgress: AppRefreshStepProgress(status: status, completed: 3, total: total, failureCount: 0)
            )
        }

        #expect(ReviewLoading(progress(.running), appStoreID: 1)?.text == "Loading reviews, 3 of 10 countries")
        #expect(ReviewLoading(progress(.pending, total: 1), appStoreID: 1)?.text == "Loading reviews…")
        #expect(ReviewLoading(progress(.completed), appStoreID: 1) == nil)
        #expect(ReviewLoading(progress(.running, phase: .failed), appStoreID: 1) == nil)
        #expect(ReviewLoading(progress(.running), appStoreID: 2) == nil)
        #expect(ReviewLoading(nil, appStoreID: 1) == nil)
    }
}
