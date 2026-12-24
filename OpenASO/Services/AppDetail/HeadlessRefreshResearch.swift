import Foundation

/// Keywords of one research project that the daily refresh checks together.
struct HeadlessRefreshResearchBatch: Equatable, Sendable {
    let project: KeywordResearchProjectGeneration
    let keywords: [KeywordResearchKeywordGeneration]
}

struct HeadlessRefreshResearchResult: Equatable, Sendable {
    /// Keywords that were checked, with or without success.
    let completed: Int
    let failed: Int
}

/// How far the daily refresh got with the keywords of research projects.
struct HeadlessRefreshResearchCounts: Codable, Hashable, Sendable {
    var planned = 0
    /// Checked, with or without success. Keywords that were deleted during the run are left out.
    var completed = 0
    var failed = 0
}

/// Checks the ranks of research keywords and then their popularity. Both use
/// the services of the research page, and so the same limits for requests.
struct HeadlessRefreshResearchAdapter: Sendable {
    typealias RankRefresher = @Sendable (
        _ project: KeywordResearchProjectGeneration,
        _ keyword: KeywordResearchKeywordGeneration
    ) async throws -> Void
    typealias PopularityRefresher = @Sendable (
        _ project: KeywordResearchProjectGeneration,
        _ keywords: [KeywordResearchKeywordGeneration]
    ) async throws -> [KeywordResearchMetricsOutcome]

    private static let maximumConcurrentRankChecks = 4

    private enum RankOutcome {
        case checked(KeywordResearchKeywordGeneration)
        case failed(KeywordResearchKeywordGeneration)
        /// The keyword or its project was deleted or changed during the run.
        case gone
    }

    private let refreshRank: RankRefresher
    private let refreshPopularity: PopularityRefresher

    init(refreshRank: @escaping RankRefresher, refreshPopularity: @escaping PopularityRefresher) {
        self.refreshRank = refreshRank
        self.refreshPopularity = refreshPopularity
    }

    func refresh(_ batch: HeadlessRefreshResearchBatch) async throws -> HeadlessRefreshResearchResult {
        var keywords: [KeywordResearchKeywordGeneration] = []
        var failedKeywordIDs = Set<UUID>()
        for outcome in try await refreshRanks(of: batch) {
            switch outcome {
            case .checked(let keyword):
                keywords.append(keyword)
            case .failed(let keyword):
                keywords.append(keyword)
                failedKeywordIDs.insert(keyword.id)
            case .gone:
                break
            }
        }

        do {
            let outcomes = try await refreshPopularity(batch.project, keywords)
            failedKeywordIDs.formUnion(outcomes.filter(Self.isFailure).map(\.keywordGeneration.id))
        } catch is KeywordResearchProjectStoreError {
            // One of the keywords was deleted in the meantime. The next run gets the others.
        } catch {
            if error is CancellationError || Task.isCancelled { throw CancellationError() }
            failedKeywordIDs.formUnion(keywords.map(\.id))
        }
        return HeadlessRefreshResearchResult(completed: keywords.count, failed: failedKeywordIDs.count)
    }

    private func refreshRanks(of batch: HeadlessRefreshResearchBatch) async throws -> [RankOutcome] {
        try await withThrowingTaskGroup(of: RankOutcome.self) { group in
            var outcomes: [RankOutcome] = []
            for (index, keyword) in batch.keywords.enumerated() {
                if index >= Self.maximumConcurrentRankChecks, let outcome = try await group.next() {
                    outcomes.append(outcome)
                }
                group.addTask { try await refreshRank(of: keyword, in: batch.project) }
            }
            for try await outcome in group {
                outcomes.append(outcome)
            }
            return outcomes
        }
    }

    private func refreshRank(
        of keyword: KeywordResearchKeywordGeneration,
        in project: KeywordResearchProjectGeneration
    ) async throws -> RankOutcome {
        do {
            try Task.checkCancellation()
            try await refreshRank(project, keyword)
            return .checked(keyword)
        } catch is KeywordResearchProjectStoreError {
            return .gone
        } catch {
            if error is CancellationError || Task.isCancelled { throw CancellationError() }
            return .failed(keyword)
        }
    }

    /// A missing or expired Apple Ads connection is no failure of the run. Settings asks for it.
    private static func isFailure(_ outcome: KeywordResearchMetricsOutcome) -> Bool {
        switch outcome.issue?.code {
        case .missingContextApp, .missingSession, .reconnectRequired, .configurationChanged,
             .unsupportedStorefront, nil:
            false
        default:
            true
        }
    }
}
