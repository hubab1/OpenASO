import Foundation

/// What a refresh could not update for an app. It belongs to that app, so that
/// it never shows up on the pages of another one. Keywords without a new rank
/// are not part of it, because the database knows them, see `KeywordFailedCheck`.
struct AppRefreshProblem: Equatable {
    /// Why the refresh could not run at all.
    private(set) var wholeRefresh: ErrorText?
    /// The popularity of at least one keyword.
    private(set) var popularity: ErrorText?
    /// Ratings or reviews of at least one country.
    private(set) var ratings: ErrorText?

    init(_ error: any Error) {
        wholeRefresh = ErrorText(error)
    }

    /// Nil when everything worked.
    /// - Parameter previous: What did not work until now. The refresh may cover only a part of it.
    init?(_ result: AppDetailRefreshResult, of request: AppDetailRefreshRequest, after previous: AppRefreshProblem?) {
        let ratingsError = result.ratingOutcomes.lazy.compactMap(\.error).first
            ?? result.reviewOutcomes.lazy.compactMap(\.error).first
        ratings = request.refreshRatings || request.refreshReviews ? ratingsError.map { ErrorText($0) } : previous?.ratings
        popularity = previous?.popularity

        let didRun = !result.keywordOutcomes.isEmpty || !result.ratingOutcomes.isEmpty || !result.reviewOutcomes.isEmpty
        if !didRun {
            wholeRefresh = result.firstError.map { ErrorText($0) }
        } else if request.refreshMetrics, !result.keywordOutcomes.isEmpty {
            // Popularity has no result of its own, only the first error of all.
            let isOtherError = result.keywordOutcomes.contains { $0.error != nil } || result.firstError == ratingsError
            popularity = isOtherError ? nil : result.firstError.map { ErrorText($0) }
        }
        if isEmpty { return nil }
    }

    private var isEmpty: Bool { wholeRefresh == nil && popularity == nil && ratings == nil }

    /// What is left when a person closes the line on one page. Nil when that was all.
    func closed(on page: AppDetailWorkspaceView) -> AppRefreshProblem? {
        var problem = self
        problem.wholeRefresh = nil
        switch page {
        case .keywords: problem.popularity = nil
        case .ratings: problem.ratings = nil
        }
        return problem.isEmpty ? nil : problem
    }
}
