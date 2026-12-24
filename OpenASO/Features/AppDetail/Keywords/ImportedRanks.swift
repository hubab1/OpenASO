import Foundation
import SwiftData

/// The ranks that came from imported files. They belong to one app, while the
/// checks of this Mac are lists of all apps.
enum ImportedRanks {
    /// By the ID of the keyword, oldest first.
    static func fetch(
        appStoreID: Int64, in modelContext: ModelContext
    ) throws -> [String: [KeywordRankingCrawlSummary]] {
        let keys = StoredKeyRange(childrenOf: String(appStoreID))
        let (firstKey, endKey) = (keys.first, keys.end)
        let source = RankingSource.importedFile.rawValue
        let ranks = try modelContext.fetch(FetchDescriptor<TrackedKeywordDailyRanking>(
            predicate: #Predicate {
                $0.snapshotKey >= firstKey && $0.snapshotKey < endKey && $0.sourceRaw == source
            },
            sortBy: [SortDescriptor(\.searchedAt)]
        ))
        return Dictionary(grouping: ranks, by: \.trackIdentityKey).mapValues { $0.map(KeywordRankingCrawlSummary.init) }
    }
}

extension KeywordWorkspaceRow {
    /// The same keyword with more checks, in the order of their dates.
    func addingChecks(_ checks: [KeywordRankingCrawlSummary]) -> KeywordWorkspaceRow {
        let knownIDs = Set(trendSnapshots.map(\.id))
        let newChecks = checks.filter { !knownIDs.contains($0.id) }
        guard !newChecks.isEmpty else { return self }
        return KeywordWorkspaceRow(
            track: track,
            storefront: storefront,
            metrics: metrics,
            refreshStatus: refreshStatus,
            history: (trendSnapshots + newChecks).sorted { $0.searchedAt < $1.searchedAt },
            rankingApps: rankingApps
        )
    }
}
