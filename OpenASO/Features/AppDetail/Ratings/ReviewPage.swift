import Foundation
import SwiftData

/// The newest reviews that match a filter.
struct ReviewPage: Equatable, Sendable {
    static let empty = ReviewPage(reviews: [], summary: ReviewSummary())

    let reviews: [AppStoreReviewValue]
    let summary: ReviewSummary
}

/// What the page says about the reviews besides showing them.
struct ReviewSummary: Equatable, Sendable {
    /// How many match the filter, also those that are not in the list yet.
    var matchingCount = 0
    /// How many the app has, whatever the filter leaves out.
    var totalCount = 0
    /// Whether the chosen country has any.
    var countryHasReviews = false
    /// Only these can be answered.
    var hasAppStoreConnectReviews = false
    /// Whether older reviews may be missing, because Apple's public list is full.
    var reachesPublicLimit = false

    /// "163 reviews", or "4 of 163 reviews" while a filter leaves some out.
    var countText: String {
        let total = DisplayText.count(totalCount, "review")
        return matchingCount == totalCount ? total : "\(matchingCount.formatted()) of \(total)"
    }
}

extension ReviewPage {
    /// - Parameter count: How many of the newest reviews to read, nil for all of them.
    static func load(_ filter: ReviewFilter, count: Int?, in modelContext: ModelContext) throws -> ReviewPage {
        try Task.checkCancellation()
        let stored = try StoredReviews(ofApp: filter.appStoreID, in: modelContext)
        let countryCodes = filter.storefrontCode.map(StorefrontCatalog.storefrontCodeAliases) ?? []

        var descriptor = FetchDescriptor(
            predicate: stored.matching(filter, in: countryCodes),
            sortBy: [SortDescriptor(\.reviewedAt, order: .reverse), SortDescriptor(\.reviewKey)]
        )
        descriptor.fetchLimit = count
        let rows = try modelContext.fetch(descriptor)
        descriptor.fetchLimit = nil

        var summary = ReviewSummary()
        summary.matchingCount = if let count, rows.count >= count {
            try modelContext.fetchCount(descriptor)
        } else {
            rows.count
        }
        summary.totalCount = try modelContext.fetchCount(FetchDescriptor(predicate: stored.isShown))
        summary.countryHasReviews = try filter.storefrontCode == nil
            ? summary.totalCount > 0
            : stored.hasReviews(in: countryCodes)
        summary.hasAppStoreConnectReviews = stored.hasAppStoreConnectReviews
        summary.reachesPublicLimit = try summary.totalCount > StoredReviews.publicLimit
            && stored.reachesPublicLimit(in: filter.storefrontCode)

        return ReviewPage(
            reviews: try ReviewLanguages.shared.detect(in: rows.map(AppStoreReviewValue.init)),
            summary: summary
        )
    }
}

/// The reviews of one app, each of them once. A person's own app can have a
/// review twice: from the public App Store and from App Store Connect. Only the
/// second one can be answered, so that one counts.
private struct StoredReviews {
    /// Apple's public list has 500 reviews of a country. A review that is
    /// written during a download moves the others, so it can end a little earlier.
    static let publicLimit = 450

    let appStoreID: Int64
    let modelContext: ModelContext
    let hasAppStoreConnectReviews: Bool
    let isShown: Predicate<AppStorefrontReview>

