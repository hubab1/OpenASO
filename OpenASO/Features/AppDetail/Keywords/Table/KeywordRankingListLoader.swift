import Foundation
import SwiftData

enum KeywordRankingListLoader {
    static let ratingSnapshotLimit = 31

    struct LoadID: Hashable, Sendable {
        let crawlKey: String?
        let storefrontCode: String
        let includesScreenshots: Bool
    }

    struct Snapshot: Sendable {
        let items: [KeywordRankingListItem]
        let rows: [KeywordRankingCatalogRow]
        let storefrontLanguageCode: String?
        let storefrontFlagEmoji: String?
        let includesScreenshots: Bool
    }

    static func load(
        crawlKey: String?,
        fallbackItems: [KeywordRankingListItem],
        storefrontCode: String,
        includesScreenshots: Bool,
        in modelContext: ModelContext,
        checkCancellation: () throws -> Void = { try Task.checkCancellation() }
    ) throws -> Snapshot {
        try checkCancellation()
        let items = try rankingItems(
            crawlKey: crawlKey,
            fallbackItems: fallbackItems,
            in: modelContext,
            checkCancellation: checkCancellation
        )
        try checkCancellation()

        guard !items.isEmpty else {
            return Snapshot(
                items: [],
                rows: [],
                storefrontLanguageCode: nil,
                storefrontFlagEmoji: nil,
                includesScreenshots: includesScreenshots
            )
        }

        let normalizedStorefront = normalized(storefrontCode)
        let appStoreIDs = items.map(\.appStoreID)
        let appStoreIDSet = Set(appStoreIDs)
        let storefront = try storefrontDisplay(
            for: normalizedStorefront,
            in: modelContext,
            checkCancellation: checkCancellation
        )
        try checkCancellation()
        let storeAppsByID = try storeAppsByID(
            appStoreIDs: appStoreIDs,
            in: modelContext,
            checkCancellation: checkCancellation
        )
        try checkCancellation()
        let storefrontMetadataByID = try metadataByAppStoreID(
            storefront: normalizedStorefront,
            appStoreIDSet: appStoreIDSet,
            includesScreenshots: includesScreenshots,
            in: modelContext,
            checkCancellation: checkCancellation
        )
        try checkCancellation()
        let usMetadataByID: [Int64: AppStorefrontMetadataDisplayValue]
        if normalizedStorefront == "us" {
            usMetadataByID = storefrontMetadataByID
        } else {
            // Rows only fall back to US names and dates, never to screenshots.
            usMetadataByID = try metadataByAppStoreID(
                storefront: "us",
                appStoreIDSet: appStoreIDSet,
                includesScreenshots: false,
                in: modelContext,
                checkCancellation: checkCancellation
            )
        }
        try checkCancellation()
        let latestRatingsByID = try latestRatingsByID(
            storefront: normalizedStorefront,
            appStoreIDs: appStoreIDs,
            in: modelContext,
            checkCancellation: checkCancellation
        )
        try checkCancellation()
        let ratingSnapshotsByID = try ratingSnapshotsByID(
            storefront: normalizedStorefront,
            appStoreIDs: appStoreIDs,
            in: modelContext,
            checkCancellation: checkCancellation
        )
        try checkCancellation()

        let rows = items.map { item in
            KeywordRankingCatalogRow(
                item: item,
                storeApp: storeAppsByID[item.appStoreID],
                storefrontMetadata: storefrontMetadataByID[item.appStoreID],
                usMetadata: usMetadataByID[item.appStoreID],
                latestRating: latestRatingsByID[item.appStoreID],
                ratingSnapshots: ratingSnapshotsByID[item.appStoreID] ?? []
            )
        }
        try checkCancellation()

        return Snapshot(
            items: items,
            rows: rows,
            storefrontLanguageCode: storefront?.languageCode,
            storefrontFlagEmoji: storefront?.flagEmoji,
            includesScreenshots: includesScreenshots
        )
    }

