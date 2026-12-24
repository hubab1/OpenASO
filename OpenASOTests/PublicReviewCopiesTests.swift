import Foundation
import SwiftData
import Testing
@testable import OpenASO

@MainActor
struct PublicReviewCopiesTests {
    @Test
    func caseAccentsSpacesAndAFewHoursMakeNoOtherReview() throws {
        let kept = try keptReviews([
            .sample("public", title: " good APP", text: "Useful  for\nmy team.", date: "2026-05-02T09:00:00Z"),
            .sample("accents", title: "Göod app"),
            .sample("no-text", text: "")
        ], original: .sample("own", source: .appStoreConnect))

        #expect(kept == ["own"])
    }

    @Test
    func differentReviewsStay() throws {
        let kept = try keptReviews([
            .sample("other-country", country: "gb"),
            .sample("other-reviewer", reviewer: "Somebody"),
            .sample("other-title", title: "Bad app"),
            .sample("other-text", text: "Now it crashes."),
            .sample("other-week", date: "2026-05-09T12:00:00Z"),
            .sample("other-app", appStoreID: 2)
        ], original: .sample("own", source: .appStoreConnect))

        #expect(kept.count == 7)
    }

    @Test
    func aPublicReviewIsNeverACopyOfAPublicReview() throws {
        #expect(try keptReviews([.sample("one")], original: .sample("two")) == ["one", "two"])
    }

    @Test
    func whatOnlyTheCopyKnowsIsKept() throws {
        let context = try makeContext()
        let original = AppStorefrontReview.sample("own", source: .appStoreConnect)
        let copy = AppStorefrontReview.sample("public")
        copy.translatedTitle = "Gute App"
        copy.translatedContent = "Nützlich für mein Team."
        copy.translationLanguage = "German"
        copy.version = "1.2"
        context.insert(original)
        context.insert(copy)

        try PublicReviewCopies.delete(of: [original], appStoreID: 1, in: context)
        try context.save()

        let review = try #require(try context.fetch(FetchDescriptor<AppStorefrontReview>()).first)
        #expect(review.reviewID == "own")
        #expect(review.translatedTitle == "Gute App")
        #expect(review.translatedContent == "Nützlich für mein Team.")
        #expect(review.translationLanguage == "German")
        #expect(review.version == "1.2")
    }

    @Test
    func theTranslationOfTheReviewThatStaysWins() throws {
        let context = try makeContext()
        let original = AppStorefrontReview.sample("own", source: .appStoreConnect)
        original.translatedContent = "Newer"
        let copy = AppStorefrontReview.sample("public")
        copy.translatedContent = "Older"
        context.insert(original)
        context.insert(copy)

        try PublicReviewCopies.delete(of: [original], appStoreID: 1, in: context)

        #expect(original.translatedContent == "Newer")
    }

    @Test
    func thePublicAppStoreDoesNotBringTheCopyBack() throws {
        let context = try makeContext()
        let app = StoreApp(
            appStoreID: 1, bundleID: nil, name: "App", sellerName: nil, iconURLString: nil, defaultPlatform: .iphone
        )
        context.insert(app)
        context.insert(AppStorefrontReview.sample("own", source: .appStoreConnect))
        try context.save()

        let service = AppStorefrontReviewService(httpClient: PreviewHTTPClient())
        let results = [publicResult("public"), publicResult("new", title: "Even better")]
        #expect(try service.upsert(results, storeApp: app, in: context) == 1)
        try context.save()

        let ids = try context.fetch(FetchDescriptor<AppStorefrontReview>()).map(\.reviewID)
        #expect(Set(ids) == ["own", "new"])
    }

    // MARK: - Cleaning a database once

    @Test
    func cleaningDeletesOnlyCopies() async throws {
        let container = try ModelContainerFactory.makeModelContainer(isStoredInMemoryOnly: true)
        try fill(container)
        let defaults = makeDefaults()

        await cleanup(container, defaults).runOnce()

        #expect(try ids(in: container) == expectedIDs)
    }

    @Test
    func cleaningRunsOnlyOnce() async throws {
        let container = try ModelContainerFactory.makeModelContainer(isStoredInMemoryOnly: true)
        let defaults = makeDefaults()
        await cleanup(container, defaults).runOnce()

        try fill(container)
        await cleanup(container, defaults).runOnce()

        #expect(try ids(in: container).count == 15)
    }

