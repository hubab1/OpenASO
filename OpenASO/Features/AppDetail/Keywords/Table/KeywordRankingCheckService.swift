import Foundation
import SwiftData

/// Reads the saved checks of a keyword, and asks the App Store for new results.
struct KeywordRankingCheckService: Sendable {
    let store: BackgroundModelStore
    let coordinator: RankingRefreshCoordinator

    /// - Parameter appStoreID: Its rank comes with each check.
    func savedChecks(of keyword: RankedKeyword, appStoreID: Int64?) async throws -> [KeywordRankingCrawlSummary] {
        try await store.read { context in
            try Self.savedChecks(of: keyword, appStoreID: appStoreID, in: context)
        }
    }

    static func savedChecks(
        of keyword: RankedKeyword, appStoreID: Int64?, in context: ModelContext
    ) throws -> [KeywordRankingCrawlSummary] {
        try RankingResultStore.packedLists(queryKey: keyword.queryKey, in: context)
            .concurrentMap(batchSize: 4) { try $0.expanded().searches(rankingApp: appStoreID ?? 0) }
            .flatMap(\.self)
    }

    /// Saves the results for every app that tracks the keyword, or just for the keyword when no app does.
    func check(_ keyword: RankedKeyword) async throws {
        let request = RankingRefreshRequest(
            identityKey: keyword.queryKey,
            queryKey: keyword.queryKey,
            term: keyword.term,
            storefront: keyword.storefrontCode,
            platform: keyword.platform
        )
        let page: RankingRefreshPageResult
        do {
            page = try await coordinator.fetchRankingPage(for: request)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        }

        let isNewest = try await store.write { context in
            try Task.checkCancellation()
            return try save(page, for: keyword, in: context)
        }
        // Loads the details of the first apps, which search results come without.
        if isNewest { coordinator.scheduleTopRankingMetadataEnrichment(for: page) }
    }

    /// Returns whether no newer results were saved in the meantime.
    private func save(
        _ page: RankingRefreshPageResult, for keyword: RankedKeyword, in context: ModelContext
    ) throws -> Bool {
        let queryKey = keyword.queryKey
        let tracks = try context.fetch(FetchDescriptor<TrackedAppKeyword>(
            predicate: #Predicate { $0.query.queryKey == queryKey }
        ))
        guard let group = RankingRequestGroup.normalizedGroups(for: tracks.map(RankingRefreshRequest.init)).first else {
            let query = try KeywordQuery.fetchOrInsert(
                term: keyword.term, storefront: keyword.storefrontCode, platform: keyword.platform, in: context
            )
            return try coordinator.persistSharedRankingObservation(page, query: query, in: context).appliedIncomingPage
        }
        return try group.pageResults(fanningOut: page).reduce(false) { isNewest, page in
            try coordinator.persistRankingPageTransaction(page, in: context).appliedSharedObservation || isNewest
        }
    }
}
