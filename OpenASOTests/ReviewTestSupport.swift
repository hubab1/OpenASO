import Foundation
@testable import OpenASO

/// A review of the app 123. A higher number means that it is newer.
func makeStoredReview(
    _ number: Int, appStoreID: Int64 = 123, storefront: String = "us", rating: Int = 5,
    title: String? = nil, content: String? = nil, reviewer: String? = nil,
    source: AppStorefrontReviewSource = .appStoreConnect
) -> AppStorefrontReview {
    let review = AppStorefrontReview(
        appStoreID: appStoreID,
        storefront: storefront,
        reviewID: "\(number)",
        reviewerName: reviewer ?? "Reviewer \(number)",
        title: title ?? "Review \(number)",
        content: content ?? "Body \(number)",
        rating: rating,
        reviewedAt: Date(timeIntervalSince1970: Double(1_000 + number)),
        source: source
    )
    // Otherwise the few words would be taken for some language.
    review.assumedLanguageCode = "en"
    return review
}

func makePage(_ numbers: Range<Int>, of matchingCount: Int? = nil) -> ReviewPage {
    ReviewPage(
        reviews: numbers.map { AppStoreReviewValue(makeStoredReview($0, appStoreID: 1)) },
        summary: ReviewSummary(matchingCount: matchingCount ?? numbers.count, totalCount: 100, countryHasReviews: true)
    )
}
