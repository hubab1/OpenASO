import Foundation
import SwiftData

/// Writes the keywords of one app, or their daily ranks, as CSV.
struct KeywordCSVExport: Sendable {
    let appStoreID: Int64
    let appName: String
    let storefront: StorefrontFilter
    let searchText: String
    let state: KeywordWorkspaceState

    /// Stands for "not among the results".
    private static let missingRank = "1000"

    /// The keywords on the chosen device with their latest rank.
    func keywords(in modelContext: ModelContext) throws -> String {
        let keywords = try fetchKeywords(in: modelContext)
        let metrics = try fetchMetrics(of: keywords, in: modelContext)
        let rows = try keywords.map { keyword in
            let ranks = try fetchRanks(of: keyword, since: .distantPast, limit: 2, in: modelContext)
            let (latest, previous) = (ranks.first, ranks.dropFirst().first)
            let change = if let rank = latest?.validRank, let previousRank = previous?.validRank { previousRank - rank } else { 0 }
            let metrics = metrics[keyword.queryKey]

            return TrackedKeywordCSVRow(
                appName: appName,
                appID: String(appStoreID),
                platform: keyword.platform.rawValue,
                keyword: keyword.term,
                storeDomain: keyword.storefront,
                store: Self.storeName(for: keyword.storefront),
                note: keyword.notes,
                lastUpdate: TrackedKeywordCSVFormat.string(from: keyword.lastRefreshAt ?? latest?.searchedAt),
                ranking: latest?.validRank.map(String.init) ?? Self.missingRank,
                change: String(change),
                popularity: metrics?.popularityScore.map(String.init) ?? "",
                difficulty: metrics?.difficultyScore.map(String.init) ?? "",
                appsInRanking: String(keyword.rankingAppCount ?? latest?.resultCount ?? 0),
                tags: ""
            )
        }
        return TrackedKeywordCSVFormat.encode(rows: rows)
    }

    /// Every daily rank in the chosen period for the keywords that match the
    /// filters of the keyword page.
    func rankingHistory(in modelContext: ModelContext) throws -> String {
        let searchText = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let keywords = try fetchKeywords(in: modelContext).filter { keyword in
            storefront.matches(keyword.storefront)
                && (searchText.isEmpty || keyword.term.localizedCaseInsensitiveContains(searchText))
        }
        let metrics = try fetchMetrics(of: keywords, in: modelContext)
        let rows = try keywords.flatMap { keyword in
            try rankingHistory(of: keyword, metrics: metrics[keyword.queryKey], in: modelContext)
        }
        return KeywordRankingHistoryCSVFormat.encode(rows: rows)
    }

    private func rankingHistory(
        of keyword: KeywordTrackSnapshot, metrics: KeywordMetricsSnapshot?, in modelContext: ModelContext
    ) throws -> [KeywordRankingHistoryCSVRow] {
        guard MetricFilterRange.popularity.matches(metrics?.popularityScore, in: state.popularityFilterRange),
              MetricFilterRange.difficulty.matches(metrics?.difficultyScore, in: state.difficultyFilterRange)
        else { return [] }

        let cutoff = state.selectedDateRange.cutoffDate ?? .distantPast
        let ranks = Array(try fetchRanks(of: keyword, since: cutoff, in: modelContext).reversed())
        guard ranks.count > 1,
              let firstRank = ranks.first?.validRank,
              let lastRank = ranks.last?.validRank,
              MetricFilterRange.position.matches(lastRank, in: state.positionFilterRange),
              MetricFilterRange.change.matches(firstRank - lastRank, in: state.changeFilterRange),
              !state.showsOnlyChangedKeywords || firstRank != lastRank
        else { return [] }

        let previousRanks = [nil] + ranks.map(\.validRank)
        return zip(ranks, previousRanks).map { day, previousRank in
            KeywordRankingHistoryCSVRow(
                appName: appName,
                appID: String(appStoreID),
                platform: keyword.platform.rawValue,
                keyword: keyword.term,
                storeDomain: keyword.storefront,
                store: Self.storeName(for: keyword.storefront),
                observedAt: KeywordRankingHistoryCSVFormat.string(from: day.searchedAt),
                ranking: day.validRank.map(String.init) ?? Self.missingRank,
                change: Self.changeText(from: previousRank, to: day.validRank),
                periodChange: Self.changeText(from: firstRank, to: day.validRank),
                popularity: metrics?.popularityScore.map(String.init) ?? "",
                difficulty: metrics?.difficultyScore.map(String.init) ?? "",
                appsInRanking: String(day.resultCount),
                source: day.sourceRaw,
                error: day.errorMessage ?? ""
            )
        }
    }

    // MARK: - Reading

    private func fetchKeywords(in modelContext: ModelContext) throws -> [KeywordTrackSnapshot] {
        let appStoreID = appStoreID
        return try modelContext.fetch(FetchDescriptor<TrackedAppKeyword>(
            predicate: #Predicate { $0.appStoreID == appStoreID },
            sortBy: [
                SortDescriptor(\.term, order: .forward),
                SortDescriptor(\.storefront, order: .forward),
                SortDescriptor(\.platformRaw, order: .forward)
            ]
        ))
        .filter { state.selectedPlatformFilter.matches($0.platform) }
        .map(KeywordTrackSnapshot.init)
    }

    private func fetchMetrics(
        of keywords: [KeywordTrackSnapshot], in modelContext: ModelContext
    ) throws -> [String: KeywordMetricsSnapshot] {
        try KeywordMetricsSnapshot.map(for: keywords.map(\.queryKey), in: modelContext)
    }

    /// Newest first.
    private func fetchRanks(
        of keyword: KeywordTrackSnapshot, since cutoff: Date, limit: Int? = nil, in modelContext: ModelContext
    ) throws -> [TrackedKeywordDailyRanking] {
        let identityKey = keyword.identityKey
        let keys = StoredKeyRange(childrenOf: identityKey)
        let (firstKey, endKey) = (keys.first, keys.end)
        var descriptor = FetchDescriptor<TrackedKeywordDailyRanking>(
            predicate: #Predicate {
                $0.snapshotKey >= firstKey && $0.snapshotKey < endKey && $0.trackIdentityKey == identityKey
                    && $0.searchedAt >= cutoff
            },
            sortBy: [SortDescriptor(\.searchedAt, order: .reverse)]
        )
        descriptor.fetchLimit = limit
        return try modelContext.fetch(descriptor)
    }

    // MARK: - Texts

    private static func storeName(for storefront: String) -> String {
        let code = storefront.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return StorefrontCatalog.definitionsByCode[code]?.title ?? storefront.uppercased()
    }

    private static func changeText(from previousRank: Int?, to rank: Int?) -> String {
        guard let previousRank, let rank else { return "0" }
        let change = previousRank - rank
        return change > 0 ? "+\(change)" : String(change)
    }
}