    init(ofApp appStoreID: Int64, in modelContext: ModelContext) throws {
        self.appStoreID = appStoreID
        self.modelContext = modelContext

        let keys = StoredKeyRange(childrenOf: String(appStoreID))
        let (firstKey, endKey) = (keys.first, keys.end)
        let connect = AppStorefrontReviewSource.appStoreConnect.rawValue
        let isPublic = #Predicate<AppStorefrontReview> { review in
            review.reviewKey >= firstKey && review.reviewKey < endKey && review.sourceRaw != connect
        }
        let isFromConnect = #Predicate<AppStorefrontReview> { review in
            review.reviewKey >= firstKey && review.reviewKey < endKey && review.sourceRaw == connect
        }
        hasAppStoreConnectReviews = try modelContext.hasAny(isFromConnect)

        guard try hasAppStoreConnectReviews && modelContext.hasAny(isPublic) else {
            isShown = #Predicate { review in review.reviewKey >= firstKey && review.reviewKey < endKey }
            return
        }
        let otherKeys = try Self.keysOfPublicReviews(isPublic, missingIn: isFromConnect, modelContext: modelContext)
        isShown = #Predicate { review in
            review.reviewKey >= firstKey && review.reviewKey < endKey
                && (review.sourceRaw == connect || otherKeys.contains(review.reviewKey))
        }
    }

    /// The same review has another ID in each place, so the reviewer and the title have to tell.
    private struct Identity: Hashable {
        let country: String
        let reviewer: String
        let title: String

        init(_ review: AppStorefrontReview) {
            country = StorefrontCatalog.normalizedStorefrontCode(review.storefront)
            reviewer = review.reviewerName.trimmingCharacters(in: .whitespacesAndNewlines)
            title = review.title.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private static func keysOfPublicReviews(
        _ isPublic: Predicate<AppStorefrontReview>, missingIn isFromConnect: Predicate<AppStorefrontReview>,
        modelContext: ModelContext
    ) throws -> [String] {
        var descriptor = FetchDescriptor(predicate: isPublic)
        descriptor.propertiesToFetch = [\.reviewKey, \.storefront, \.reviewerName, \.title]
        let publicReviews = try modelContext.fetch(descriptor)

        // An app can have many thousand reviews in App Store Connect, but only few of these reviewers.
        let reviewers = Array(Set(publicReviews.map(\.reviewerName)))
        descriptor.predicate = #Predicate { review in
            isFromConnect.evaluate(review) && reviewers.contains(review.reviewerName)
        }
        let known = Set(try modelContext.fetch(descriptor).map(Identity.init))
        return publicReviews.filter { !known.contains(Identity($0)) }.map(\.reviewKey)
    }

    // MARK: - Questions

    func hasReviews(in countryCodes: [String]) throws -> Bool {
        let isShown = isShown
        return try modelContext.hasAny(#Predicate { review in
            isShown.evaluate(review) && countryCodes.contains(review.storefront)
        })
    }

    /// - Parameter countryCode: Nil to look at every country.
    func reachesPublicLimit(in countryCode: String?) throws -> Bool {
        guard !hasAppStoreConnectReviews else { return false }
        let codes = countryCode.map { [$0] } ?? StorefrontCatalog.definitions.map(\.code)
        return try codes.contains { code in
            let keys = StoredKeyRange(childrenOf: "\(appStoreID)::\(StorefrontCatalog.normalizedStorefrontCode(code))")
            let (firstKey, endKey) = (keys.first, keys.end)
            return try modelContext.fetchCount(FetchDescriptor<AppStorefrontReview>(predicate: #Predicate { review in
                review.reviewKey >= firstKey && review.reviewKey < endKey
            })) > Self.publicLimit
        }
    }

    // MARK: - Filter

    /// - Parameter countryCodes: Empty for all countries.
    func matching(_ filter: ReviewFilter, in countryCodes: [String]) -> Predicate<AppStorefrontReview> {
        let isShown = isShown
        let start = filter.period.start() ?? .distantPast
        let stars = Array(filter.stars.levels)
        let connect = AppStorefrontReviewSource.appStoreConnect.rawValue
        // Without a review from App Store Connect there is nothing to answer, so everything stays.
        let needsReply = filter.needsReply && hasAppStoreConnectReviews
        // In one piece this is too much for the compiler.
        let hasCountry = #Predicate<AppStorefrontReview> { review in
            countryCodes.isEmpty || countryCodes.contains(review.storefront)
        }
        let hasStars = #Predicate<AppStorefrontReview> { review in
            stars.isEmpty || stars.contains(review.rating)
        }
        let isUnanswered = #Predicate<AppStorefrontReview> { review in
            !needsReply || (review.sourceRaw == connect && (review.developerResponseBody ?? "") == "")
        }
        let meetsConditions = #Predicate<AppStorefrontReview> { review in
            isShown.evaluate(review) && hasCountry.evaluate(review) && review.reviewedAt >= start
                && hasStars.evaluate(review) && isUnanswered.evaluate(review)
        }
        guard !filter.searchText.isEmpty else { return meetsConditions }

        // The database tells ' and ’ apart, but people type only the first one.
        let hasStraightText = Self.contains(filter.searchText.replacing("’", with: "'"))
        let hasCurlyText = Self.contains(filter.searchText.replacing("'", with: "’"))
        return #Predicate { review in
            meetsConditions.evaluate(review) && (hasStraightText.evaluate(review) || hasCurlyText.evaluate(review))
        }
    }

    /// Ignores case and accents.
    private static func contains(_ text: String) -> Predicate<AppStorefrontReview> {
        let isInOriginal = #Predicate<AppStorefrontReview> { review in
            review.title.localizedStandardContains(text) || review.content.localizedStandardContains(text)
        }
        let isInTranslation = #Predicate<AppStorefrontReview> { review in
            (review.translatedTitle?.localizedStandardContains(text) ?? false)
                || (review.translatedContent?.localizedStandardContains(text) ?? false)
        }
        return #Predicate { review in
            isInOriginal.evaluate(review) || isInTranslation.evaluate(review)
                || (review.developerResponseBody?.localizedStandardContains(text) ?? false)
        }
    }
}

private extension ModelContext {
    func hasAny(_ predicate: Predicate<AppStorefrontReview>) throws -> Bool {
        var descriptor = FetchDescriptor(predicate: predicate)
        descriptor.fetchLimit = 1
        return try fetchCount(descriptor) > 0
    }
}