    @Test
    func cleaningThatWasInterruptedStartsAgain() async throws {
        try await withStoreFile { url in
            let defaults = makeDefaults()
            let first = try ModelContainerFactory.makePersistentModelContainer(at: url)
            try fill(first)
            var slowCleanup = cleanup(first, defaults)
            slowCleanup.pause = .seconds(60)

            let task = Task { [slowCleanup] in await slowCleanup.runOnce() }
            while try ids(in: first).count == 15 { try await Task.sleep(for: .milliseconds(10)) }
            task.cancel()
            await task.value
            #expect(try ids(in: first).count == 13)

            let second = try ModelContainerFactory.makePersistentModelContainer(at: url)
            await cleanup(second, defaults).runOnce()
            #expect(try ids(in: second) == expectedIDs)
        }
    }

    @Test
    func twoProcessesCanCleanAtTheSameTime() async throws {
        try await withStoreFile { url in
            let first = try ModelContainerFactory.makePersistentModelContainer(at: url)
            try fill(first)
            let second = try ModelContainerFactory.makePersistentModelContainer(at: url)

            // Each has its own settings, so that neither sees that the other one is done.
            let cleanups = [cleanup(first, makeDefaults()), cleanup(second, makeDefaults())]
            await withTaskGroup { group in
                for cleanup in cleanups { group.addTask { await cleanup.runOnce() } }
            }

            let check = try ModelContainerFactory.makePersistentModelContainer(at: url)
            #expect(try ids(in: check) == expectedIDs)
        }
    }

    // MARK: - Helpers

    /// Five reviews of two apps with a public copy, and five that exist once.
    private func fill(_ container: ModelContainer) throws {
        let context = ModelContext(container)
        for number in 1...5 {
            let appStoreID: Int64 = number > 3 ? 2 : 1
            context.insert(AppStorefrontReview.sample(
                "own-\(number)", appStoreID: appStoreID, reviewer: "R\(number)", source: .appStoreConnect
            ))
            context.insert(AppStorefrontReview.sample("copy-\(number)", appStoreID: appStoreID, reviewer: "R\(number)"))
            context.insert(AppStorefrontReview.sample(
                "single-\(number)", appStoreID: appStoreID, reviewer: "R\(number)", text: "Another text."
            ))
        }
        try context.save()
    }

    private var expectedIDs: Set<String> {
        Set((1...5).flatMap { ["own-\($0)", "single-\($0)"] })
    }

    private func cleanup(_ container: ModelContainer, _ defaults: UserDefaults) -> PublicReviewCopyCleanup {
        PublicReviewCopyCleanup(
            modelStore: BackgroundModelStore(modelContainer: container), defaults: defaults, stepSize: 2, pause: .zero
        )
    }

    private func ids(in container: ModelContainer) throws -> Set<String> {
        Set(try OwnReviewFixture.reviews(in: container).map(\.reviewID))
    }

    private func withStoreFile(_ body: (URL) async throws -> Void) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("OpenASO-Copies-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try await body(folder.appendingPathComponent("default.store"))
    }

    private func makeDefaults() -> UserDefaults {
        UserDefaults(suiteName: "com.thirdtech.openaso.tests.\(UUID().uuidString)")!
    }

    private func makeContext() throws -> ModelContext {
        ModelContext(try ModelContainerFactory.makeModelContainer(isStoredInMemoryOnly: true))
    }

    private func keptReviews(
        _ reviews: [AppStorefrontReview], original: AppStorefrontReview
    ) throws -> Set<String> {
        let context = try makeContext()
        (reviews + [original]).forEach(context.insert)
        try PublicReviewCopies.delete(
            of: original.source == .appStoreConnect ? [original] : [], appStoreID: 1, in: context
        )
        try context.save()
        return Set(try context.fetch(FetchDescriptor<AppStorefrontReview>()).map(\.reviewID))
    }

    private func publicResult(_ id: String, title: String = "Good app") -> AppStorefrontReviewResult {
        AppStorefrontReviewResult(
            appStoreID: 1, storefront: "us", reviewID: id, reviewerName: "Reviewer", title: title,
            content: "Useful for my team.", rating: 4, reviewedAt: try! Date("2026-05-01T12:00:00Z", strategy: .iso8601),
            version: nil, source: .iTunesCustomerReviewsRSS, observedAt: .now
        )
    }
}
