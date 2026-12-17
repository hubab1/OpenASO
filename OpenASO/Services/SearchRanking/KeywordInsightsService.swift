import Foundation
import SwiftData

@MainActor
final class KeywordInsightsService {
    struct Workspace: Sendable {
        struct Row: Sendable {
            let metrics: KeywordMetricsSnapshot?
            let refreshStatus: KeywordRefreshStatusSnapshot
            let latestSnapshot: KeywordRankingCrawlSummary?
            let trendSnapshots: [KeywordRankingCrawlSummary]
            let rankingApps: [KeywordRankingAppSummary]
        }

        let rowsByIdentityKey: [String: Row]
    }

    private struct TrackRequest: Sendable {
        let identityKey: String
        let queryKey: String
        let createdAt: Date
        let lastRefreshAt: Date?
        let legacyStatusMessage: String?

        init(_ track: TrackedAppKeyword) {
            identityKey = track.identityKey
            queryKey = track.queryKey
            createdAt = track.createdAt
            lastRefreshAt = track.lastRefreshAt
            legacyStatusMessage = track.statusMessage
        }
    }

    private struct CrawlRecord: Sendable {
        let persistentID: PersistentIdentifier
        let queryKey: String
        let observationKey: String
        let observedAt: Date
        let source: RankingSource
        let resultCount: Int

        func summary(rank: Int?) -> KeywordRankingCrawlSummary {
            KeywordRankingCrawlSummary(
                id: observationKey,
                rank: rank,
                searchedAt: observedAt,
                source: source,
                resultCount: resultCount
            )
        }
    }

    private struct RankingRecord: Sendable {
        let crawlKey: String
        let position: Int
    }

    // Date ranges overlap. Retain the widest loaded history for each of
    // three recent views and slice it when the user narrows the chart.
    private struct CachedWorkspace {
        let id: KeywordWorkspaceProjection.MaterializationID
        let cutoff: Date?
        var workspace: Workspace

        func matchesScope(_ other: KeywordWorkspaceProjection.MaterializationID) -> Bool {
            id.appStoreID == other.appStoreID
                && id.storefrontFilterID == other.storefrontFilterID
                && id.platformFilterID == other.platformFilterID
        }

        func covers(_ other: KeywordWorkspaceProjection.MaterializationID, since start: Date?) -> Bool {
            matchesScope(other)
                && id.refreshToken == other.refreshToken
                && id.backgroundStoreRevision == other.backgroundStoreRevision
                && id.tracks == other.tracks
                && (cutoff ?? .distantPast) <= (start ?? .distantPast)
        }
    }

    private static let cacheLimit = 3
    private var cache: [CachedWorkspace] = []

    func cachedWorkspace(
        for id: KeywordWorkspaceProjection.MaterializationID
    ) -> Workspace? {
        guard let range = TrendDateRange.allCases.first(where: { $0.id == id.dateRangeID }) else { return nil }
        let cutoff = range.cutoffDate
        guard let index = cache.firstIndex(where: { $0.covers(id, since: cutoff) }) else { return nil }
        let entry = cache.remove(at: index)
        cache.append(entry)
        guard let cutoff else { return entry.workspace }

        return Workspace(rowsByIdentityKey: entry.workspace.rowsByIdentityKey.mapValues { row in
            // History is chronological. Keep the latest rank and competitors
            // even if a dormant keyword has no points in the selected range.
            guard let first = row.trendSnapshots.first, first.searchedAt < cutoff else { return row }
            return Workspace.Row(
                metrics: row.metrics,
                refreshStatus: row.refreshStatus,
                latestSnapshot: row.latestSnapshot,
                trendSnapshots: Array(row.trendSnapshots.drop(while: { $0.searchedAt < cutoff })),
                rankingApps: row.rankingApps
            )
        })
    }

