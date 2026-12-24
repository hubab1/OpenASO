import Foundation
@testable import OpenASO

/// Stands in for the App Store and Apple Ads. Answers only when a test says so.
@MainActor
final class ControlledResearchRequests {
    private(set) var checks: [String] = []
    private(set) var popularity: [[String]] = []
    private(set) var policies: [KeywordResearchMetricsRefreshPolicy] = []

    private var checkAnswers: [String: CheckedContinuation<Void, any Error>] = [:]
    private var popularityAnswers: [CheckedContinuation<[KeywordResearchMetricsOutcome], any Error>] = []

    var dependencies: KeywordResearchRefresher.Dependencies {
        .init(
            check: { @MainActor in try await self.check($0) },
            fetchPopularity: { @MainActor in try await self.fetchPopularity($0, $1) }
        )
    }

    func answerCheck(_ term: String, with error: (any Error)? = nil) {
        let answer = checkAnswers.removeValue(forKey: term)
        if let error {
            answer?.resume(throwing: error)
        } else {
            answer?.resume()
        }
    }

    func answerPopularity(_ outcomes: [KeywordResearchMetricsOutcome] = []) {
        popularityAnswers.removeFirst().resume(returning: outcomes)
    }

    func answerPopularity(with error: any Error) {
        popularityAnswers.removeFirst().resume(throwing: error)
    }

    private func check(_ keyword: KeywordResearchKeywordSnapshot) async throws {
        try await withCheckedThrowingContinuation { continuation in
            checks.append(keyword.term)
            checkAnswers[keyword.term] = continuation
        }
    }

    private func fetchPopularity(
        _ keywords: [KeywordResearchKeywordSnapshot],
        _ policy: KeywordResearchMetricsRefreshPolicy
    ) async throws -> [KeywordResearchMetricsOutcome] {
        try await withCheckedThrowingContinuation { continuation in
            popularity.append(keywords.map(\.term))
            policies.append(policy)
            popularityAnswers.append(continuation)
        }
    }
}
