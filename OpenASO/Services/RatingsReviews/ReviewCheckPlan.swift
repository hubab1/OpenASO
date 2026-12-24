/// Chooses the countries whose public reviews a refresh loads for one app.
struct ReviewCheckPlan: Equatable, Sendable {
    /// Every country costs at least one request. The others have their turn in the next refresh.
    static let countryLimit = 40

    struct Country: Equatable, Sendable {
        let code: String
        /// Whether it has keywords or was chosen on the page.
        let isAlwaysChecked: Bool
        /// Nil when the lookup failed.
        let ratingCount: Int?
        let download: ReviewDownload?

        /// Nobody can write a review without a rating.
        fileprivate var hasNoReviews: Bool { ratingCount == 0 }
        fileprivate var newRatings: Int { max(0, (ratingCount ?? 0) - (download?.ratingCount ?? 0)) }
        fileprivate var isUnfinished: Bool { download?.nextPage != nil || download?.isWaiting == true }
    }

    /// The countries to load now, the most important one first.
    let countries: [String]
    /// The countries that would have been next.
    let leftOut: [String]

    init(_ candidates: [Country]) {
        let sorted = candidates
            .filter { !$0.hasNoReviews && ($0.isAlwaysChecked || $0.isUnfinished || $0.newRatings > 0) }
            .sorted { left, right in
                let wasLeftOut = (left.download?.isWaiting == true, right.download?.isWaiting == true)
                if wasLeftOut.0 != wasLeftOut.1 { return wasLeftOut.0 }
                if left.newRatings != right.newRatings { return left.newRatings > right.newRatings }
                if left.isAlwaysChecked != right.isAlwaysChecked { return left.isAlwaysChecked }
                return left.code < right.code
            }
            .map(\.code)
        countries = Array(sorted.prefix(Self.countryLimit))
        leftOut = Array(sorted.dropFirst(Self.countryLimit))
    }
}
