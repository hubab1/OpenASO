import Foundation
import SwiftData
import Testing
@testable import OpenASO

@MainActor
struct OwnReviewRefreshTests {
    // MARK: - All reviews

    @Test
    func anInterruptedDownloadGoesOnWithTheNextRefresh() async throws {
        let account = FakeAppStoreConnect(reviews: Self.reviews(6), pageSize: 2)
        await account.fail("cursor=2", status: 500)
        let fixture = try OwnReviewFixture(account: account)

        await #expect(throws: OpenASOError.self) { try await fixture.refresh() }
        #expect(try fixture.reviews().count == 2)

        await account.repair()
        #expect(try await fixture.refresh().stored == 4)
        #expect(try fixture.reviews().count == 6)
    }

    @Test
    func laterRefreshesStopAtTheFirstPageWithAKnownReview() async throws {
        let account = FakeAppStoreConnect(reviews: Self.reviews(6), pageSize: 2)
        let fixture = try OwnReviewFixture(account: account)
        try await fixture.refresh()
        await account.clearRequests()

        try await fixture.refresh()
        #expect(await account.requests.count == 1)
    }

    @Test
    func aGapAfterManyNewReviewsIsFilledLater() async throws {
        let account = FakeAppStoreConnect(reviews: Self.reviews(2), pageSize: 2)
        let fixture = try OwnReviewFixture(account: account)
        try await fixture.refresh()

        // Four new ones, of which only the newest two arrive.
        await account.set(Self.reviews(6))
        await account.fail("cursor=2", status: 500)
        await #expect(throws: OpenASOError.self) { try await fixture.refresh() }
        await account.repair()

        try await fixture.refresh()
        #expect(try fixture.reviews().count == 6)
    }

    @Test
    func beingOfflineDoesNotForgetThatAllReviewsAreThere() async throws {
        let account = FakeAppStoreConnect(reviews: Self.reviews(6), pageSize: 2)
        let fixture = try OwnReviewFixture(account: account)
        try await fixture.refresh()
        await account.fail("customerReviews", status: 503)
        await #expect(throws: OpenASOError.self) { try await fixture.refresh() }
        await account.repair()
        await account.clearRequests()

        try await fixture.refresh()
        #expect(await account.requests.count == 1)
    }

    @Test
    func aDeliveredReviewReplacesItsPublicCopy() async throws {
        let account = FakeAppStoreConnect(reviews: [.init(id: "own")])
        let fixture = try OwnReviewFixture(account: account)
        let copy = AppStorefrontReview.sample("public")
        copy.version = "1.2"
        try fixture.insert(copy, .sample("older", title: "Not delivered"))

        try await fixture.refresh()
        try await fixture.refresh()

        #expect(Set(try fixture.reviews().map(\.reviewID)) == ["own", "older"])
        #expect(try fixture.reviews().first { $0.reviewID == "own" }?.version == "1.2")
    }

    @Test
    func aKeyWithoutAccessToReviewsGetsItsOwnSentence() async throws {
        let account = FakeAppStoreConnect(reviews: Self.reviews(1))
        await account.fail("customerReviews", status: 403)
        let fixture = try OwnReviewFixture(account: account)

        do {
            try await fixture.refresh()
            Issue.record("The refresh should fail.")
        } catch {
            #expect(ErrorText(error).message.contains("isn't allowed to read reviews"))
            #expect(ErrorText(error).message.contains("Customer Support"))
        }
    }

    // MARK: - Waiting replies

    @Test
    func theStateOfAnOldWaitingReplyIsAsked() async throws {
        let (account, fixture) = try await waitingReplies(1)
        await account.set(Self.reviews(4, waiting: 1, state: "PUBLISHED"))
        await account.clearRequests()

        try await fixture.refresh()

        #expect(try fixture.states() == ["PUBLISHED"])
        #expect(await account.requests == ["/v1/apps/1/customerReviews?include=response&sort=-createdDate&limit=200", "/v1/customerReviews/r4?include=response"])
    }

