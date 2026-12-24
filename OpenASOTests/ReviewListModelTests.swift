import Foundation
import SwiftData
import Testing
@testable import OpenASO

@MainActor
struct ReviewListModelTests {
    // MARK: - Reading

    @Test
    func aPageHasTheNewestReviewsThatMatchAndCountsAll() async throws {
        let modelStore = BackgroundModelStore(modelContainer: try ModelContainerFactory.makeModelContainer(isStoredInMemoryOnly: true))
        try await modelStore.write { modelContext in
            for index in 0..<6 {
                modelContext.insert(makeStoredReview(
                    index,
                    storefront: index == 5 ? "gb" : index == 0 ? "usa" : "us",
                    rating: index == 4 ? 4 : 5,
                    source: index == 3 ? .iTunesCustomerReviewsRSS : .appStoreConnect
                ))
            }
            // Its reviews are stored next to those of the first app.
            modelContext.insert(makeStoredReview(7, appStoreID: 1_230))
        }
        func load(_ filter: ReviewFilter, count: Int = 25) async throws -> ReviewPage {
            try await modelStore.read { try ReviewPage.load(filter, count: count, in: $0) }
        }

        let everything = try await load(ReviewFilter(appStoreID: 123))
        #expect(everything.reviews.map(\.reviewID) == ["5", "4", "3", "2", "1", "0"])
        #expect(everything.totalCount == 6)

        let filter = ReviewFilter(appStoreID: 123, storefrontCode: "us", rating: .five, source: .appStoreConnect)
        let firstTwo = try await load(filter, count: 2)
        #expect(firstTwo.reviews.map(\.reviewID) == ["2", "1"])
        #expect(firstTwo.totalCount == 3)
        #expect(try await load(filter, count: 3).reviews.map(\.reviewID) == ["2", "1", "0"])

        #expect(try await load(ReviewFilter(appStoreID: 123, timeFrame: .last7Days)).totalCount == 0)
        #expect(try await load(ReviewFilter(appStoreID: 12)) == .empty)
    }

    // MARK: - List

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
        #expect(model.state == .loading)
        #expect(model.reviews == first.reviews)
        #expect(model.listID == listID)
        loads.finish(1, with: .success(makePage(5..<6)))
        await france.value
        #expect(model.reviews.map(\.reviewID) == ["5"])
        #expect(model.listID != listID)

        // Another app must not be shown with these.
        let otherApp = Task { await model.show(ReviewFilter(appStoreID: 2, storefrontCode: "fr")) }
        try await eventually { loads.count == 3 }
        #expect(model.reviews.isEmpty)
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
        #expect(model.state == .failed)
        #expect(model.reviews.count == 2)

        try await run(failure) { await model.show(ReviewFilter(appStoreID: 1, rating: .one)) }
        #expect(model.state == .failed)
        #expect(model.reviews.isEmpty)

        try await run(.success(makePage(4..<5))) { await model.retry() }
        #expect(model.state == .loaded)
        #expect(model.reviews.map(\.reviewID) == ["4"])
    }

    @Test
    func aTranslatedReviewTakesThePlaceOfTheOldOne() async {
        let model = ReviewListModel { _, _ in makePage(0..<3) }
        await model.show(ReviewFilter(appStoreID: 1))
        let translated = makeStoredReview(1, appStoreID: 1)
        translated.translatedTitle = "Good"
        model.update(AppStoreReviewValue(translated))
        #expect(model.reviews.map(\.translatedTitle) == [nil, "Good", nil])
        #expect(model.reviews.map(\.reviewID) == ["0", "1", "2"])

        model.update(AppStoreReviewValue(makeStoredReview(9, appStoreID: 1)))
        #expect(model.reviews.count == 3)
    }
}

private func makeStoredReview(
    _ number: Int, appStoreID: Int64 = 123, storefront: String = "us", rating: Int = 5,
    source: AppStorefrontReviewSource = .appStoreConnect
) -> AppStorefrontReview {
    AppStorefrontReview(
        appStoreID: appStoreID,
        storefront: storefront,
        reviewID: "\(number)",
        reviewerName: "Reviewer \(number)",
        title: "Review \(number)",
        content: "Body \(number)",
        rating: rating,
        reviewedAt: Date(timeIntervalSince1970: Double(1_000 + number)),
        source: source
    )
}

private func makePage(_ numbers: Range<Int>, of totalCount: Int? = nil) -> ReviewPage {
    ReviewPage(
        reviews: numbers.map { AppStoreReviewValue(makeStoredReview($0, appStoreID: 1)) },
        totalCount: totalCount ?? numbers.count
    )
}
