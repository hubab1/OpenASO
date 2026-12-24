import Foundation
import SwiftData

/// The keywords of one app with everything the keyword page shows about them.
struct KeywordWorkspaceContent: Sendable {
    /// Every row holds its complete ranking history. Best rank first.
    let rows: [KeywordWorkspaceRow]
    fileprivate let histories: [ExactText: KeywordHistory]

    init(rows: [KeywordWorkspaceRow]) {
        self.init(rows: rows, histories: [:])
    }

    fileprivate init(rows: [KeywordWorkspaceRow], histories: [ExactText: KeywordHistory]) {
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
        /// The apps in the first five places of the newest search. Nil when
        /// only the ranks were read.
        let topApps: [RankedApp]?

        init(_ period: PackedRankingLists, rankingApp appStoreID: Int64) throws {
            version = period.version
            searches = try period.expanded().searches(rankingApp: appStoreID)
            topApps = nil
        }

        init(_ period: PackedRankingChunk, rankingApp appStoreID: Int64) throws {
            let lists = try period.expandedLists()
            version = period.version
            searches = lists.searches(rankingApp: appStoreID)
            guard let newest = lists.crawls.lastIndex(where: { !$0.isTrackedRecovery }) else {
                topApps = []
                return
            }
            let texts = try period.expandedTexts()
            topApps = try lists.entries(inCrawl: newest, maximumPosition: 5).map {
                try texts.app(record: $0.record, position: $0.position, appStoreID: lists.appStoreIDs[$0.record])
            }
        }
    }

    /// Oldest first.
    let periods: [Period]
    let searches: [KeywordRankingCrawlSummary]
    let topApps: [RankedApp]

    init(periods: [Period]) {
        self.periods = periods
        searches = periods.flatMap(\.searches)
        topApps = Self.newest(of: periods)?.topApps ?? []
    }

    static func newest(of periods: [Period]) -> Period? {
        periods.last { !$0.searches.isEmpty }
    }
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
        let queryKeys = Set(tracks.map { ExactText($0.queryKey) }).map(\.value)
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
        return Dictionary(metrics.map { ($0.queryKey, KeywordMetricsSnapshot($0)) }) { first, _ in first }
    }

    private static func loadHistories(
        queryKeys: [String], appStoreID: Int64, previous: [ExactText: KeywordHistory], in modelContext: ModelContext
    ) throws -> [ExactText: KeywordHistory] {
        let stored = Dictionary(
            grouping: try RankingResultStore.versions(queryKeys: queryKeys, in: modelContext)
        ) { ExactText($0.queryKey) }
        var histories = previous.filter { queryKey, history in stored[queryKey] == history.periods.map(\.version) }

        // A refresh adds one search to the newest period. The older ones stay.
        var periods: [ExactText: KeywordHistory.Period] = [:]
        let changed = stored.filter { queryKey, _ in histories[queryKey] == nil }
        for (queryKey, versions) in changed {
            for period in previous[queryKey]?.periods ?? [] where versions.contains(period.version) {
                periods[period.version.chunkKey] = period
            }
        }

        // A refresh can replace a period at any time. Its ranks and top apps
        // come from one read, so they always belong to the same searches.
        func readWithTopApps(_ chunkKeys: [String]) throws {
            for period in try RankingResultStore.chunks(chunkKeys: chunkKeys, in: modelContext)
                .concurrentMap(batchSize: 4, { try KeywordHistory.Period($0, rankingApp: appStoreID) }) {
                periods[period.version.chunkKey] = period
            }
        }
        try readWithTopApps(changed.values.compactMap(\.last?.chunkKey).filter { periods[$0]?.topApps == nil })
        let olderKeys = changed.values.joined().map(\.chunkKey).filter { periods[$0] == nil }
        for period in try RankingResultStore.packedLists(chunkKeys: olderKeys, in: modelContext)
            .concurrentMap(batchSize: 8, { try KeywordHistory.Period($0, rankingApp: appStoreID) }) {
            periods[period.version.chunkKey] = period
        }
        // The newest period can lack regular searches. Then an older one counts.
        try readWithTopApps(changed.values.compactMap { versions in
            let newest = KeywordHistory.newest(of: versions.compactMap { periods[$0.chunkKey] })
            return newest?.topApps == nil ? newest?.version.chunkKey : nil
        })

        for (queryKey, versions) in changed {
            histories[queryKey] = KeywordHistory(periods: versions.compactMap { periods[$0.chunkKey] })
        }
        return histories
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
