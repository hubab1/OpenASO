import Foundation

struct ITunesLookupRatingsResponse: Decodable {
    let results: [ITunesLookupRatingsPayload]
}

struct ITunesLookupRatingsPayload: Decodable {
    let trackId: Int64?
    let userRatingCount: Int?
    let averageUserRating: Double?
}

struct AppStorefrontRatingResult: Sendable {
    let appStoreID: Int64
    let storefront: String
    let ratingCount: Int?
    let averageRating: Double?
    let ratingCounts: AppStoreRatingCounts?
    let observedAt: Date
    let source: AppStorefrontSource
}

struct AppStorefrontRatingRefreshOutcome: Sendable {
    let storefront: String
    let result: AppStorefrontRatingResult?
    let error: OpenASOError?
    let unavailabilityReason: String?

    init(
        storefront: String,
        result: AppStorefrontRatingResult?,
        error: OpenASOError?,
        unavailabilityReason: String? = nil
    ) {
        self.storefront = storefront
        self.result = result
        self.error = error
        self.unavailabilityReason = unavailabilityReason
    }
}

struct AppStoreRatingCounts: Sendable, Equatable, Hashable {
    let oneStar: Int?
    let twoStar: Int?
    let threeStar: Int?
    let fourStar: Int?
    let fiveStar: Int?

    init(
        oneStar: Int?,
        twoStar: Int?,
        threeStar: Int?,
        fourStar: Int?,
        fiveStar: Int?
    ) {
        self.oneStar = oneStar
        self.twoStar = twoStar
        self.threeStar = threeStar
        self.fourStar = fourStar
        self.fiveStar = fiveStar
    }

    /// The App Store page writes some counts as 902.0000000000001.
    init?(appStoreDescendingCounts values: [Double]) {
        let counts = values.map { Int(exactly: $0.rounded()) }
        guard counts.count == 5, !counts.contains(nil) else { return nil }
        self.init(
            oneStar: counts[4],
            twoStar: counts[3],
            threeStar: counts[2],
            fourStar: counts[1],
            fiveStar: counts[0]
        )
    }

    var total: Int? {
        let values = [oneStar, twoStar, threeStar, fourStar, fiveStar]
        guard values.contains(where: { $0 != nil }) else { return nil }
        return values.compactMap { $0 }.reduce(0, +)
    }

    /// The average with the five decimals of Apple's lookup, so both give the
    /// same value. The App Store page itself rounds its average to one decimal.
    var average: Double? {
        guard let oneStar, let twoStar, let threeStar, let fourStar, let fiveStar,
              let total, total > 0 else { return nil }
        let stars = oneStar + 2 * twoStar + 3 * threeStar + 4 * fourStar + 5 * fiveStar
        return (Double(stars) / Double(total) * 100_000).rounded() / 100_000
    }
}
