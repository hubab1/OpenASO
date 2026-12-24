import Foundation
import SwiftData

struct DailyRefreshPlanConfiguration: Equatable, Sendable {
    let fallbackStorefrontCodes: [String]
    let refreshRatingsAndReviews: Bool
    let popularityContextAppStoreID: Int64?
    let appleAdsWebSession: AppleAdsWebSession?
    let appStoreConnectCredentials: AppStoreConnectCredentials
    /// False without a connection to Apple Ads. Then popularity is left out, which is no failure.
    var refreshPopularity = true
    /// Research projects with "Refresh daily". Some of them may be deleted already.
    var researchProjectIDs: Set<UUID> = []
}

struct HeadlessRefreshAppPlan: Sendable {
    let appStoreID: Int64
    let sidebarSortOrder: Int
    let metadataRequest: AppMetadataRefreshRequest
    let appDetailRequest: AppDetailRefreshRequest
    /// False when another try needs only ranks or ratings.
    let refreshesInformation: Bool

    init(
        appStoreID: Int64,
        sidebarSortOrder: Int = 0,
        metadataRequest: AppMetadataRefreshRequest,
        appDetailRequest: AppDetailRefreshRequest,
        refreshesInformation: Bool = true
    ) {
        precondition(metadataRequest.appStoreID == appStoreID)
        precondition(appDetailRequest.app.appStoreID == appStoreID)
        self.appStoreID = appStoreID
        self.sidebarSortOrder = sidebarSortOrder
        self.metadataRequest = metadataRequest
        self.appDetailRequest = appDetailRequest
        self.refreshesInformation = refreshesInformation
    }
}

struct HeadlessRefreshPlan: Sendable {
    let apps: [HeadlessRefreshAppPlan]
    /// Keywords of research projects. They come after the apps.
    let research: [HeadlessRefreshResearchBatch]

    var researchKeywordCount: Int { research.reduce(0) { $0 + $1.keywords.count } }

    init(apps: [HeadlessRefreshAppPlan], research: [HeadlessRefreshResearchBatch] = []) {
        self.research = research
        var seenAppStoreIDs = Set<Int64>()
        self.apps = apps
            .sorted { first, second in
                let firstTracksKeywords = !first.appDetailRequest.trackIdentityKeys.isEmpty
                let secondTracksKeywords = !second.appDetailRequest.trackIdentityKeys.isEmpty
                if firstTracksKeywords != secondTracksKeywords {
                    return firstTracksKeywords
                }
                if first.sidebarSortOrder != second.sidebarSortOrder {
                    return first.sidebarSortOrder < second.sidebarSortOrder
                }
                return first.appStoreID < second.appStoreID
            }
            .filter { seenAppStoreIDs.insert($0.appStoreID).inserted }
    }
}

enum DailyRefreshPlanLoaderError: Error, Equatable, Sendable {
    case inconsistentTrackedApp
}

final class DailyRefreshPlanLoader: Sendable {
    static let researchBatchSize = 50

    private let backgroundModelStore: BackgroundModelStore

    init(backgroundModelStore: BackgroundModelStore) {
        self.backgroundModelStore = backgroundModelStore
    }