    private static func rankingItems(
        crawlKey: String?,
        fallbackItems: [KeywordRankingListItem],
        in modelContext: ModelContext,
        checkCancellation: () throws -> Void
    ) throws -> [KeywordRankingListItem] {
        guard let crawlKey else {
            return fallbackItems
        }

        var descriptor = FetchDescriptor<RankingCrawlRecord>(
            predicate: #Predicate { crawl in
                crawl.observationKey == crawlKey
            }
        )
        descriptor.fetchLimit = 1
        guard let crawl = try modelContext.fetch(descriptor).first else { return [] }
        let list = try RankingResultStore.list(of: crawl, in: modelContext)
        try checkCancellation()
        return list.apps.map { KeywordRankingListItem(result: KeywordRankingAppSummary($0)) }
    }

    private static func storefrontDisplay(
        for storefront: String,
        in modelContext: ModelContext,
        checkCancellation: () throws -> Void
    ) throws -> StorefrontDisplayValue? {
        let targetStorefront = storefront
        let descriptor = FetchDescriptor<Storefront>(
            predicate: #Predicate { storefront in
                storefront.code == targetStorefront
            }
        )
        let storefronts = try modelContext.fetch(descriptor)
        try checkCancellation()
        return storefronts.first.map(StorefrontDisplayValue.init)
    }

    private static func storeAppsByID(
        appStoreIDs: [Int64],
        in modelContext: ModelContext,
        checkCancellation: () throws -> Void
    ) throws -> [Int64: StoreAppDisplayValue] {
        let descriptor = FetchDescriptor<StoreApp>(
            predicate: #Predicate { app in
                appStoreIDs.contains(app.appStoreID)
            }
        )
        let storeApps = try modelContext.fetch(descriptor)
        try checkCancellation()
        return Dictionary(
            uniqueKeysWithValues: storeApps
                .map { ($0.appStoreID, StoreAppDisplayValue($0)) }
        )
    }

    private static func metadataByAppStoreID(
        storefront: String,
        appStoreIDSet: Set<Int64>,
        includesScreenshots: Bool,
        in modelContext: ModelContext,
        checkCancellation: () throws -> Void
    ) throws -> [Int64: AppStorefrontMetadataDisplayValue] {
        let targetStorefront = normalized(storefront)
        let descriptor = FetchDescriptor<AppStorefrontMetadata>(
            predicate: #Predicate { metadata in
                metadata.storefront == targetStorefront && appStoreIDSet.contains(metadata.appStoreID)
            },
            sortBy: [SortDescriptor(\.appStoreID, order: .forward)]
        )
        let metadataItems = try modelContext.fetch(descriptor)
        try checkCancellation()
        let listings = includesScreenshots
            ? try StorefrontListingStore.listings(of: metadataItems, in: modelContext)
            : [:]
        try checkCancellation()
        return Dictionary(
            uniqueKeysWithValues: metadataItems
                .map { metadata in
                    (
                        metadata.appStoreID,
                        AppStorefrontMetadataDisplayValue(
                            metadata,
                            screenshots: listings[metadata.identityKey]?.screenshots ?? []
                        )
                    )
                }
        )
    }

    private static func latestRatingsByID(
        storefront: String,
        appStoreIDs: [Int64],
        in modelContext: ModelContext,
        checkCancellation: () throws -> Void
    ) throws -> [Int64: RatingLatestDisplayValue] {
        let targetStorefront = storefront
        let descriptor = FetchDescriptor<LatestAppRating>(
            predicate: #Predicate { latest in
                latest.storefront == targetStorefront && appStoreIDs.contains(latest.appStoreID)
            },
            sortBy: [SortDescriptor(\.appStoreID, order: .forward)]
        )
        let ratings = try modelContext.fetch(descriptor)
        try checkCancellation()
        return Dictionary(
            uniqueKeysWithValues: ratings
                .map { ($0.appStoreID, RatingLatestDisplayValue($0)) }
        )
    }

    static func ratingSnapshotsByID(
        storefront: String,
        appStoreIDs: [Int64],
        in modelContext: ModelContext,
        checkCancellation: () throws -> Void = { try Task.checkCancellation() }
    ) throws -> [Int64: [RatingSnapshotDisplayValue]] {
        let targetStorefront = storefront
        var snapshotsByID: [Int64: [RatingSnapshotDisplayValue]] = [:]
        let uniqueAppStoreIDs = Array(Set(appStoreIDs)).sorted()
        snapshotsByID.reserveCapacity(uniqueAppStoreIDs.count)

        guard !uniqueAppStoreIDs.isEmpty else { return [:] }
        let snapshots = try RatingHistoryStore.recent(
            appStoreIDs: uniqueAppStoreIDs, storefronts: [targetStorefront], limitPerApp: ratingSnapshotLimit,
            order: .ratingDate, requiresRatingCount: true, in: modelContext
        ).sorted {
            if $0.appStoreID != $1.appStoreID { return $0.appStoreID < $1.appStoreID }
            if $0.ratingDate != $1.ratingDate { return $0.ratingDate > $1.ratingDate }
            return $0.observedAt > $1.observedAt
        }
        for (index, snapshot) in snapshots.enumerated() {
            if snapshotsByID[snapshot.appStoreID, default: []].count < ratingSnapshotLimit {
                snapshotsByID[snapshot.appStoreID, default: []].append(
                    RatingSnapshotDisplayValue(snapshot)
                )
            }
            if index.isMultiple(of: 256) {
                try checkCancellation()
            }
        }
        for appStoreID in snapshotsByID.keys {
            snapshotsByID[appStoreID]?.reverse()
        }

        return snapshotsByID
    }

    private static func normalized(_ storefrontCode: String) -> String {
        storefrontCode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
