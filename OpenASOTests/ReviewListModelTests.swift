import Foundation
import SwiftData
import Testing
@testable import OpenASO

@MainActor
struct ReviewListModelTests {
    @Test
    func reviewsStayUntilThoseOfTheNextFilterAreThere() async throws {
        let loads = ManualLoads<ReviewPage>()
        let model = ReviewListModel { _, _ in try await loads.load() }
        let first = makePage(0..<3)
        let all = Task { await model.show(ReviewFilter(appStoreID: 1)) }
        try await eventually { loads.count == 1 }
        #expect(model.state == .loading)
        loads.finish(0, with: .success(first))
        await all.value
        #expect(model.state == .loaded)
        #expect(model.reviews == first.reviews)
        let listID = model.listID

        let france = Task { await model.show(ReviewFilter(appStoreID: 1, storefrontCode: "fr")) }
        try await eventually { loads.count == 2 }
        #expect(model.isOutdated)
        #expect(model.reviews == first.reviews)
        #expect(model.listID == listID)
        loads.finish(1, with: .success(makePage(5..<6)))
        await france.value
        #expect(model.reviews.map(\.reviewID) == ["5"])
        #expect(model.listID != listID)
        #expect(!model.isOutdated)

        // Another app must not be shown with these.
        let otherApp = Task { await model.show(ReviewFilter(appStoreID: 2, storefrontCode: "fr")) }
        try await eventually { loads.count == 3 }
        #expect(model.reviews.isEmpty)
        #expect(model.summary == ReviewSummary())
        #expect(model.shownFilter == nil)
        loads.finish(2, with: .success(.empty))
        await otherApp.value
        #expect(model.state == .loaded)
    }

    @Test
    func onlyTheLoadThatStartedLastCounts() async throws {
        let loads = ManualLoads<ReviewPage>()
        let model = ReviewListModel { _, _ in try await loads.load() }
        let slow = Task { await model.show(ReviewFilter(appStoreID: 1, storefrontCode: "us")) }
        try await eventually { loads.count == 1 }
        let fast = Task { await model.show(ReviewFilter(appStoreID: 1, storefrontCode: "fr")) }
        try await eventually { loads.count == 2 }

        loads.finish(0, with: .success(makePage(0..<3)))
        await slow.value
        #expect(model.reviews.isEmpty)
        #expect(model.state == .loading)
        loads.finish(1, with: .success(makePage(7..<9)))
        await fast.value
        #expect(model.reviews.map(\.reviewID) == ["7", "8"])
        #expect(model.state == .loaded)
    }

    @Test
    func scrollingReadsMoreOfTheSameList() async throws {
        let model = ReviewListModel { _, count in makePage(0..<min(count, 70), of: 70) }
        await model.show(ReviewFilter(appStoreID: 1))
        let listID = model.listID
        #expect(model.reviews.count == 25)
        #expect(model.hasMore)

        await model.didShow(model.reviews[3])
        #expect(model.reviews.count == 25)
        await model.didShow(model.reviews[15])
        #expect(model.reviews.count == 50)
        await model.loadMore()
        #expect(model.reviews.count == 70)
        #expect(!model.hasMore)
        await model.loadMore()

        // New reviews in the database do not shorten the list.
        await model.show(ReviewFilter(appStoreID: 1))
        #expect(model.reviews.count == 70)
        #expect(model.listID == listID)
    }

    @Test
    func aFailedLoadOnlyKeepsReviewsOfItsFilter() async throws {
        let results = ManualLoads<ReviewPage>()
        let model = ReviewListModel { _, _ in try await results.load() }
        func run(_ result: Result<ReviewPage, any Error>, _ operation: @escaping @MainActor () async -> Void) async throws {
            let number = results.count
            let task = Task { await operation() }
            try await eventually { results.count == number + 1 }
            results.finish(number, with: result)
            await task.value
        }
        let failure = Result<ReviewPage, any Error>.failure(OpenASOError.providerUnavailable("No database."))

        try await run(.success(makePage(0..<2))) { await model.show(ReviewFilter(appStoreID: 1)) }
        try await run(failure) { await model.show(ReviewFilter(appStoreID: 1)) }
        let failed = ReviewListModel.State.failed(ErrorText("The saved reviews could not be read.", details: "No database."))
        #expect(model.state == failed)
        #expect(model.reviews.count == 2)

        try await run(failure) { await model.show(ReviewFilter(appStoreID: 1, stars: .oneAndTwo)) }
        #expect(model.state == failed)
        #expect(model.reviews.isEmpty)

        try await run(.success(makePage(4..<5))) { await model.retry() }
        #expect(model.state == .loaded)
        #expect(model.reviews.map(\.reviewID) == ["4"])
    }

