import Foundation

/// What refreshes could not update for an app. It belongs to that app, so that
/// it never shows up on the pages of another one.
struct AppRefreshProblem: Equatable {
    /// The keywords that got no new rank, by their IDs.
    private(set) var keywords: [String: ErrorText] = [:]
    /// Ratings or reviews of at least one country.
    private(set) var ratings: ErrorText?
    /// Anything else, for example the popularity, or a refresh that could not start.
    private(set) var other: ErrorText?

    init(_ error: any Error) {
        other = ErrorText(error)
    }

    /// Nil when everything worked.
    /// - Parameter previous: What did not work until now. The refresh may cover only a part of it.
    init?(_ result: AppDetailRefreshResult, of request: AppDetailRefreshRequest, after previous: AppRefreshProblem?) {
        let failedKeywords = result.keywordOutcomes.compactMap { outcome in
            outcome.error.map { (outcome.trackIdentityKey, ErrorText($0)) }
        }
        let ratingsError = result.ratingOutcomes.lazy.compactMap(\.error).first
            ?? result.reviewOutcomes.lazy.compactMap(\.error).first

        keywords = previous?.keywords ?? [:]
        request.trackIdentityKeys.forEach { keywords[$0] = nil }
        keywords.merge(failedKeywords) { $1 }
        ratings = request.refreshRatings || request.refreshReviews ? ratingsError.map { ErrorText($0) } : previous?.ratings
        if failedKeywords.isEmpty, ratingsError == nil {
            other = result.firstError.map { ErrorText($0) }
        }
        if keywords.isEmpty, ratings == nil, other == nil { return nil }
    }

    /// One of the reasons, for the page on screen.
    func reason(on page: AppDetailWorkspaceView) -> ErrorText? {
        switch page {
        case .keywords: other ?? keywords.min { $0.key < $1.key }?.value
        case .ratings: other ?? ratings
        }
    }
}
