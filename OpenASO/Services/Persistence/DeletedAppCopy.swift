import Foundation
import SwiftData

/// Everything that is deleted with an app, so that it can come back.
///
/// The saved searches, popularity, ratings and reviews are not in here, because they stay in the database.
struct DeletedAppCopy: Sendable {
    fileprivate struct Keyword: Sendable {
        let candidate: AddKeywordsQueryResolver.Candidate
        let createdAt: Date
        let lastRefreshAt: Date?
        let rankingAppCount: Int?
        let status: KeywordRefreshStatusSnapshot
        let lastAttemptAt: Date?
    }

    fileprivate struct DailyRank: Sendable {
        let snapshotKey: String
        let trackIdentityKey: String
        let rank: Int?
        let searchedAt: Date
        let sourceText: String
        let resultCount: Int
        let errorMessage: String?
    }

    let appStoreID: Int64
    fileprivate let createdAt: Date
    fileprivate let isPinned: Bool
    fileprivate let position: Int
    fileprivate let folderID: UUID?
    fileprivate let keywords: [Keyword]
    fileprivate let dailyRanks: [DailyRank]
    /// The search that a daily rank comes from, by the key of the rank.
    fileprivate let searches: [String: PersistentIdentifier]

    var keywordCount: Int { keywords.count }
}

/// Deletes apps and brings them back. The caller owns the transaction.
enum TrackedAppWriter {
    /// Deletes an app with its keywords and returns what is needed to bring it back.
    static func delete(appStoreID: Int64, in modelContext: ModelContext) throws -> DeletedAppCopy {
        guard let app = try fetchApp(appStoreID, in: modelContext) else { throw OpenASOError.appNotFound }
        let copy = try makeCopy(of: app, in: modelContext)
        _ = try TrackedKeywordWriter.deleteApp(appStoreID, in: modelContext)
        return copy
    }

    /// Brings an app back to its place. If it was added again meanwhile, it gets the keywords it does not have.
    static func restore(_ copy: DeletedAppCopy, in modelContext: ModelContext) throws {
        if try fetchApp(copy.appStoreID, in: modelContext) == nil {
            try insertApp(copy, in: modelContext)
        }
        let copies = Dictionary(copy.keywords.map {
            ($0.candidate.trackIdentityKey(appStoreID: copy.appStoreID), $0)
        }) { first, _ in first }
        let tracks = try TrackedKeywordWriter.add(
            copy.keywords.map(\.candidate), toApp: copy.appStoreID, in: modelContext
        )
        for track in tracks {
            guard let keyword = copies[track.identityKey] else { continue }
            track.createdAt = keyword.createdAt
            track.lastRefreshAt = keyword.lastRefreshAt
            track.rankingAppCount = keyword.rankingAppCount
            try restoreStatus(of: keyword, for: track, in: modelContext)
        }
        try restoreDailyRanks(copy, of: tracks, in: modelContext)
    }

