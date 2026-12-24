import Foundation
import SwiftData

/// Apple's public feed has 10 pages of 50 reviews for each country and answers
/// a request for page 11 with an error.
enum PublicReviewFeed {
    static let pageCount = 10
    static let limitText = "Apple shares only the newest \(pageCount * pageSize) public reviews per country."

    static let pageSize = 50

    /// The countries whose public reviews go up to the last page, so older ones
    /// may be missing. A review that is written during a download moves all
    /// others by one, so the last page can end a little before 500.
    static func storefrontsAtLimit(appStoreID: Int64, in modelContext: ModelContext) throws -> [String] {
        // The keys look like "1::de::987" and have an index. So this goes from
        // country to country without reading all reviews. ";" follows ":".
        let end = "\(appStoreID):;"
        var start = "\(appStoreID)::"
        guard try reachesLastPage(from: start, to: end, in: modelContext) else { return [] }

        var storefronts: [String] = []
        while let review = try modelContext.fetch(reviews(from: start, to: end, limit: 1)).first {
            let storefront = review.reviewKey.components(separatedBy: "::")[1]
            let next = "\(appStoreID)::\(storefront):;"
            if try reachesLastPage(from: start, to: next, in: modelContext) {
                storefronts.append(storefront)
            }
            start = next
        }
        return storefronts
    }

    /// Whether older public reviews may be missing.
    /// - Parameter storefront: Nil to look at every country.
    static func reachesLimit(
        appStoreID: Int64, storefront: String?, in modelContext: ModelContext
    ) throws -> Bool {
        guard let storefront else { return try !storefrontsAtLimit(appStoreID: appStoreID, in: modelContext).isEmpty }
        let code = StorefrontCatalog.normalizedStorefrontCode(storefront)
        return try reachesLastPage(from: "\(appStoreID)::\(code)::", to: "\(appStoreID)::\(code):;", in: modelContext)
    }

    static func storedReviewCount(
        appStoreID: Int64, storefront: String, in modelContext: ModelContext
    ) throws -> Int {
        try modelContext.fetchCount(reviews(
            from: "\(appStoreID)::\(storefront)::", to: "\(appStoreID)::\(storefront):;"
        ))
    }

    private static func reachesLastPage(
        from start: String,
        to end: String,
        in modelContext: ModelContext
    ) throws -> Bool {
        try modelContext.fetchCount(reviews(from: start, to: end)) > (pageCount - 1) * pageSize
    }

    private static func reviews(
        from start: String,
        to end: String,
        limit: Int? = nil
    ) -> FetchDescriptor<AppStorefrontReview> {
        let source = AppStorefrontReviewSource.iTunesCustomerReviewsRSS.rawValue
        var descriptor = FetchDescriptor<AppStorefrontReview>(
            predicate: #Predicate { review in
                review.reviewKey >= start && review.reviewKey < end && review.sourceRaw == source
            },
            sortBy: [SortDescriptor(\.reviewKey, comparator: .lexical)]
        )
        descriptor.fetchLimit = limit
        return descriptor
    }
}