    func workspace(
        for materializationID: KeywordWorkspaceProjection.MaterializationID,
        tracks: [TrackedAppKeyword],
        appStoreID: Int64,
        dateRange: TrendDateRange,
        using backgroundModelStore: BackgroundModelStore?,
        fallbackModelContext: ModelContext
    ) async throws -> Workspace {
        if let cachedWorkspace = cachedWorkspace(for: materializationID) {
            return cachedWorkspace
        }

        let requestTracks = tracks.map(TrackRequest.init)
        let cutoffDate = dateRange.cutoffDate
        let workspace: Workspace

        if let backgroundModelStore {
            workspace = try await backgroundModelStore.read { modelContext in
                try Self.loadWorkspace(
                    tracks: requestTracks,
                    appStoreID: appStoreID,
                    cutoffDate: cutoffDate,
                    in: modelContext
                )
            }
        } else {
            workspace = try Self.loadWorkspace(
                tracks: requestTracks,
                appStoreID: appStoreID,
                cutoffDate: cutoffDate,
                in: fallbackModelContext
            )
        }

        try Task.checkCancellation()
        cache.removeAll { $0.matchesScope(materializationID) }
        cache.append(CachedWorkspace(id: materializationID, cutoff: cutoffDate, workspace: workspace))
        if cache.count > Self.cacheLimit { cache.removeFirst() }
        return workspace
    }

    func updatedRows(
        for trackIdentityKeys: [String],
        appStoreID: Int64,
        dateRange: TrendDateRange,
        using backgroundModelStore: BackgroundModelStore?,
        fallbackModelContext: ModelContext
    ) async throws -> [String: Workspace.Row] {
        let identityKeys = Array(Set(trackIdentityKeys))
        guard !identityKeys.isEmpty else { return [:] }

        let cutoffDate = dateRange.cutoffDate
        let workspace: Workspace
        if let backgroundModelStore {
            workspace = try await backgroundModelStore.read { modelContext in
                let tracks = try Self.fetchTrackRequests(
                    identityKeys: identityKeys,
                    appStoreID: appStoreID,
                    in: modelContext
                )
                return try Self.loadWorkspace(
                    tracks: tracks,
                    appStoreID: appStoreID,
                    cutoffDate: cutoffDate,
                    in: modelContext
                )
            }
        } else {
            let tracks = try Self.fetchTrackRequests(
                identityKeys: identityKeys,
                appStoreID: appStoreID,
                in: fallbackModelContext
            )
            workspace = try Self.loadWorkspace(
                tracks: tracks,
                appStoreID: appStoreID,
                cutoffDate: cutoffDate,
                in: fallbackModelContext
            )
        }

        mergeUpdatedRowsIntoCache(
            workspace.rowsByIdentityKey,
            appStoreID: appStoreID,
            dateRangeID: dateRange.id
        )
        return workspace.rowsByIdentityKey
    }

    private func mergeUpdatedRowsIntoCache(
        _ rowsByIdentityKey: [String: Workspace.Row],
        appStoreID: Int64,
        dateRangeID: String
    ) {
        guard !rowsByIdentityKey.isEmpty else { return }

        // A partial update for a shorter range cannot repair a longer
        // history. Invalidate that entry rather than truncating its rows.
        cache.removeAll { $0.id.appStoreID == appStoreID && $0.id.dateRangeID != dateRangeID }
        for index in cache.indices where cache[index].id.appStoreID == appStoreID {
            var merged = cache[index].workspace.rowsByIdentityKey
            for (key, row) in rowsByIdentityKey where merged[key] != nil {
                merged[key] = row
            }
            cache[index].workspace = Workspace(rowsByIdentityKey: merged)
        }
    }