    @Test
    func aCancelledLoadIsNoFailure() async throws {
        let loads = ManualLoads<ReviewPage>()
        let model = ReviewListModel { _, _ in try await loads.load() }
        let covered = Task { await model.show(ReviewFilter(appStoreID: 1)) }
        try await eventually { loads.count == 1 }
        covered.cancel()
        loads.finish(0, with: .failure(CancellationError()))
        await covered.value
        #expect(model.state == .loading)

        let shownAgain = Task { await model.show(ReviewFilter(appStoreID: 1)) }
        try await eventually { loads.count == 2 }
        loads.finish(1, with: .success(makePage(0..<2)))
        await shownAgain.value
        #expect(model.state == .loaded)
        #expect(model.reviews.count == 2)
    }

    @Test
    func moreReviewsArriveAlsoWhenTheEndOfTheListLeftTheScreen() async throws {
        let loads = ManualLoads<ReviewPage>()
        let model = ReviewListModel { _, _ in
            let page = try await loads.load()
            try Task.checkCancellation()
            return page
        }
        let first = Task { await model.show(ReviewFilter(appStoreID: 1)) }
        try await eventually { loads.count == 1 }
        loads.finish(0, with: .success(makePage(0..<25, of: 40)))
        await first.value

        let endOfList = Task { await model.loadMore() }
        try await eventually { loads.count == 2 }
        endOfList.cancel()
        loads.finish(1, with: .success(makePage(0..<40)))
        await endOfList.value
        #expect(model.reviews.count == 40)
    }

    // MARK: - Changed reviews

    @Test
    func aTranslatedReviewTakesThePlaceOfTheOldOne() async {
        let model = ReviewListModel { _, _ in makePage(0..<3) }
        await model.show(ReviewFilter(appStoreID: 1))
        let listID = model.listID
        model.update(translatedReview(1))
        #expect(model.reviews.map(\.translatedTitle) == [nil, "Good", nil])
        #expect(model.reviews.map(\.reviewID) == ["0", "1", "2"])
        #expect(model.listID == listID)

        model.update(translatedReview(9))
        #expect(model.reviews.count == 3)
    }

    @Test
    func aReviewNearTheEndOfALongListChangesInPlace() async {
        let model = ReviewListModel { _, count in makePage(0..<min(count, 200), of: 200) }
        await model.show(ReviewFilter(appStoreID: 1))
        while model.hasMore { await model.loadMore() }
        let listID = model.listID

        model.update(translatedReview(197))
        #expect(model.reviews.count == 200)
        #expect(model.reviews[197].translatedTitle == "Good")
        #expect(model.listID == listID)
    }

    @Test
    func aLoadThatBeganBeforeAChangeDoesNotTakeItBack() async throws {
        let loads = ManualLoads<ReviewPage>()
        let model = ReviewListModel { _, _ in try await loads.load() }
        func show(_ result: ReviewPage, during change: () -> Void = {}) async throws {
            let number = loads.count
            let load = Task { await model.show(ReviewFilter(appStoreID: 1)) }
            try await eventually { loads.count == number + 1 }
            change()
            loads.finish(number, with: .success(result))
            await load.value
        }
        try await show(makePage(0..<3))

        try await show(makePage(0..<3)) { model.update(translatedReview(1)) }
        #expect(model.reviews.map(\.translatedTitle) == [nil, "Good", nil])

        // The next load began after the change, so the database is right.
        try await show(makePage(0..<3))
        #expect(model.reviews.map(\.translatedTitle) == [nil, nil, nil])
    }

    @Test
    func aChangedReviewKeepsItsLanguage() async {
        let german = makeStoredReview(1, appStoreID: 1)
        german.assumedLanguageCode = "de"
        german.assumedLanguageConfidence = 0.9
        let page = ReviewPage(reviews: [AppStoreReviewValue(german)], summary: ReviewSummary(matchingCount: 1, totalCount: 1))
        let model = ReviewListModel { _, _ in page }
        await model.show(ReviewFilter(appStoreID: 1))

        // The database only has the language when a refresh found it out.
        german.assumedLanguageCode = nil
        german.assumedLanguageConfidence = nil
        german.developerResponseBody = "Danke"
        model.update(AppStoreReviewValue(german))
        #expect(model.reviews[0].reply == "Danke")
        #expect(model.reviews[0].languageCode == "de")
    }

    private func translatedReview(_ number: Int) -> AppStoreReviewValue {
        let review = makeStoredReview(number, appStoreID: 1)
        review.translatedTitle = "Good"
        return AppStoreReviewValue(review)
    }
}
