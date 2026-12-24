import Foundation
import SwiftData

/// Adds, changes and removes tracked keywords. The caller owns the transaction.
enum TrackedKeywordWriter {
    /// Tracks those keywords that the app does not have yet, and returns them.
    static func add(
        _ keywords: [AddKeywordsQueryResolver.Candidate], toApp appStoreID: Int64, in modelContext: ModelContext
    ) throws -> [TrackedAppKeyword] {
        var knownKeys = try AddKeywordsQueryResolver.existingTrackIdentityKeys(
            for: keywords, appStoreID: appStoreID, in: modelContext
        )
        let newKeywords = keywords.filter { knownKeys.insert($0.trackIdentityKey(appStoreID: appStoreID)).inserted }
        guard !newKeywords.isEmpty else { return [] }

        var descriptor = FetchDescriptor<TrackedApp>(predicate: #Predicate { $0.appStoreID == appStoreID })
        descriptor.fetchLimit = 1
        guard let trackedApp = try modelContext.fetch(descriptor).first else { throw OpenASOError.appNotFound }
        let queries = try AddKeywordsQueryResolver.resolveQueries(for: newKeywords, in: modelContext)
        let tracks = newKeywords.compactMap { keyword in
            queries[keyword.queryKey].map { query in
                let track = TrackedAppKeyword(
                    term: keyword.term,
                    storefront: keyword.storefront,
                    platform: keyword.platform,
                    trackedApp: trackedApp,
                    query: query
                )
                track.notes = keyword.notes
                modelContext.insert(track)
                return track
            }
        }
        trackedApp.keywordTracks.append(contentsOf: tracks)
        return tracks
    }

    static func setNotes(_ notes: String, identityKey: String, in modelContext: ModelContext) throws {
        var descriptor = FetchDescriptor<TrackedAppKeyword>(predicate: #Predicate { $0.identityKey == identityKey })
        descriptor.fetchLimit = 1
        guard let track = try modelContext.fetch(descriptor).first else {
            throw OpenASOError.providerUnavailable("The keyword was removed before its notes could be saved.")
        }
        track.notes = notes
    }

    /// Removes all keywords of an app and returns how many it had.
    static func deleteAll(ofApp appStoreID: Int64, in modelContext: ModelContext) throws -> Int {
        let identityKeys = try modelContext.fetch(FetchDescriptor<TrackedAppKeyword>(
            predicate: #Predicate { $0.appStoreID == appStoreID }
        )).map(\.identityKey)
        try delete(identityKeys: Set(identityKeys), in: modelContext)
        return identityKeys.count
    }

    /// Removes the keywords with their daily ranks and refresh state. The
    /// searches and metrics stay, because other apps can track the same ones.
    static func delete(identityKeys: Set<String>, in modelContext: ModelContext) throws {
        for identityKeys in Array(identityKeys).batches(of: 500) {
            let tracks = try modelContext.fetch(FetchDescriptor<TrackedAppKeyword>(
                predicate: #Predicate { identityKeys.contains($0.identityKey) }
            ))
            for track in tracks {
                try Task.checkCancellation()
                // Match keys instead of following relationships, which can
                // miss rows from older versions.
                let identityKey = track.identityKey
                let snapshotKeys = StoredKeyRange(childrenOf: identityKey)
                let (firstKey, endKey) = (snapshotKeys.first, snapshotKeys.end)
                try modelContext.delete(model: TrackedKeywordRankedResult.self, where: #Predicate {
                    $0.snapshotKey >= firstKey && $0.snapshotKey < endKey
                })
                try modelContext.delete(model: TrackedRankingCrawlLink.self, where: #Predicate {
                    $0.snapshotKey >= firstKey && $0.snapshotKey < endKey
                })
                try modelContext.delete(model: TrackedKeywordDailyRanking.self, where: #Predicate {
                    $0.snapshotKey >= firstKey && $0.snapshotKey < endKey && $0.trackIdentityKey == identityKey
                })
                try modelContext.delete(model: TrackedKeywordRefreshStatus.self, where: #Predicate {
                    $0.trackIdentityKey == identityKey
                })
                try modelContext.delete(model: TrackedAppKeywordRefreshAttempt.self, where: #Predicate {
                    $0.trackIdentityKey == identityKey
                })
                modelContext.delete(track)
            }
        }
    }
}
