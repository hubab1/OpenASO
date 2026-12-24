import Foundation
import SwiftData

/// The public App Store and App Store Connect give the same review different
/// IDs. Only the one from App Store Connect can be answered, so as soon as it
/// is stored, its public copy goes and does not come back.
enum PublicReviewCopies {
    /// Deletes the public copies of these reviews from App Store Connect. What
    /// only the copy knows moves to the review that stays.
    static func delete(
        of originals: [AppStorefrontReview], appStoreID: Int64, in modelContext: ModelContext
    ) throws {
        for (copy, original) in try find(of: originals, appStoreID: appStoreID, in: modelContext) {
            original.takeMissingValues(from: copy)
            modelContext.delete(copy)
        }
    }

    static func find(
        of originals: [AppStorefrontReview], appStoreID: Int64, in modelContext: ModelContext
    ) throws -> [(copy: AppStorefrontReview, original: AppStorefrontReview)] {
        guard !originals.isEmpty else { return [] }
        let publicReviews = try stored(
            .iTunesCustomerReviewsRSS, appStoreID: appStoreID, reviewers: originals.map(\.reviewerName), in: modelContext
        )
        guard !publicReviews.isEmpty else { return [] }

        let candidates = Dictionary(grouping: originals.map { (review: $0, content: ReviewContent($0)) }, by: \.content.key)
        return publicReviews.compactMap { copy in
            let content = ReviewContent(copy)
            let original = candidates[content.key]?.first { $0.content.isSameReview(as: content) }
            return original.map { (copy, $0.review) }
        }
    }

    /// Leaves out the public reviews that App Store Connect has delivered already.
    static func withoutCopies(
        _ results: [AppStorefrontReviewResult], in modelContext: ModelContext
    ) throws -> [AppStorefrontReviewResult] {
        guard let appStoreID = results.first?.appStoreID else { return results }
        let originals = Dictionary(
            grouping: try stored(
                .appStoreConnect, appStoreID: appStoreID, reviewers: results.map(\.reviewerName), in: modelContext
            ).map(ReviewContent.init),
            by: \.key
        )
        guard !originals.isEmpty else { return results }
        return results.filter { result in
            let content = ReviewContent(result)
            return originals[content.key]?.contains { $0.isSameReview(as: content) } != true
        }
    }

    private static func stored(
        _ source: AppStorefrontReviewSource, appStoreID: Int64, reviewers: [String], in modelContext: ModelContext
    ) throws -> [AppStorefrontReview] {
        let keys = StoredKeyRange(childrenOf: String(appStoreID))
        let (firstKey, endKey) = (keys.first, keys.end)
        let source = source.rawValue
        let reviewers = Array(Set(reviewers))
        return try modelContext.fetch(FetchDescriptor(predicate: #Predicate { review in
            review.reviewKey >= firstKey && review.reviewKey < endKey
                && review.sourceRaw == source && reviewers.contains(review.reviewerName)
        }))
    }
}

/// What a review has in common with its copy.
struct ReviewContent {
    struct Key: Hashable {
        let country: String
        let reviewer: String
        let title: String
    }

    /// Both places can give a review another time, but not another week.
    private static let maximumDistance: TimeInterval = 2 * 24 * 60 * 60

    let key: Key
    private let text: String
    private let date: Date

    init(country: String, reviewer: String, title: String, text: String, date: Date) {
        key = Key(
            country: StorefrontCatalog.normalizedStorefrontCode(country),
            reviewer: Self.simplified(reviewer),
            title: Self.simplified(title)
        )
        self.text = Self.simplified(text)
        self.date = date
    }

    init(_ review: AppStorefrontReview) {
        self.init(
            country: review.storefront, reviewer: review.reviewerName, title: review.title,
            text: review.content, date: review.reviewedAt
        )
    }

    init(_ result: AppStorefrontReviewResult) {
        self.init(
            country: result.storefront, reviewer: result.reviewerName, title: result.title,
            text: result.content, date: result.reviewedAt
        )
    }

    /// One person can write two reviews with the same title, so the text counts too.
    func isSameReview(as other: ReviewContent) -> Bool {
        key == other.key
            && abs(date.timeIntervalSince(other.date)) <= Self.maximumDistance
            && (text.isEmpty || other.text.isEmpty || text == other.text)
    }

    /// Without case, accents and the exact spaces and line breaks.
    private static func simplified(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }
}

private extension AppStorefrontReview {
    /// App Store Connect does not say which version of the app was reviewed.
    func takeMissingValues(from copy: AppStorefrontReview) {
        if version == nil, copy.version != nil { version = copy.version }
        guard translatedContent?.isEmpty != false, copy.translatedContent?.isEmpty == false else { return }
        translatedTitle = copy.translatedTitle
        translatedContent = copy.translatedContent
        translationLanguage = copy.translationLanguage
        translatedAt = copy.translatedAt
        translationProviderRaw = copy.translationProviderRaw
        translationModelID = copy.translationModelID
    }
}
