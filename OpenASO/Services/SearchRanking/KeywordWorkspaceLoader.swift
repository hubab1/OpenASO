import Foundation
import SwiftData

/// The keywords of one app with everything the keyword page shows about them.
struct KeywordWorkspaceContent: Sendable {
    /// Every row holds its complete ranking history. Best rank first.
    let rows: [KeywordWorkspaceRow]
    fileprivate let histories: [String: KeywordHistory]

    init(rows: [KeywordWorkspaceRow]) {
        self.init(rows: rows, histories: [:])
    }

    fileprivate init(rows: [KeywordWorkspaceRow], histories: [String: KeywordHistory]) {
        self.rows = rows
        self.histories = histories
    }
}

/// How one app ranked for one query in all regular searches.
private struct KeywordHistory: Sendable {
    /// The searches of one stored period.
    struct Period: Sendable {
        let version: RankingChunkVersion
        let searches: [KeywordRankingCrawlSummary]
    }

    /// Oldest first.
    let periods: [Period]
    let searches: [KeywordRankingCrawlSummary]
    /// The apps in the first five places of the newest search.
    let topApps: [RankedApp]
}

extension RankingResultLists {
    /// The regular searches with one app's rank, oldest first.
    func searches(rankingApp appStoreID: Int64) -> [KeywordRankingCrawlSummary] {
        zip(crawls, positions(of: appStoreID)).compactMap { crawl, rank in
            crawl.isTrackedRecovery ? nil : KeywordRankingCrawlSummary(crawl, rank: rank)
        }
    }
}

enum KeywordWorkspaceLoader {
    /// Reads the keywords of one app. Histories that did not change since
    /// `previous` was read are taken from there.
    static func load(
        appStoreID: Int64, previous: KeywordWorkspaceContent? = nil, in modelContext: ModelContext
    ) throws -> KeywordWorkspaceContent {
        let tracks = try modelContext.fetch(FetchDescriptor<TrackedAppKeyword>(
            predicate: #Predicate { $0.appStoreID == appStoreID }
        )).map(KeywordTrackSnapshot.init)
        let queryKeys = Array(Set(tracks.map(\.queryKey)))
        let metrics = try fetchMetrics(queryKeys: queryKeys, in: modelContext)
        let statuses = try TrackedKeywordRefreshStatusStore.snapshots(for: tracks.map(\.identityKey), in: modelContext)
        try Task.checkCancellation()
        let histories = try loadHistories(
            queryKeys: queryKeys, appStoreID: appStoreID, previous: previous?.histories ?? [:], in: modelContext
        )
        try Task.checkCancellation()
        let iconURLs = try fetchIconURLs(
            appStoreIDs: Set(histories.values.lazy.flatMap(\.topApps).map(\.appStoreID)), in: modelContext
        )

        let rows = tracks.map { track in
            let history = histories[track.queryKey]
            return KeywordWorkspaceRow(
                track: track,
                storefront: StorefrontCatalog.definitionsByCode[track.storefront],
                metrics: metrics[track.queryKey],
                refreshStatus: TrackedKeywordRefreshStatusStore.snapshot(
                    trackCreatedAt: track.createdAt,
                    legacyMessage: track.statusMessage,
                    legacyUpdatedAt: track.lastRefreshAt ?? track.createdAt,
                    persisted: statuses[track.identityKey]
                ),
                history: history?.searches ?? [],
                rankingApps: (history?.topApps ?? []).map {
                    KeywordRankingAppSummary($0, iconURLString: iconURLs[$0.appStoreID])
                }
            )
        }
        return KeywordWorkspaceContent(rows: KeywordWorkspaceProjection.orderedRows(rows), histories: histories)
    }

    private static func fetchMetrics(
        queryKeys: [String], in modelContext: ModelContext
    ) throws -> [String: KeywordMetricsSnapshot] {
        let metrics = try modelContext.fetch(FetchDescriptor<KeywordDailyMetric>(
            predicate: #Predicate { queryKeys.contains($0.queryKey) }
        ))
        return Dictionary(metrics.map { ($0.queryKey, KeywordMetricsSnapshot($0)) }) { $1 }
    }

    private static func loadHistories(
        queryKeys: [String], appStoreID: Int64, previous: [String: KeywordHistory], in modelContext: ModelContext
    ) throws -> [String: KeywordHistory] {
        let stored = Dictionary(
            grouping: try RankingResultStore.versions(queryKeys: queryKeys, in: modelContext), by: \.queryKey
        )
        var histories = previous.filter { queryKey, history in stored[queryKey] == history.periods.map(\.version) }

        // A refresh adds one search to the newest period. The older ones stay.
        var periods: [String: KeywordHistory.Period] = [:]
        let changed = stored.filter { queryKey, _ in histories[queryKey] == nil }
        for (queryKey, versions) in changed {
            for period in previous[queryKey]?.periods ?? [] where versions.contains(period.version) {
                periods[period.version.chunkKey] = period
            }
        }
        let missingKeys = changed.values.joined().map(\.chunkKey).filter { periods[$0] == nil }
        let loaded = try RankingResultStore.packedLists(chunkKeys: missingKeys, in: modelContext)
            .concurrentMap(batchSize: 8) { lists in
                KeywordHistory.Period(
                    version: lists.version, searches: try lists.expanded().searches(rankingApp: appStoreID)
                )
            }
        for period in loaded { periods[period.version.chunkKey] = period }

        let changedPeriods = changed.mapValues { versions in versions.compactMap { periods[$0.chunkKey] } }
        let topApps = try fetchTopApps(of: Array(changedPeriods.values), in: modelContext)
        for (queryKey, periods) in changedPeriods {
            let searches = periods.flatMap(\.searches)
            histories[queryKey] = KeywordHistory(
                periods: periods, searches: searches, topApps: searches.last.flatMap { topApps[$0.id] } ?? []
            )
        }
        return histories
    }

    /// The first five places of each query's newest search, by search ID.
    private static func fetchTopApps(
        of histories: [[KeywordHistory.Period]], in modelContext: ModelContext
    ) throws -> [String: [RankedApp]] {
        var searchIDsByChunk: [ExactText: Set<String>] = [:]
        for periods in histories {
            guard let newest = periods.last(where: { !$0.searches.isEmpty }), let search = newest.searches.last else { continue }
            searchIDsByChunk[ExactText(newest.version.chunkKey), default: []].insert(search.id)
        }
        return try RankingResultStore.lists(observationKeysByChunk: searchIDsByChunk, maximumPosition: 5, in: modelContext)
            .mapValues(\.apps)
    }

    private static func fetchIconURLs(
        appStoreIDs: Set<Int64>, in modelContext: ModelContext
    ) throws -> [Int64: String] {
        var iconURLs: [Int64: String] = [:]
        for appIDs in Array(appStoreIDs).batches(of: 500) {
            var descriptor = FetchDescriptor<StoreApp>(predicate: #Predicate { appIDs.contains($0.appStoreID) })
            descriptor.propertiesToFetch = [\.appStoreID, \.iconURLString]
            for app in try modelContext.fetch(descriptor) {
                iconURLs[app.appStoreID] = app.iconURLString
            }
        }
        return iconURLs
    }
}
