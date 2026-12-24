import Foundation
import SwiftData
@testable import OpenASO

/// Stores daily ratings the way the app keeps them. The caller saves.
func insertRatings(_ ratings: [RatingHistoryRecord], in modelContext: ModelContext) throws {
    for (key, added) in Dictionary(grouping: ratings, by: \.chunkKey) {
        let stored = try modelContext.fetch(
            FetchDescriptor<RatingHistoryChunk>(predicate: #Predicate { $0.identityKey == key })
        ).first
        let archive = stored ?? RatingHistoryChunk(
            appStoreID: added[0].appStoreID, storefront: added[0].storefront, year: String(added[0].ratingDate.prefix(4))
        )
        try RatingHistoryStore.replace((stored.map(RatingHistoryStore.records) ?? []) + added, in: archive)
        if stored == nil { modelContext.insert(archive) }
    }
}
