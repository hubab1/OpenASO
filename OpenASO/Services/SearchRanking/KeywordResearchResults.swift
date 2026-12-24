import Foundation
import SwiftData

/// What is saved about one keyword in one country on one device.
struct KeywordResearchResults: Equatable, Sendable {
    struct TopApp: Equatable, Identifiable, Sendable {
        let appStoreID: Int64
        let name: String
        let iconURLString: String?

        var id: Int64 { appStoreID }
    }

    /// When the App Store was last asked. Nil before the first check.
    var checkedAt: Date?
    /// The first apps of that check, the best one first.
    var topApps: [TopApp] = []
    var popularity: Int?
    var popularityUpdatedAt: Date?
}

extension KeywordResearchResults {
    static let topAppCount = 5

    /// SQLite takes only a limited number of values in one request.
    private static let chunkSize = 500

    /// Reads the saved results of many keywords in one go. Keywords without any are left out.
    static func load(
        for queryKeys: [String],
        in modelContext: ModelContext
    ) throws -> [String: KeywordResearchResults] {
        let queryKeys = Array(Set(queryKeys))
        var results: [String: KeywordResearchResults] = [:]

        let checks = try queryKeys.compactMap { try newestCheck(for: $0, in: modelContext) }
        let topApps = try topApps(of: checks, in: modelContext)
        for check in checks {
            results[check.queryKey] = KeywordResearchResults(
                checkedAt: check.observedAt, topApps: topApps[check.observationKey] ?? []
            )
        }

        for (queryKey, metric) in try KeywordDailyMetric.byQueryKey(queryKeys, in: modelContext)
        where metric.popularityScore != nil {
            results[queryKey, default: KeywordResearchResults()].popularity = metric.popularityScore
            results[queryKey]?.popularityUpdatedAt = metric.updatedAt
        }
        return results
    }

    private static func newestCheck(
        for queryKey: String,
        in modelContext: ModelContext
    ) throws -> RankingCrawlRecord? {
        let recoveryPrefix = RankingCrawlRecord.trackedRecoveryObservationKeyPrefix
        var descriptor = FetchDescriptor<RankingCrawlRecord>(
            // Recovered records only know the rank of one app.
            predicate: #Predicate { $0.queryKey == queryKey && !$0.observationKey.starts(with: recoveryPrefix) },
            sortBy: [SortDescriptor(\.observedAt, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        return try modelContext.fetch(descriptor).first
    }

    /// The first apps of each check, by its observation key.
    private static func topApps(
        of checks: [RankingCrawlRecord],
        in modelContext: ModelContext
    ) throws -> [ExactText: [TopApp]] {
        let topApps = try RankingResultStore.lists(of: checks, limit: topAppCount, in: modelContext)
            .mapValues { $0.apps.filter { $0.position <= topAppCount } }
        let iconURLStrings = try iconURLStrings(forApps: topApps.values.joined().map(\.appStoreID), in: modelContext)
        return topApps.mapValues { apps in
            apps.map {
                TopApp(appStoreID: $0.appStoreID, name: $0.name, iconURLString: iconURLStrings[$0.appStoreID])
            }
        }
    }

    private static func iconURLStrings(
        forApps appStoreIDs: [Int64],
        in modelContext: ModelContext
    ) throws -> [Int64: String] {
        var iconURLStrings: [Int64: String] = [:]
        for ids in chunks(of: Array(Set(appStoreIDs))) {
            var descriptor = FetchDescriptor<StoreApp>(predicate: #Predicate { ids.contains($0.appStoreID) })
            descriptor.propertiesToFetch = [\.appStoreID, \.iconURLString]
            for app in try modelContext.fetch(descriptor) {
                iconURLStrings[app.appStoreID] = app.iconURLString
            }
        }
        return iconURLStrings
    }

    private static func chunks<Element>(of elements: [Element]) -> [[Element]] {
        stride(from: 0, to: elements.count, by: chunkSize).map {
            Array(elements[$0..<min($0 + chunkSize, elements.count)])
        }
    }
}