    func load(
        configuration: DailyRefreshPlanConfiguration
    ) async throws -> HeadlessRefreshPlan {
        try Task.checkCancellation()
        return try await backgroundModelStore.read { modelContext in
            try Task.checkCancellation()
            let descriptor = FetchDescriptor<TrackedApp>(sortBy: [
                SortDescriptor(\.appStoreID, order: .forward),
            ])
            let apps = try modelContext.fetch(descriptor)
            // `keywordTracks` can miss rows from older versions.
            let tracksByApp = Dictionary(
                grouping: try modelContext.fetch(FetchDescriptor<TrackedAppKeyword>()), by: \.appStoreID
            )
            let fallbackStorefrontCodes = configuration.fallbackStorefrontCodes
            let run = AppDetailRefreshRun(
                apps: apps.map(AppDetailRefreshAppSnapshot.init),
                storefronts: try AllAppsRatingsScope.storefronts(
                    of: apps, chosen: apps.flatMap { app in
                        DailyRefreshStorefrontScope.codes(
                            trackedStorefronts: app.keywordTracks.map(\.storefront),
                            defaultStorefront: app.storeApp.defaultStorefront,
                            fallback: fallbackStorefrontCodes
                        )
                    }, in: modelContext
                )
            )
            let appPlans = try apps.map { app in
                guard app.storeApp.appStoreID == app.appStoreID else {
                    throw DailyRefreshPlanLoaderError.inconsistentTrackedApp
                }
                let storedTracks = tracksByApp[app.appStoreID] ?? []
                let storedIDs = Set(storedTracks.map(\.persistentModelID))
                let tracks = storedTracks + app.keywordTracks.filter { !storedIDs.contains($0.persistentModelID) }
                guard tracks.allSatisfy({ track in
                    guard let platform = AppPlatform(rawValue: track.platformRaw) else {
                        return false
                    }
                    let expectedQueryKey = KeywordQuery.makeQueryKey(
                        term: track.term,
                        storefront: track.storefront,
                        platform: platform
                    )
                    let expectedIdentityKey = TrackedAppKeyword.makeIdentityKey(
                        appStoreID: app.appStoreID,
                        term: track.term,
                        storefront: track.storefront,
                        platform: platform
                    )
                    return track.appStoreID == app.appStoreID
                        && track.trackedApp.persistentModelID == app.persistentModelID
                        && track.identityKey == expectedIdentityKey
                        && track.query.queryKey == expectedQueryKey
                        && track.query.platformRaw == platform.rawValue
                        && KeywordQuery.makeQueryKey(
                            term: track.query.term,
                            storefront: track.query.storefront,
                            platform: platform
                        ) == expectedQueryKey
                }) else {
                    throw DailyRefreshPlanLoaderError.inconsistentTrackedApp
                }
                let trackIdentityKeys = tracks.map { ExactText($0.identityKey) }.sorted().map(\.value)
                let storefrontCodes = DailyRefreshStorefrontScope.codes(
                    trackedStorefronts: tracks.map(\.storefront),
                    defaultStorefront: app.storeApp.defaultStorefront,
                    fallback: fallbackStorefrontCodes
                )
                let metadataStorefrontCodes = DailyRefreshStorefrontScope.metadataCodes(
                    trackedStorefronts: tracks.map(\.storefront),
                    defaultStorefront: app.storeApp.defaultStorefront,
                    fallback: fallbackStorefrontCodes
                )
                let metadataRequest = AppMetadataRefreshRequest(
                    appStoreID: app.appStoreID,
                    requestedStorefronts: metadataStorefrontCodes,
                    includesDefaultStorefront: false,
                    includesTrackedStorefronts: false
                )
                let detailRequest = AppDetailRefreshRequest(
                    app: AppDetailRefreshAppSnapshot(app),
                    workspace: .keywords,
                    storefrontSelection: .all(codes: storefrontCodes),
                    trackIdentityKeys: trackIdentityKeys,
                    trigger: "daily_refresh",
                    refreshMetrics: configuration.refreshPopularity,
                    refreshRatings: configuration.refreshRatingsAndReviews,
                    refreshReviews: configuration.refreshRatingsAndReviews,
                    recordsRatingsReviewsRefresh: false,
                    popularityContextAppStoreID: configuration.popularityContextAppStoreID,
                    appleAdsWebSession: configuration.appleAdsWebSession,
                    appStoreConnectCredentials: configuration.appStoreConnectCredentials,
                    run: run
                )
                return HeadlessRefreshAppPlan(
                    appStoreID: app.appStoreID,
                    sidebarSortOrder: app.sidebarSortOrder,
                    metadataRequest: metadataRequest,
                    appDetailRequest: detailRequest
                )
            }
            return HeadlessRefreshPlan(
                apps: appPlans,
                research: try Self.researchBatches(
                    projectIDs: configuration.researchProjectIDs,
                    checkedQueryKeys: Set(apps.flatMap(\.keywordTracks).map(\.queryKey)),
                    in: modelContext
                )
            )
        }
    }

