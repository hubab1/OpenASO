import Foundation
import Testing
@testable import OpenASO

@MainActor
struct AppRefreshProblemTests {
    private let services = AppServices.mocked(httpClient: PreviewHTTPClient())

    @Test
    func aRefreshThatWorkedLeavesNoProblem() {
        let request = makeRequest(["a", "b"], ratings: true)
        #expect(AppRefreshProblem(makeResult(["a": nil, "b": nil]), of: request, after: nil) == nil)
        let old = AppRefreshProblem(OpenASOError.networkUnavailable)
        #expect(AppRefreshProblem(makeResult(["a": nil, "b": nil]), of: request, after: old) == nil)
    }

    /// The page counts failed keywords itself, also those of the nightly refresh.
    @Test
    func failedKeywordsAreNoProblemOfTheRefresh() {
        let request = makeRequest(["a", "b"], ratings: true)
        #expect(AppRefreshProblem(makeResult(["a": .rateLimited, "b": nil]), of: request, after: nil) == nil)
    }

    @Test
    func eachPageHasItsOwnReason() throws {
        let result = makeResult(["a": nil], ratings: .networkUnavailable)
        let problem = try #require(AppRefreshProblem(result, of: makeRequest(["a"], ratings: true), after: nil))
        #expect(problem.ratings == ErrorText(OpenASOError.networkUnavailable))
        #expect(problem.wholeRefresh == nil)
        #expect(problem.popularity == nil)
    }

    @Test
    func aSmallerRefreshOnlyReplacesWhatItCovered() throws {
        let all = makeRequest(["a", "b"], ratings: true)
        let first = AppRefreshProblem(makeResult(["a": nil, "b": nil], ratings: .networkUnavailable), of: all, after: nil)
        let second = AppRefreshProblem(makeResult(["a": nil]), of: makeRequest(["a"], ratings: false), after: first)
        #expect(second?.ratings != nil)
        #expect(AppRefreshProblem(makeResult(["a": nil, "b": nil]), of: all, after: second) == nil)
    }

    @Test
    func aRefreshThatCouldNotStartIsAProblemOfBothPages() {
        let problem = AppRefreshProblem(OpenASOError.networkUnavailable)
        #expect(problem.wholeRefresh == ErrorText(OpenASOError.networkUnavailable))
        #expect(problem.closed(on: .keywords) == nil)
        #expect(problem.closed(on: .ratings) == nil)
    }

    @Test
    func closingTheLineOnOnePageKeepsTheOther() throws {
        let result = makeResult(["a": nil], ratings: .networkUnavailable)
        let problem = try #require(AppRefreshProblem(result, of: makeRequest(["a"], ratings: true), after: nil))
        #expect(problem.closed(on: .keywords) == problem)
        #expect(problem.closed(on: .ratings) == nil)
    }

    private func makeRequest(_ keywordIDs: [String], ratings: Bool) -> AppDetailRefreshRequest {
        services.refreshRequest(
            for: AppDetailRefreshAppSnapshot(
                appStoreID: 1, bundleID: nil, name: "App", subtitle: nil, sellerName: nil, defaultPlatform: .iphone
            ),
            workspace: .keywords,
            storefronts: .all(codes: ["us"]),
            trackIdentityKeys: keywordIDs,
            trigger: "manual",
            includesRatingsAndReviews: ratings
        )
    }

    private func makeResult(
        _ keywords: [String: OpenASOError?], ratings: OpenASOError? = nil
    ) -> AppDetailRefreshResult {
        AppDetailRefreshResult(
            keywordOutcomes: keywords.map { KeywordBackgroundRefreshOutcome(trackIdentityKey: $0.key, error: $0.value) },
            ratingOutcomes: [AppStorefrontRatingRefreshOutcome(storefront: "us", result: nil, error: ratings)],
            reviewOutcomes: [],
            firstError: keywords.values.lazy.compactMap { $0 }.first ?? ratings
        )
    }
}