    private static func fetchApp(_ appStoreID: Int64, in modelContext: ModelContext) throws -> TrackedApp? {
        var descriptor = FetchDescriptor<TrackedApp>(predicate: #Predicate { $0.appStoreID == appStoreID })
        descriptor.fetchLimit = 1
        return try modelContext.fetch(descriptor).first
    }

    // MARK: - Copying

    private static func makeCopy(of app: TrackedApp, in modelContext: ModelContext) throws -> DeletedAppCopy {
        let appStoreID = app.appStoreID
        let tracks = try modelContext.fetch(FetchDescriptor<TrackedAppKeyword>(
            predicate: #Predicate { $0.appStoreID == appStoreID }
        ))
        let statuses = try TrackedKeywordRefreshStatusStore.snapshots(for: tracks.map(\.identityKey), in: modelContext)
        let attempts = try modelContext.fetch(FetchDescriptor<TrackedAppKeywordRefreshAttempt>(
            predicate: #Predicate { $0.appStoreID == appStoreID }
        ))
        let attemptDates = Dictionary(attempts.map { ($0.trackIdentityKey, $0.lastRankingRefreshAttemptAt) }) { $1 }

        let childKeys = StoredKeyRange(childrenOf: String(appStoreID))
        let (firstKey, endKey) = (childKeys.first, childKeys.end)
        let ranks = try modelContext.fetch(FetchDescriptor<TrackedKeywordDailyRanking>(
            predicate: #Predicate { $0.snapshotKey >= firstKey && $0.snapshotKey < endKey }
        ))
        let links = try modelContext.fetch(FetchDescriptor<TrackedRankingCrawlLink>(
            predicate: #Predicate { $0.snapshotKey >= firstKey && $0.snapshotKey < endKey }
        ))

        return DeletedAppCopy(
            appStoreID: appStoreID,
            createdAt: app.createdAt,
            isPinned: app.isPinned,
            position: app.sidebarSortOrder,
            folderID: app.folder?.id,
            keywords: tracks.map { track in
                DeletedAppCopy.Keyword(
                    candidate: .init(
                        term: track.term, storefront: track.storefront, platform: track.platform, notes: track.notes
                    ),
                    createdAt: track.createdAt,
                    lastRefreshAt: track.lastRefreshAt,
                    rankingAppCount: track.rankingAppCount,
                    status: TrackedKeywordRefreshStatusStore.snapshot(
                        for: track, persisted: statuses[track.identityKey]
                    ),
                    lastAttemptAt: attemptDates[track.identityKey]
                )
            },
            dailyRanks: ranks.map { rank in
                DeletedAppCopy.DailyRank(
                    snapshotKey: rank.snapshotKey,
                    trackIdentityKey: rank.trackIdentityKey,
                    rank: rank.rank,
                    searchedAt: rank.searchedAt,
                    sourceText: rank.sourceRaw,
                    resultCount: rank.resultCount,
                    errorMessage: rank.errorMessage
                )
            },
            searches: Dictionary(links.map { ($0.snapshotKey, $0.crawl.persistentModelID) }) { $1 }
        )
    }

    // MARK: - Restoring

    private static func insertApp(_ copy: DeletedAppCopy, in modelContext: ModelContext) throws {
        let appStoreID = copy.appStoreID
        var storeApps = FetchDescriptor<StoreApp>(predicate: #Predicate { $0.appStoreID == appStoreID })
        storeApps.fetchLimit = 1
        guard let storeApp = try modelContext.fetch(storeApps).first else { throw OpenASOError.appNotFound }
        let app = TrackedApp(
            appStoreID: appStoreID, storeApp: storeApp, sidebarSortOrder: copy.position, createdAt: copy.createdAt
        )
        app.isPinned = copy.isPinned
        modelContext.insert(app)
        if let folderID = copy.folderID {
            var folders = FetchDescriptor<AppFolder>(predicate: #Predicate { $0.id == folderID })
            folders.fetchLimit = 1
            // Without its folder the app comes back below the others.
            app.folder = try modelContext.fetch(folders).first
        }
    }

    private static func restoreStatus(
        of keyword: DeletedAppCopy.Keyword, for track: TrackedAppKeyword, in modelContext: ModelContext
    ) throws {
        let status = keyword.status
        if let date = status.rankingUpdatedAt {
            try TrackedKeywordRefreshStatusStore.set(
                status.rankingMessage, domain: .ranking, for: track, updatedAt: date, in: modelContext
            )
        }
        if let date = status.popularityUpdatedAt {
            try TrackedKeywordRefreshStatusStore.set(
                status.popularityMessage, domain: .popularity, for: track, updatedAt: date, in: modelContext
            )
        }
        if let date = keyword.lastAttemptAt {
            modelContext.insert(TrackedAppKeywordRefreshAttempt(
                trackIdentityKey: track.identityKey, appStoreID: track.appStoreID, lastRankingRefreshAttemptAt: date
            ))
        }
    }

    private static func restoreDailyRanks(
        _ copy: DeletedAppCopy, of tracks: [TrackedAppKeyword], in modelContext: ModelContext
    ) throws {
        let tracks = Dictionary(tracks.map { ($0.identityKey, $0) }) { first, _ in first }
        var restoredKeys: Set<String> = []
        for copy in copy.dailyRanks {
            guard let track = tracks[copy.trackIdentityKey] else { continue }
            let rank = TrackedKeywordDailyRanking(
                rank: copy.rank,
                searchedAt: copy.searchedAt,
                source: RankingSource(rawValue: copy.sourceText) ?? .iTunesFallback,
                resultCount: copy.resultCount,
                errorMessage: copy.errorMessage,
                keywordTrack: track
            )
            rank.snapshotKey = copy.snapshotKey
            rank.sourceRaw = copy.sourceText
            modelContext.insert(rank)
            restoredKeys.insert(copy.snapshotKey)
        }

        var searches: [PersistentIdentifier: RankingCrawlRecord] = [:]
        // A search can be gone by now. Then the rank stands on its own.
        for searchIDs in Array(Set(copy.searches.values)).batches(of: 500) {
            let found = try modelContext.fetch(FetchDescriptor<RankingCrawlRecord>(
                predicate: #Predicate { searchIDs.contains($0.persistentModelID) }
            ))
            for search in found { searches[search.persistentModelID] = search }
        }
        for (snapshotKey, searchID) in copy.searches where restoredKeys.contains(snapshotKey) {
            guard let search = searches[searchID] else { continue }
            modelContext.insert(TrackedRankingCrawlLink(snapshotKey: snapshotKey, crawl: search))
        }
    }
}