    /// Apps and projects share the results of a keyword, so each one is checked once per run.
    private static func researchBatches(
        projectIDs: Set<UUID>,
        checkedQueryKeys: Set<String>,
        in modelContext: ModelContext
    ) throws -> [HeadlessRefreshResearchBatch] {
        guard !projectIDs.isEmpty else { return [] }
        let projects = try modelContext.fetch(FetchDescriptor<KeywordResearchProject>(
            sortBy: [SortDescriptor(\.createdAt), SortDescriptor(\.id)]
        ))
        var checkedQueryKeys = checkedQueryKeys
        return try projects.filter { projectIDs.contains($0.id) }.flatMap { project in
            let projectID = project.id
            // Apple Ads is asked for one country at a time.
            let keywords = try modelContext.fetch(FetchDescriptor<KeywordResearchKeyword>(
                predicate: #Predicate { $0.projectID == projectID },
                sortBy: [SortDescriptor(\.storefront), SortDescriptor(\.createdAt), SortDescriptor(\.id)]
            )).filter { checkedQueryKeys.insert($0.queryKey).inserted }

            return stride(from: 0, to: keywords.count, by: researchBatchSize).map { start in
                HeadlessRefreshResearchBatch(
                    project: project.generation,
                    keywords: keywords[start..<min(start + researchBatchSize, keywords.count)].map(\.generation)
                )
            }
        }
    }
}

/// The countries whose ratings a refresh of all apps looks up.
enum AllAppsRatingsScope {
    /// Every country where somebody has rated one of the apps, and the chosen
    /// ones. One lookup brings all apps, so an app more costs nothing.
    static func storefronts(
        of apps: [TrackedApp], chosen: [String], in modelContext: ModelContext
    ) throws -> [String] {
        let ids = apps.map(\.appStoreID)
        var descriptor = FetchDescriptor<LatestAppRating>(
            predicate: #Predicate { ids.contains($0.appStoreID) && ($0.ratingCount ?? 0) > 0 }
        )
        descriptor.propertiesToFetch = [\.storefront]
        let rated = try modelContext.fetch(descriptor).map(\.storefront)
        // Older versions also stored other spellings of a country, which Apple does not know.
        return Set(rated).filter { StorefrontCatalog.definitionsByCode[$0] != nil } + chosen
    }
}

enum DailyRefreshStorefrontScope {
    static func codes(
        trackedStorefronts: [String],
        defaultStorefront: String?,
        fallback: [String]
    ) -> [String] {
        let tracked = normalized(trackedStorefronts).sorted()
        guard tracked.isEmpty else { return tracked }

        if let defaultStorefront = normalized(defaultStorefront) {
            return [defaultStorefront]
        }

        let fallback = normalized(fallback).sorted()
        if fallback.contains("us") {
            return ["us"]
        }
        return fallback.first.map { [$0] } ?? []
    }

    static func metadataCodes(
        trackedStorefronts: [String],
        defaultStorefront: String?,
        fallback: [String]
    ) -> [String] {
        let tracked = normalized(trackedStorefronts).sorted()
        let canonical = normalized(defaultStorefront)
            ?? codes(
                trackedStorefronts: tracked,
                defaultStorefront: nil,
                fallback: fallback
            ).first
        var storefronts = canonical.map { [$0] } ?? []
        storefronts.append(contentsOf: tracked)
        var seen = Set<String>()
        return storefronts.filter { seen.insert($0).inserted }
    }

    private static func normalized(_ storefronts: [String]) -> [String] {
        Array(Set(storefronts.compactMap(normalized)))
    }

    private static func normalized(_ storefront: String?) -> String? {
        let value = storefront?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard let value, !value.isEmpty else { return nil }
        return value
    }
}
