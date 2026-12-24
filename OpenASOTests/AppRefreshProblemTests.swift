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

    @Test
    func eachPageShowsItsOwnReason() throws {
        let result = makeResult(["a": .rateLimited, "b": nil], ratings: .networkUnavailable)
        let problem = try #require(AppRefreshProblem(result, of: makeRequest(["a", "b"], ratings: true), after: nil))
        #expect(Array(problem.keywords.keys) == ["a"])
        #expect(problem.reason(on: .keywords) == ErrorText(OpenASOError.rateLimited))
        #expect(problem.reason(on: .ratings) == ErrorText(OpenASOError.networkUnavailable))
    }

    @Test
    func aSmallerRefreshOnlyReplacesWhatItCovered() throws {
        let all = makeRequest(["a", "b", "c"], ratings: true)
        let first = AppRefreshProblem(
            makeResult(["a": .rateLimited, "b": .rateLimited, "c": nil], ratings: .networkUnavailable), of: all, after: nil
        )
        let second = try #require(AppRefreshProblem(
            makeResult(["a": nil]), of: makeRequest(["a"], ratings: false), after: first
        ))
        #expect(Array(second.keywords.keys) == ["b"])
        #expect(second.ratings != nil)
        #expect(AppRefreshProblem(makeResult(["a": nil, "b": nil, "c": nil]), of: all, after: second) == nil)
    }

    @Test
    func aRefreshThatCouldNotStartShowsOnBothPages() {
        let problem = AppRefreshProblem(OpenASOError.networkUnavailable)
        #expect(problem.reason(on: .keywords) == problem.reason(on: .ratings))
        #expect(problem.reason(on: .keywords) != nil)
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
