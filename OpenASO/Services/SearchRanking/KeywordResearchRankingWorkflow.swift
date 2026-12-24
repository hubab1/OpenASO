import Foundation
import SwiftData

struct KeywordResearchRankingItemSnapshot: Equatable, Hashable, Identifiable, Sendable {
    let id: String
    let position: Int
    let appStoreID: Int64
    let bundleID: String?
    let name: String
    let subtitle: String?
    let sellerName: String?
}

struct KeywordResearchRankingObservationSnapshot: Equatable, Hashable, Identifiable, Sendable {
    let id: String
    let projectGeneration: KeywordResearchProjectGeneration
    let keywordGeneration: KeywordResearchKeywordGeneration
    let queryKey: String
    let term: String
    let storefront: String
    let platform: AppPlatform
    let observedAt: Date
    let observedHour: Int
    let source: RankingSource
    let resultCount: Int
    let submissionCount: Int
    let winningCount: Int
    let confidence: String?
    let items: [KeywordResearchRankingItemSnapshot]
}

extension KeywordResearchRankingObservationSnapshot {
    init(
        _ observation: RankingCrawlRecord,
        apps: [RankedApp],
        projectGeneration: KeywordResearchProjectGeneration,
        keywordGeneration: KeywordResearchKeywordGeneration
    ) {
        self.init(
            id: observation.observationKey,
            projectGeneration: projectGeneration,
            keywordGeneration: keywordGeneration,
            queryKey: observation.queryKey,
            term: observation.keyword,
            storefront: observation.storefront,
            platform: observation.platform,
            observedAt: observation.observedAt,
            observedHour: observation.observedHour,
            source: observation.source,
            resultCount: observation.resultCount,
            submissionCount: observation.submissionCount,
            winningCount: observation.winningCount,
            confidence: observation.confidenceRaw,
            items: apps.map { app in
                KeywordResearchRankingItemSnapshot(
                    id: RankingFact.makeItemKey(
                        observationKey: observation.observationKey, appStoreID: app.appStoreID
                    ),
                    position: app.position,
                    appStoreID: app.appStoreID,
                    bundleID: app.bundleID,
                    name: app.name,
                    subtitle: app.subtitle,
                    sellerName: app.sellerName
                )
            }
        )
    }
}

/// App-only ranking workflow for pre-live research memberships.
///
/// SwiftData models remain inside `BackgroundModelStore` operations. The
/// provider request runs between a read preflight and a single revalidated
/// write, so a deleted, replaced, or retargeted generation cannot receive a
/// late observation.
actor KeywordResearchRankingWorkflow {
    /// Persisted crawls always request the full supported result window.
    /// The shared crawl schema has no completeness dimension, so allowing a
    /// caller-selected prefix could replace and prune a fuller same-day crawl.
    static let persistedResultLimit = SearchRankingCrawl.fullKeywordRankingLimit

    private let modelStore: BackgroundModelStore
    private let rankingCoordinator: RankingRefreshCoordinator
    private let targetResolver = KeywordResearchTargetResolver()

    init(
        backgroundModelStore: BackgroundModelStore,
        rankingCoordinator: RankingRefreshCoordinator
    ) {
        self.modelStore = backgroundModelStore
        self.rankingCoordinator = rankingCoordinator
    }

    func refresh(
        projectGeneration: KeywordResearchProjectGeneration,
        keywordGeneration: KeywordResearchKeywordGeneration
    ) async throws -> KeywordResearchRankingObservationSnapshot {
        let targetResolver = targetResolver
        let target = try await modelStore.read { modelContext in
            try targetResolver.requireTarget(
                projectGeneration: projectGeneration,
                keywordGeneration: keywordGeneration,
                in: modelContext
            )
        }
        try Task.checkCancellation()

        let request = RankingRefreshRequest(
            identityKey: keywordGeneration.id.uuidString.lowercased(),
            queryKey: target.queryKey,
            term: target.term,
            storefront: target.storefront,
            platform: target.platform
        )
        let pageResult: RankingRefreshPageResult
        do {
            pageResult = try await rankingCoordinator.fetchRankingPage(
                for: request,
                limit: Self.persistedResultLimit
            )
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw Self.plainError(error)
        }
        try Task.checkCancellation()

        let commit = try await modelStore.write { modelContext in
            try Task.checkCancellation()
            let currentTarget = try targetResolver.requireTarget(
                projectGeneration: projectGeneration,
                keywordGeneration: keywordGeneration,
                in: modelContext
            )
            guard currentTarget == target,
                  pageResult.request.queryKey == currentTarget.queryKey
            else {
                throw KeywordResearchProjectStoreError.staleKeywordRevision(
                    keywordGeneration.id
                )
            }

            let query = try targetResolver.requireQuery(for: currentTarget, in: modelContext)
            let persisted = try rankingCoordinator.persistSharedRankingObservation(
                pageResult,
                query: query,
                in: modelContext
            )
            try rankingCoordinator.rebuildDerivedStats(
                forQueryKey: currentTarget.queryKey,
                in: modelContext
            )
            let list = try RankingResultStore.list(of: persisted.observation, in: modelContext)
            let snapshot = KeywordResearchRankingObservationSnapshot(
                persisted.observation,
                apps: list.apps,
                projectGeneration: projectGeneration,
                keywordGeneration: keywordGeneration
            )
            try Task.checkCancellation()
            return CommitResult(
                snapshot: snapshot,
                shouldScheduleMetadataEnrichment: persisted.appliedIncomingPage
            )
        }

        // A successful write return is the commit point. Do not report
        // cancellation after data is durable: doing so would suppress the
        // post-commit enrichment and make an equal retry a permanent no-op.
        if commit.shouldScheduleMetadataEnrichment {
            rankingCoordinator.scheduleTopRankingMetadataEnrichment(for: pageResult)
        }
        return commit.snapshot
    }

    /// The App Store is asked in two ways. When both failed, this keeps apart
    /// what people can solve: no internet connection, and too many requests.
    /// Other connection problems, such as a timeout, can be over right away.
    static func plainError(_ error: any Error) -> OpenASOError {
        let categories: [SearchRankingFailureCategory]
        switch error {
        case SearchRankingProviderError.allProvidersFailed(let primary, let fallback):
            categories = [primary.category, fallback.category]
        case SearchRankingProviderError.fallbackUnavailable(_, let failure),
             SearchRankingProviderError.restUnavailable(_, let failure):
            categories = [failure.category]
        case let error as URLError:
            categories = [.transport(code: error.errorCode)]
        default:
            return OpenASOError.map(error)
        }
        if categories.contains(.transport(code: URLError.Code.notConnectedToInternet.rawValue)) {
            return .offline
        }
        // The App Store also answers with 403 when it gets too many requests.
        if categories.contains(.httpStatus(429)) || categories.contains(.httpStatus(403)) {
            return .rateLimited
        }
        return .providerUnavailable(error.localizedDescription)
    }
}

private extension KeywordResearchRankingWorkflow {
    struct CommitResult: Sendable {
        let snapshot: KeywordResearchRankingObservationSnapshot
        let shouldScheduleMetadataEnrichment: Bool
    }
}