    private nonisolated static func loadWorkspace(
        tracks: [TrackRequest],
        appStoreID: Int64,
        cutoffDate: Date?,
        in modelContext: ModelContext
    ) throws -> Workspace {
        guard !tracks.isEmpty else {
            return Workspace(rowsByIdentityKey: [:])
        }

        let queryKeys = Array(Set(tracks.map(\.queryKey)))
        let metricsByQueryKey = try fetchMetrics(
            queryKeys: queryKeys,
            in: modelContext
        )
        let refreshStatusesByIdentityKey = try TrackedKeywordRefreshStatusStore.snapshots(
            for: tracks.map(\.identityKey),
            in: modelContext
        )
        let trendCrawls = try fetchCrawls(
            queryKeys: queryKeys,
            cutoffDate: cutoffDate,
            in: modelContext
        )
        var latestCrawlsByQueryKey = latestCrawlsByQueryKey(from: trendCrawls)
        let missingLatestQueryKeys = Set(queryKeys).subtracting(latestCrawlsByQueryKey.keys)
        for crawl in try fetchLatestCrawls(
            queryKeys: missingLatestQueryKeys,
            in: modelContext
        ) {
            latestCrawlsByQueryKey[crawl.queryKey] = crawl
        }
        let latestCrawlKeys = Set(latestCrawlsByQueryKey.values.map(\.observationKey))
        let trackedRankingsByCrawlKey = try fetchTrackedRankingsByCrawlKey(
            queryKeys: queryKeys,
            appStoreID: appStoreID,
            cutoffDate: cutoffDate,
            latestCrawlKeys: latestCrawlKeys,
            in: modelContext
        )
        let topResultsByCrawlKey = try fetchTopResultsByCrawlKey(
            observationIDs: latestCrawlsByQueryKey.values.map(\.persistentID),
            in: modelContext
        )
        let tracksByQueryKey = Dictionary(grouping: tracks, by: \.queryKey)
        var latestByIdentityKey: [String: KeywordRankingCrawlSummary] = [:]
        var trendByIdentityKey: [String: [KeywordRankingCrawlSummary]] = [:]

        for (queryKey, crawl) in latestCrawlsByQueryKey {
            let summary = crawl.summary(rank: trackedRankingsByCrawlKey[crawl.observationKey])
            for track in tracksByQueryKey[queryKey] ?? [] {
                latestByIdentityKey[track.identityKey] = summary
            }
        }

        for crawl in trendCrawls {
            let summary = crawl.summary(rank: trackedRankingsByCrawlKey[crawl.observationKey])
            for track in tracksByQueryKey[crawl.queryKey] ?? [] {
                trendByIdentityKey[track.identityKey, default: []].append(summary)
            }
        }

        let rowsByIdentityKey = Dictionary(
            uniqueKeysWithValues: tracks.map { track in
                let latestSnapshot = latestByIdentityKey[track.identityKey]
                return (
                    track.identityKey,
                    Workspace.Row(
                        metrics: metricsByQueryKey[track.queryKey],
                        refreshStatus: TrackedKeywordRefreshStatusStore.snapshot(
                            trackCreatedAt: track.createdAt,
                            legacyMessage: track.legacyStatusMessage,
                            legacyUpdatedAt: track.lastRefreshAt ?? track.createdAt,
                            persisted: refreshStatusesByIdentityKey[track.identityKey]
                        ),
                        latestSnapshot: latestSnapshot,
                        trendSnapshots: trendByIdentityKey[track.identityKey] ?? [],
                        rankingApps: latestSnapshot.flatMap {
                            topResultsByCrawlKey[$0.id]
                        } ?? []
                    )
                )
            }
        )
        return Workspace(rowsByIdentityKey: rowsByIdentityKey)
    }