    @Test
    func manyWaitingRepliesNeedOneRequest() async throws {
        let (account, fixture) = try await waitingReplies(8)
        await account.set(Self.reviews(20, waiting: 8, state: "PUBLISHED"))
        await account.clearRequests()

        try await fixture.refresh()

        #expect(try fixture.states() == Array(repeating: "PUBLISHED", count: 8))
        #expect(await account.requests.count == 2)
    }

    @Test
    func aPublicReplyIsNotAskedForAgain() async throws {
        let (account, fixture) = try await waitingReplies(1)
        await account.set(Self.reviews(4, waiting: 1, state: "PUBLISHED"))
        try await fixture.refresh()
        await account.clearRequests()

        try await fixture.refresh()
        #expect(await account.requests.count == 1)
    }

    @Test
    func aRefusedReplyIsShownAsSuchAndKeepsItsText() async throws {
        let (account, fixture) = try await waitingReplies(1)
        await account.set(Self.reviews(4))

        try await fixture.refresh()

        let review = try #require(try fixture.reviews().first { $0.reviewID == "r4" })
        #expect(review.developerResponseState == "REMOVED")
        #expect(review.developerResponseBody == "Thanks.")
        #expect(ReviewReplyState(code: review.developerResponseState)?.text.hasPrefix("Not on the App Store.") == true)
    }

    @Test
    func aReplyGoesWithItsReview() async throws {
        let (account, fixture) = try await waitingReplies(1)
        await account.set(Self.reviews(3))

        try await fixture.refresh()
        #expect(try fixture.states() == ["REMOVED"])
    }

    @Test
    func aReplyOfTheLastDayIsNotTakenForRefused() async throws {
        let (account, fixture) = try await waitingReplies(1)
        let context = ModelContext(fixture.container)
        let thisMorning = Date.now.addingTimeInterval(-12 * 60 * 60)
        try context.fetch(FetchDescriptor<AppStorefrontReview>()).forEach { $0.developerResponseModifiedAt = thisMorning }
        try context.save()
        await account.set(Self.reviews(4))

        try await fixture.refresh()
        #expect(try fixture.states() == ["PENDING_PUBLISH"])
    }

    @Test
    func aFailedQuestionAboutRepliesDoesNotFailTheRefresh() async throws {
        let (account, fixture) = try await waitingReplies(1)
        await account.fail("customerReviews/r4", status: 500)

        try await fixture.refresh()
        #expect(try fixture.states() == ["PENDING_PUBLISH"])
    }

    @Test
    func eachReplyStateHasItsOwnText() {
        #expect(ReviewReplyState(code: "PUBLISHED") == .published)
        #expect(ReviewReplyState(code: "PENDING_PUBLISH") == .waiting)
        #expect(ReviewReplyState(code: "SOMETHING_NEW") == .waiting)
        #expect(ReviewReplyState(code: nil) == nil)
    }

    // MARK: - Helpers

    /// r1 is the newest one. The oldest ones have replies.
    private static func reviews(_ count: Int, waiting: Int = 0, state: String = "PENDING_PUBLISH") -> [FakeAppStoreConnect.Review] {
        // With new reviews the old ones keep their IDs.
        (1...count).map { number in
            FakeAppStoreConnect.Review(
                id: count == 6 && number > 4 ? "r\(number - 4)" : count == 6 ? "new\(number)" : "r\(number)",
                title: "Review \(number)", reviewer: "Reviewer \(number)",
                reply: number > count - waiting ? .init(state: state) : nil
            )
        }
    }

    /// Everything is loaded, and the oldest reviews have a waiting reply that
    /// is not among those a refresh loads.
    private func waitingReplies(_ count: Int) async throws -> (FakeAppStoreConnect, OwnReviewFixture) {
        let account = FakeAppStoreConnect(reviews: Self.reviews(count == 1 ? 4 : 20, waiting: count), pageSize: count == 1 ? 2 : 10)
        let fixture = try OwnReviewFixture(account: account)
        try await fixture.refresh()
        return (account, fixture)
    }
}

private extension OwnReviewFixture {
    func insert(_ reviews: AppStorefrontReview...) throws {
        let context = ModelContext(container)
        reviews.forEach(context.insert)
        try context.save()
    }

    func states() throws -> [String] {
        try reviews().compactMap(\.developerResponseState)
    }
}
