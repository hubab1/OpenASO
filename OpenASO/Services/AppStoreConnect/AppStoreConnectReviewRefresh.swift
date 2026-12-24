import Foundation
import SwiftData

/// How one refresh gets the reviews of an app from App Store Connect.
extension AppStoreConnectReviewService {
    struct RefreshCounts: Equatable, Sendable {
        var fetched = 0
        var stored = 0
    }

    /// Stores the reviews of an own app, the newest first. Later refreshes stop
    /// at the first page that has a known review, but only after one refresh
    /// has got to the oldest review.
    /// - Parameter didStorePage: Runs between two pages, for example to let another refresh go first.
    nonisolated func refreshReviews(
        appStoreConnectAppID: String,
        appStoreID: Int64,
        credentials: AppStoreConnectCredentials,
        in modelStore: BackgroundModelStore,
        storeApp: @escaping @Sendable (ModelContext) throws -> StoreApp,
        didStorePage: () async throws -> Void = {}
    ) async throws -> RefreshCounts {
        let hadAllReviews = hasAllReviews(ofApp: appStoreID)
        var counts = RefreshCounts()
        var fetchedIDs: Set<String> = []

        counts.fetched = try await fetchReviewPages(
            appStoreConnectAppID: appStoreConnectAppID, appStoreID: appStoreID, credentials: credentials
        ) { page in
            try Task.checkCancellation()
            // When the app is quit between two pages, the reviews after this one would be missing for ever.
            setHasAllReviews(false, ofApp: appStoreID)
            let storedCount = try await modelStore.write { modelContext in
                try Task.checkCancellation()
                return try upsert(page, storeApp: storeApp(modelContext), in: modelContext)
            }
            try Task.checkCancellation()
            counts.stored += storedCount
            fetchedIDs.formUnion(page.map(\.reviewID))
            try await didStorePage()
            return !hadAllReviews || storedCount == page.count
        }
        setHasAllReviews(true, ofApp: appStoreID)

        do {
            try await refreshWaitingReplies(
                appStoreConnectAppID: appStoreConnectAppID, appStoreID: appStoreID, except: fetchedIDs,
                credentials: credentials, in: modelStore, storeApp: storeApp
            )
        } catch {
            guard !Task.isCancelled else { throw CancellationError() }
            // The reviews are there. The next refresh asks for the replies again.
            OpenASOLog.ratings.error("Waiting replies were not checked: \(OpenASOError.map(error).fullDescription, privacy: .public)")
        }
        return counts
    }

    // MARK: - Waiting replies

    private struct WaitingReply: Sendable {
        let reviewID: String
        let rating: Int
    }

    /// Asks what became of the replies that were not public yet, however old
    /// their reviews are.
    nonisolated private func refreshWaitingReplies(
        appStoreConnectAppID: String,
        appStoreID: Int64,
        except fetchedIDs: Set<String>,
        credentials: AppStoreConnectCredentials,
        in modelStore: BackgroundModelStore,
        storeApp: @escaping @Sendable (ModelContext) throws -> StoreApp
    ) async throws {
        var waiting = try await modelStore.read { try Self.waitingReplies(appStoreID: appStoreID, in: $0) }
            .filter { !fetchedIDs.contains($0.reviewID) }

        func store(_ reviews: [AppStorefrontReviewResult]) async throws {
            try Task.checkCancellation()
            guard !reviews.isEmpty else { return }
            _ = try await modelStore.write { try upsert(reviews, storeApp: storeApp($0), in: $0) }
        }

        // Apple can't be asked for a list of IDs. These two lists know about
        // many replies at once, and only the others need a request each.
        for hasPublicReply in [true, false] where waiting.count > 2 {
            let reviews = try await fetchNewestReviews(
                appStoreConnectAppID: appStoreConnectAppID, appStoreID: appStoreID,
                ratings: Set(waiting.map(\.rating)), hasPublicReply: hasPublicReply, credentials: credentials
            )
            let waitingIDs = Set(waiting.map(\.reviewID))
            let found = reviews.filter { waitingIDs.contains($0.reviewID) }
            try await store(found)
            let foundIDs = Set(found.map(\.reviewID))
            waiting.removeAll { foundIDs.contains($0.reviewID) }
        }

        for reply in waiting {
            do {
                try await store([fetchReview(id: reply.reviewID, appStoreID: appStoreID, credentials: credentials)])
            } catch OpenASOError.appNotFound {
                // The customer deleted the review, and the reply went with it.
                try await modelStore.write { try Self.markReplyAsRemoved(reviewID: reply.reviewID, appStoreID: appStoreID, in: $0) }
            }
        }
    }

    nonisolated private static func waitingReplies(appStoreID: Int64, in modelContext: ModelContext) throws -> [WaitingReply] {
        let keys = StoredKeyRange(childrenOf: String(appStoreID))
        let (firstKey, endKey) = (keys.first, keys.end)
        let (published, removed) = (ReviewReplyState.published.rawValue, ReviewReplyState.removed.rawValue)
        return try modelContext.fetch(FetchDescriptor<AppStorefrontReview>(predicate: #Predicate { review in
            review.reviewKey >= firstKey && review.reviewKey < endKey
                && review.ascReviewID != nil && review.developerResponseID != nil
                && review.developerResponseState != published && review.developerResponseState != removed
        })).map { WaitingReply(reviewID: $0.reviewID, rating: $0.rating) }
    }

    nonisolated private static func markReplyAsRemoved(
        reviewID: String, appStoreID: Int64, in modelContext: ModelContext
    ) throws {
        let keys = StoredKeyRange(childrenOf: String(appStoreID))
        let (firstKey, endKey) = (keys.first, keys.end)
        try modelContext.fetch(FetchDescriptor<AppStorefrontReview>(predicate: #Predicate { review in
            review.reviewKey >= firstKey && review.reviewKey < endKey && review.reviewID == reviewID
        })).forEach { $0.replyWasRemoved() }
    }

    // MARK: - The oldest review

    nonisolated private static func hasAllReviewsKey(_ appStoreID: Int64) -> String {
        "appStoreConnect.hasAllReviews.\(appStoreID)"
    }

    nonisolated private func hasAllReviews(ofApp appStoreID: Int64) -> Bool {
        defaults.bool(forKey: Self.hasAllReviewsKey(appStoreID))
    }

    nonisolated private func setHasAllReviews(_ hasAll: Bool, ofApp appStoreID: Int64) {
        guard hasAllReviews(ofApp: appStoreID) != hasAll else { return }
        defaults.set(hasAll, forKey: Self.hasAllReviewsKey(appStoreID))
    }
}
