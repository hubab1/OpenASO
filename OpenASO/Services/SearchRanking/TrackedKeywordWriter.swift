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

    /// Fails when the keyword was removed, also when the same one was added
    /// again, because that one has its own notes.
    static func setNotes(_ notes: String, of keyword: KeywordTrackSnapshot, in modelContext: ModelContext) throws {
        let (identityKey, createdAt) = (keyword.identityKey, keyword.createdAt)
        var descriptor = FetchDescriptor<TrackedAppKeyword>(
            predicate: #Predicate { $0.identityKey == identityKey && $0.createdAt == createdAt }
        )
        descriptor.fetchLimit = 1
        guard let track = try modelContext.fetch(descriptor).first else {
            throw OpenASOError.providerUnavailable("The keyword was removed before its notes could be saved.")
        }
        track.notes = notes
    }

    /// Removes an app with all of its keywords and returns how many it had.
    static func deleteApp(_ appStoreID: Int64, in modelContext: ModelContext) throws -> Int {
        let tracks = try modelContext.fetch(FetchDescriptor<TrackedAppKeyword>(
            predicate: #Predicate { $0.appStoreID == appStoreID }
        ))
        try delete(tracks, in: modelContext)
        for app in try modelContext.fetch(FetchDescriptor<TrackedApp>(
            predicate: #Predicate { $0.appStoreID == appStoreID }
        )) {
            modelContext.delete(app)
        }
        return tracks.count
    }

    /// - Parameter date: Leaves keywords alone that were added later.
    static func delete(
        identityKeys: Set<String>, addedUntil date: Date = .distantFuture, in modelContext: ModelContext
    ) throws {
        try delete(ExactText.spellings(of: identityKeys).batches(of: 500).flatMap { identityKeys in
            try modelContext.fetch(FetchDescriptor<TrackedAppKeyword>(
                predicate: #Predicate { identityKeys.contains($0.identityKey) && $0.createdAt <= date }
            ))
        }, in: modelContext)
    }

    /// Removes the keywords with their daily ranks and refresh state. The
    /// searches and metrics stay, because other apps can track the same ones.
    ///
    /// SwiftData deletes many rows at once immediately, and a later error does
    /// not bring them back. So this cannot be cancelled once it began.
    static func delete(_ tracks: [TrackedAppKeyword], in modelContext: ModelContext) throws {
        try Task.checkCancellation()
        for track in tracks {
            try deleteHistory(ofKeyword: track.identityKey, in: modelContext)
            modelContext.delete(track)
        }
    }

    /// Matches keys instead of following relationships, which can miss rows
    /// from older versions.
    private static func deleteHistory(ofKeyword identityKey: String, in modelContext: ModelContext) throws {
        let keys = StoredKeyRange(childrenOf: identityKey)
        let (firstKey, endKey) = (keys.first, keys.end)
        // A keyword can contain "::" itself. The range of "a" then also has
        // the rows of "a::us::iphone::b", which must stay.
        let sharesRange = try modelContext.fetchCount(FetchDescriptor<TrackedAppKeyword>(predicate: #Predicate {
            $0.identityKey >= firstKey && $0.identityKey < endKey
        })) > 0
        let ownKeys = sharesRange ? try modelContext.fetch(FetchDescriptor<TrackedKeywordDailyRanking>(predicate: #Predicate {
            $0.snapshotKey >= firstKey && $0.snapshotKey < endKey && $0.trackIdentityKey == identityKey
        })).map(\.snapshotKey) : []

        try modelContext.delete(model: TrackedKeywordRankedResult.self, where: #Predicate {
            $0.snapshotKey >= firstKey && $0.snapshotKey < endKey && (!sharesRange || ownKeys.contains($0.snapshotKey))
        })
        try modelContext.delete(model: TrackedRankingCrawlLink.self, where: #Predicate {
            $0.snapshotKey >= firstKey && $0.snapshotKey < endKey && (!sharesRange || ownKeys.contains($0.snapshotKey))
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
    }
}
