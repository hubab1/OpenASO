import Foundation
import SwiftData

/// Stores reviews from App Store Connect.
extension AppStoreConnectReviewService {
    nonisolated func upsert(
        _ results: [AppStorefrontReviewResult],
        storeApp: StoreApp,
        in modelContext: ModelContext
    ) throws -> Int {
        let existingReviews = try fetchStoredReviews(for: results, in: modelContext)
        var storedCount = 0
        var reviews: [AppStorefrontReview] = []
        for result in results {
            let reviewKey = AppStorefrontReview.makeReviewKey(
                appStoreID: result.appStoreID,
                storefront: result.storefront,
                reviewID: result.reviewID
            )
            let review: AppStorefrontReview
            if let existing = existingReviews.byReviewKey[reviewKey] {
                review = existing
            } else if let existing = existingReviews.byAppStoreConnectReviewID[result.reviewID] {
                review = existing
                review.reviewKey = reviewKey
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

            Self.updateIfChanged(&review.reviewerName, result.reviewerName)
            Self.updateIfChanged(&review.storefront, StorefrontCatalog.normalizedStorefrontCode(result.storefront))
            Self.updateIfChanged(&review.title, result.title)
            Self.updateIfChanged(&review.content, result.content)
            Self.updateIfChanged(&review.rating, result.rating)
            Self.updateIfChanged(&review.reviewedAt, result.reviewedAt)
            if result.version != nil {
                Self.updateIfChanged(&review.version, result.version)
            }
            if review.source != result.source {
                review.source = result.source
            }
            Self.updateIfChanged(&review.observedAt, result.observedAt)
            if review.storeApp?.persistentModelID != storeApp.persistentModelID {
                review.storeApp = storeApp
            }
            Self.updateIfChanged(&review.ascReviewID, result.ascReviewID)
            if result.developerResponseID != nil {
                Self.updateIfChanged(&review.developerResponseID, result.developerResponseID)
                Self.updateIfChanged(&review.developerResponseBody, result.developerResponseBody)
                Self.updateIfChanged(&review.developerResponseState, result.developerResponseState)
                Self.updateIfChanged(&review.developerResponseModifiedAt, result.developerResponseModifiedAt)
            } else {
                review.replyIsMissing(at: result.observedAt)
            }
            reviews.append(review)
        }

        try PublicReviewCopies.delete(of: reviews, appStoreID: storeApp.appStoreID, in: modelContext)
        return storedCount
    }

    nonisolated private static func updateIfChanged<Value: Equatable>(_ value: inout Value, _ newValue: Value) {
        if value != newValue {
            value = newValue
        }
    }

    private struct ExistingReviews {
        let byReviewKey: [String: AppStorefrontReview]
        let byAppStoreConnectReviewID: [String: AppStorefrontReview]
    }

    nonisolated private func fetchStoredReviews(
        for results: [AppStorefrontReviewResult],
        in modelContext: ModelContext
    ) throws -> ExistingReviews {
        let reviewKeys = results.map {
            AppStorefrontReview.makeReviewKey(
                appStoreID: $0.appStoreID,
                storefront: $0.storefront,
                reviewID: $0.reviewID
            )
        }
        let ascReviewIDs = results.map(\.reviewID)

        var reviews: [AppStorefrontReview] = []
        if !reviewKeys.isEmpty {
            let descriptor = FetchDescriptor<AppStorefrontReview>(
                predicate: #Predicate { review in
                    reviewKeys.contains(review.reviewKey)
                }
            )
            reviews.append(contentsOf: try modelContext.fetch(descriptor))
        }
        if let appStoreID = results.first?.appStoreID, !ascReviewIDs.isEmpty {
            let keys = StoredKeyRange(childrenOf: "\(appStoreID)")
            let (firstKey, endKey) = (keys.first, keys.end)
            let descriptor = FetchDescriptor<AppStorefrontReview>(
                predicate: #Predicate { review in
                    review.reviewKey >= firstKey && review.reviewKey < endKey && ascReviewIDs.contains(review.reviewID)
                }
            )
            reviews.append(contentsOf: try modelContext.fetch(descriptor))
        }

        return ExistingReviews(
            byReviewKey: Dictionary(reviews.map { ($0.reviewKey, $0) }, uniquingKeysWith: { first, _ in first }),
            byAppStoreConnectReviewID: Dictionary(reviews.map { ($0.reviewID, $0) }, uniquingKeysWith: { first, _ in first })
        )
    }
}
