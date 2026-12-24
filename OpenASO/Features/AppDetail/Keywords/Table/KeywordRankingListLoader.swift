import Foundation
import SwiftData

enum KeywordRankingListLoader {
    static let ratingSnapshotLimit = 31

    struct LoadID: Hashable, Sendable {
        let crawlKey: String
        /// A second check on the same day replaces the first one under the same key.
        let checkedAt: Date
        let storefrontCode: String
        let includesScreenshots: Bool
    }

    struct Snapshot: Sendable {
        let crawlKey: String
        let items: [KeywordRankingListItem]
        let rows: [KeywordRankingCatalogRow]
        /// The apps of the list that are in the sidebar.
        let trackedAppStoreIDs: Set<Int64>
        let includesScreenshots: Bool
    }

    static func load(
        crawlKey: String,
        storefrontCode: String,
        includesScreenshots: Bool,
        in modelContext: ModelContext,
        checkCancellation: () throws -> Void = { try Task.checkCancellation() }
    ) throws -> Snapshot {
        try checkCancellation()
        let items = try rankingItems(
            crawlKey: crawlKey,
            in: modelContext,
            checkCancellation: checkCancellation
        )
        try checkCancellation()

        guard !items.isEmpty else {
            return Snapshot(
                crawlKey: crawlKey,
                items: [],
                rows: [],
                trackedAppStoreIDs: [],
                includesScreenshots: includesScreenshots
            )
        }

        let normalizedStorefront = normalized(storefrontCode)
        let appStoreIDs = items.map(\.appStoreID)
        let appStoreIDSet = Set(appStoreIDs)
        let countryLanguageCode = try countryLanguageCode(
            of: normalizedStorefront,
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
        let ratingChecksByID = try ratingChecksByID(
            storefront: normalizedStorefront,
            appStoreIDs: appStoreIDs,
            in: modelContext,
            checkCancellation: checkCancellation
        )
        try checkCancellation()
        let trackedAppStoreIDs = try trackedAppStoreIDs(among: appStoreIDs, in: modelContext)
        try checkCancellation()

        let ratingCalendar = RatingCalendar()
        let rows = items.map { item in
            KeywordRankingCatalogRow(
                item: item,
                storeApp: storeAppsByID[item.appStoreID],
                storefrontMetadata: storefrontMetadataByID[item.appStoreID],
                usMetadata: usMetadataByID[item.appStoreID],
                latestRating: latestRatingsByID[item.appStoreID],
                newRatings: NewRatings(
                    checks: ratingChecksByID[item.appStoreID] ?? [],
                    calendar: ratingCalendar
                ),
                countryLanguageCode: countryLanguageCode
            )
        }
        try checkCancellation()

        return Snapshot(
            crawlKey: crawlKey,
            items: items,
            rows: rows,
            trackedAppStoreIDs: trackedAppStoreIDs,
            includesScreenshots: includesScreenshots
        )
    }

    private static func rankingItems(
        crawlKey: String,
        in modelContext: ModelContext,
        checkCancellation: () throws -> Void
    ) throws -> [KeywordRankingListItem] {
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

    private static func countryLanguageCode(
        of storefront: String,
        in modelContext: ModelContext,
        checkCancellation: () throws -> Void
    ) throws -> String? {
        let targetStorefront = storefront
        let descriptor = FetchDescriptor<Storefront>(
            predicate: #Predicate { storefront in
                storefront.code == targetStorefront
            }
        )
        let storefronts = try modelContext.fetch(descriptor)
        try checkCancellation()
        return storefronts.first?.languageCode
    }

    private static func trackedAppStoreIDs(
        among appStoreIDs: [Int64],
        in modelContext: ModelContext
    ) throws -> Set<Int64> {
        let descriptor = FetchDescriptor<TrackedApp>(
            predicate: #Predicate { app in
                appStoreIDs.contains(app.appStoreID)
            }
        )
        return Set(try modelContext.fetch(descriptor).map(\.appStoreID))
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

    /// The newest rating checks of each app, the oldest of them first.
    static func ratingChecksByID(
        storefront: String,
        appStoreIDs: [Int64],
        in modelContext: ModelContext,
        checkCancellation: () throws -> Void = { try Task.checkCancellation() }
    ) throws -> [Int64: [NewRatings.Check]] {
        let targetStorefront = storefront
        var checksByID: [Int64: [NewRatings.Check]] = [:]
        let uniqueAppStoreIDs = Array(Set(appStoreIDs)).sorted()
        checksByID.reserveCapacity(uniqueAppStoreIDs.count)

        guard !uniqueAppStoreIDs.isEmpty else { return [:] }
        let records = try RatingHistoryStore.recent(
            appStoreIDs: uniqueAppStoreIDs, storefronts: [targetStorefront], limitPerApp: ratingSnapshotLimit,
            order: .ratingDate, requiresRatingCount: true, in: modelContext
        ).sorted {
            if $0.appStoreID != $1.appStoreID { return $0.appStoreID < $1.appStoreID }
            if $0.ratingDate != $1.ratingDate { return $0.ratingDate > $1.ratingDate }
            return $0.observedAt > $1.observedAt
        }
        for (index, record) in records.enumerated() {
            if let ratingCount = record.ratingCount,
               checksByID[record.appStoreID, default: []].count < ratingSnapshotLimit {
                checksByID[record.appStoreID, default: []].append(
                    NewRatings.Check(day: record.ratingDate, ratingCount: ratingCount)
                )
            }
            if index.isMultiple(of: 256) {
                try checkCancellation()
            }
        }
        for appStoreID in checksByID.keys {
            checksByID[appStoreID]?.reverse()
        }

        return checksByID
    }

    private static func normalized(_ storefrontCode: String) -> String {
        storefrontCode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