    private nonisolated static func fetchTrackRequests(
        identityKeys: [String],
        appStoreID: Int64,
        in modelContext: ModelContext
    ) throws -> [TrackRequest] {
        let descriptor = FetchDescriptor<TrackedAppKeyword>(
            predicate: #Predicate { track in
                identityKeys.contains(track.identityKey) && track.appStoreID == appStoreID
            }
        )
        return try modelContext.fetch(descriptor).map(TrackRequest.init)
    }

    private nonisolated static func fetchMetrics(
        queryKeys: [String],
        in modelContext: ModelContext
    ) throws -> [String: KeywordMetricsSnapshot] {
        let descriptor = FetchDescriptor<KeywordDailyMetric>(
            predicate: #Predicate { metrics in
                queryKeys.contains(metrics.queryKey)
            }
        )
        return try modelContext.fetch(descriptor).reduce(into: [:]) { result, metrics in
            result[metrics.queryKey] = KeywordMetricsSnapshot(metrics)
        }
    }

    private nonisolated static func fetchCrawls(
        queryKeys: [String],
        cutoffDate: Date?,
        in modelContext: ModelContext
    ) throws -> [CrawlRecord] {
        let predicate: Predicate<RankingCrawlRecord>
        if let cutoffDate {
            predicate = #Predicate { queryKeys.contains($0.queryKey) && $0.observedAt >= cutoffDate }
        } else {
            predicate = #Predicate { queryKeys.contains($0.queryKey) }
        }
        let descriptor = FetchDescriptor<RankingCrawlRecord>(
            predicate: predicate,
            sortBy: [
                SortDescriptor(\RankingCrawlRecord.queryKey),
                SortDescriptor(\RankingCrawlRecord.observedAt)
            ]
        )
        // Keep scalar summaries, without retaining every SwiftData model
        // until the last history row has been read.
        var records: [CrawlRecord] = []
        try modelContext.enumerate(descriptor, batchSize: 1_000) { crawl in
            guard !crawl.isTrackedRecovery else { return }
            records.append(CrawlRecord(
                persistentID: crawl.persistentModelID,
                queryKey: crawl.queryKey,
                observationKey: crawl.observationKey,
                observedAt: crawl.observedAt,
                source: crawl.source,
                resultCount: crawl.resultCount
            ))
        }
        return records
    }

    private nonisolated static func fetchLatestCrawls(
        queryKeys: Set<String>,
        in modelContext: ModelContext
    ) throws -> [CrawlRecord] {
        var records: [CrawlRecord] = []
        records.reserveCapacity(queryKeys.count)

        let recoveryPrefix = RankingCrawlRecord.trackedRecoveryObservationKeyPrefix
        for queryKey in queryKeys {
            let targetQueryKey = queryKey
            var descriptor = FetchDescriptor<RankingCrawlRecord>(
                predicate: #Predicate { crawl in
                    crawl.queryKey == targetQueryKey
                        && !crawl.observationKey.starts(with: recoveryPrefix)
                },
                sortBy: [SortDescriptor(\RankingCrawlRecord.observedAt, order: .reverse)]
            )
            // The fallback only needs the latest real observation. Materializing
            // every historical crawl made stale, keyword-heavy apps slow to open.
            descriptor.fetchLimit = 1
            guard let crawl = try modelContext.fetch(descriptor).first else { continue }
            records.append(
                CrawlRecord(
                    persistentID: crawl.persistentModelID,
                    queryKey: crawl.queryKey,
                    observationKey: crawl.observationKey,
                    observedAt: crawl.observedAt,
                    source: crawl.source,
                    resultCount: crawl.resultCount
                )
            )
        }
        return records
    }

    private nonisolated static func latestCrawlsByQueryKey(
        from crawls: [CrawlRecord]
    ) -> [String: CrawlRecord] {
        crawls.reduce(into: [:]) { result, crawl in
            result[crawl.queryKey] = crawl
        }
    }

    private nonisolated static func fetchTrackedRankingsByCrawlKey(
        queryKeys: [String],
        appStoreID: Int64,
        cutoffDate: Date?,
        latestCrawlKeys: Set<String>,
        in modelContext: ModelContext
    ) throws -> [String: Int] {
        let rankings = try fetchTrackedRankings(
            queryKeys: queryKeys,
            appStoreID: appStoreID,
            cutoffDate: cutoffDate,
            in: modelContext
        )
        var rankingsByCrawlKey = Dictionary(
            uniqueKeysWithValues: rankings.map { ($0.crawlKey, $0.position) }
        )
        let missingLatestCrawlKeys = latestCrawlKeys.subtracting(rankingsByCrawlKey.keys)

        for ranking in try fetchTrackedRankings(
            crawlKeys: missingLatestCrawlKeys,
            appStoreID: appStoreID,
            in: modelContext
        ) {
            rankingsByCrawlKey[ranking.crawlKey] = ranking.position
        }
        return rankingsByCrawlKey
    }

    private nonisolated static func fetchTrackedRankings(
        queryKeys: [String],
        appStoreID: Int64,
        cutoffDate: Date?,
        in modelContext: ModelContext
    ) throws -> [RankingRecord] {
        let rankings: [RankingFact]
        if let cutoffDate {
            var descriptor = FetchDescriptor<RankingFact>(
                predicate: #Predicate { ranking in
                    queryKeys.contains(ranking.observation.queryKey)
                        && ranking.appStoreID == appStoreID
                        && ranking.observation.observedAt >= cutoffDate
                }
            )
            descriptor.relationshipKeyPathsForPrefetching = [\.observation]
            rankings = try modelContext.fetch(descriptor)
        } else {
            var descriptor = FetchDescriptor<RankingFact>(
                predicate: #Predicate { ranking in
                    queryKeys.contains(ranking.observation.queryKey)
                        && ranking.appStoreID == appStoreID
                }
            )
            descriptor.relationshipKeyPathsForPrefetching = [\.observation]
            rankings = try modelContext.fetch(descriptor)
        }
        return rankings.map {
            RankingRecord(crawlKey: $0.crawlKey, position: $0.position)
        }
    }

    private nonisolated static func fetchTrackedRankings(
        crawlKeys: Set<String>,
        appStoreID: Int64,
        in modelContext: ModelContext
    ) throws -> [RankingRecord] {
        guard !crawlKeys.isEmpty else { return [] }

        var records: [RankingRecord] = []
        for crawlKeyChunk in chunks(
            Array(crawlKeys),
            size: 500
        ) {
            var descriptor = FetchDescriptor<RankingFact>(
                predicate: #Predicate { ranking in
                    crawlKeyChunk.contains(ranking.observation.observationKey)
                        && ranking.appStoreID == appStoreID
                }
            )
            descriptor.relationshipKeyPathsForPrefetching = [\.observation]
            records.append(contentsOf: try modelContext.fetch(descriptor).map {
                RankingRecord(crawlKey: $0.crawlKey, position: $0.position)
            })
        }
        return records
    }

    private nonisolated static func fetchTopResultsByCrawlKey(
        observationIDs: [PersistentIdentifier],
        in modelContext: ModelContext
    ) throws -> [String: [KeywordRankingAppSummary]] {
        guard !observationIDs.isEmpty else { return [:] }

        var rankings: [RankingFact] = []
        for observationIDChunk in chunks(
            observationIDs,
            size: 500
        ) {
            var descriptor = FetchDescriptor<RankingFact>(
                predicate: #Predicate { ranking in
                    observationIDChunk.contains(ranking.observation.persistentModelID)
                        && ranking.position <= 5
                },
                sortBy: [
                    SortDescriptor(\RankingFact.position, order: .forward)
                ]
            )
            descriptor.relationshipKeyPathsForPrefetching = [\.observation, \.revision]
            rankings.append(contentsOf: try modelContext.fetch(descriptor))
        }
        // Resolve icon URLs with the workspace, not one main-thread catalog
        // fetch per visible competitor. Keep only scalar values across actors.
        var iconURLsByAppID: [Int64: String] = [:]
        for appIDs in chunks(Array(Set(rankings.map(\.appStoreID))), size: 500) {
            var descriptor = FetchDescriptor<StoreApp>(predicate: #Predicate {
                appIDs.contains($0.appStoreID)
            })
            descriptor.propertiesToFetch = [\.appStoreID, \.iconURLString]
            for app in try modelContext.fetch(descriptor) {
                iconURLsByAppID[app.appStoreID] = app.iconURLString
            }
        }
        var resultsByCrawlKey: [String: [KeywordRankingAppSummary]] = [:]
        for ranking in rankings {
            resultsByCrawlKey[ranking.crawlKey, default: []].append(
                KeywordRankingAppSummary(ranking, iconURLString: iconURLsByAppID[ranking.appStoreID])
            )
        }
        return resultsByCrawlKey
    }

    private nonisolated static func chunks<Element>(
        _ values: [Element],
        size: Int
    ) -> [[Element]] {
        stride(from: 0, to: values.count, by: size).map { startIndex in
            Array(values[startIndex..<min(startIndex + size, values.count)])
        }
    }
}
