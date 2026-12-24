import Foundation
import SwiftData

enum AppDetailManualRefreshScope: Equatable, Sendable {
    /// All keywords of the app, and ratings and reviews of their countries and the one on screen.
    case app
    /// The same for a single country.
    case country(String)
    /// The same, and the ratings of all countries with the new reviews there.
    case allCountries
    /// Ratings and new reviews of these countries only, without keywords.
    case countries(Set<String>)
    /// All keywords of every tracked app. Then the ratings of all apps in each
    /// country where one of them has some, with the new reviews there.
    case allApps
    /// Only these keywords, by their IDs, without ratings and reviews.
    case keywords(Set<String>)

    /// Ratings and new reviews of every country, without keywords.
    static let ratingsOfAllCountries = countries(Set(StorefrontCatalog.definitions.map(\.code)))

    var includesRatingsAndReviews: Bool {
        if case .keywords = self { false } else { true }
    }

    var trigger: String {
        switch self {
        case .app, .country:
            return "manual"
        case .keywords:
            return "manual_keywords"
        case .countries:
            return "manual_countries"
        case .allCountries:
            return "manual_all_storefronts"
        case .allApps:
            return "manual_all"
        }
    }
}

struct AppDetailManualRefreshTrack: Equatable, Sendable {
    let identityKey: String
    let storefront: String
}

enum AppDetailManualRefreshScopeResolver {
    static func selection(
        scope: AppDetailManualRefreshScope,
        trackedStorefronts: [String],
        defaultStorefront: String?,
        shownStorefront: String? = nil,
        bundledStorefronts: [String]
    ) -> AppDetailRefreshStorefrontSelection {
        switch scope {
        case .app, .allCountries, .allApps, .keywords:
            let codes = DailyRefreshStorefrontScope.codes(
                trackedStorefronts: trackedStorefronts,
                defaultStorefront: defaultStorefront,
                fallback: bundledStorefronts
            )
            return .all(codes: Set(codes).union(shownStorefront.map { normalized([$0]) } ?? []).sorted())
        case .country(let code):
            return .storefront(code: normalized(code) ?? code)
        case .countries:
            return .all(codes: [])
        }
    }

    static func identityKeys(
        for tracks: [AppDetailManualRefreshTrack],
        storefrontSelection: AppDetailRefreshStorefrontSelection
    ) -> [String] {
        let selectedStorefronts = Set(normalized(storefrontSelection.codes))
        return tracks.compactMap { track in
            guard let storefront = normalized(track.storefront),
                  selectedStorefronts.contains(storefront)
            else {
                return nil
            }
            return track.identityKey
        }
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

/// One refresh of a manual run. It covers one app.
struct AppDetailManualRefreshPlan: Sendable {
    let app: AppDetailRefreshAppSnapshot
    let storefrontSelection: AppDetailRefreshStorefrontSelection
    let trackIdentityKeys: [String]
    let includesRatingsAndReviews: Bool
    /// Whether ratings and reviews of all apps are up to date after it.
    var isLastOfAllApps = false
    /// The countries whose ratings are looked up besides the chosen ones.
    var run: AppDetailRefreshRun?

    /// The app on screen comes first. With several apps the ranks of all of them
    /// come before the ratings, because looking up all countries takes minutes.
    static func load(
        scope: AppDetailManualRefreshScope,
        appStoreID: Int64,
        shownStorefront: String? = nil,
        in modelContext: ModelContext
    ) throws -> [AppDetailManualRefreshPlan] {
        let includesAllApps = scope == .allApps
        let fetched = try modelContext.fetch(FetchDescriptor<TrackedApp>(
            predicate: #Predicate { includesAllApps || $0.appStoreID == appStoreID }
        ))
        let apps = sorted(fetched, first: appStoreID)
        var plans = try apps.map { app in
            try plan(
                for: app, scope: scope,
                shownStorefront: app.appStoreID == appStoreID ? shownStorefront : nil, in: modelContext
            )
        }

        let snapshots = plans.map(\.app)
        switch scope {
        case .app, .country, .keywords:
            return plans
        case .allCountries:
            let run = AppDetailRefreshRun(apps: snapshots, storefronts: StorefrontCatalog.definitions.map(\.code))
            plans.indices.forEach { plans[$0].run = run }
            return plans
        case .countries(let codes):
            let run = AppDetailRefreshRun(apps: snapshots, storefronts: Array(codes))
            plans.indices.forEach { plans[$0].run = run }
            return plans
        case .allApps:
            let run = AppDetailRefreshRun(apps: snapshots, storefronts: try AllAppsRatingsScope.storefronts(
                of: apps, chosen: plans.flatMap(\.storefrontSelection.codes), in: modelContext
            ))
            let ranks = plans.filter { !$0.trackIdentityKeys.isEmpty }.map { plan in
                AppDetailManualRefreshPlan(
                    app: plan.app, storefrontSelection: plan.storefrontSelection,
                    trackIdentityKeys: plan.trackIdentityKeys, includesRatingsAndReviews: false, run: run
                )
            }
            let ratings = plans.enumerated().map { index, plan in
                AppDetailManualRefreshPlan(
                    app: plan.app, storefrontSelection: plan.storefrontSelection, trackIdentityKeys: [],
                    includesRatingsAndReviews: true, isLastOfAllApps: index == plans.count - 1, run: run
                )
            }
            return ranks + ratings
        }
    }

    /// Only what did not work for an app before.
    static func load(
        _ parts: [AppRefreshPart], ofApp appStoreID: Int64, in modelContext: ModelContext
    ) throws -> [AppDetailManualRefreshPlan] {
        try parts.flatMap { part -> [AppDetailManualRefreshPlan] in
            switch part {
            case .all:
                return try load(scope: .app, appStoreID: appStoreID, in: modelContext)
            case .keywords(let ids):
                return try load(scope: .keywords(ids), appStoreID: appStoreID, in: modelContext)
                    .filter { !$0.trackIdentityKeys.isEmpty }
            case .ratings(let countries) where countries.isEmpty:
                return try load(scope: .app, appStoreID: appStoreID, in: modelContext).map { plan in
                    AppDetailManualRefreshPlan(
                        app: plan.app, storefrontSelection: plan.storefrontSelection, trackIdentityKeys: [],
                        includesRatingsAndReviews: true
                    )
                }
            case .ratings(let countries):
                return try load(scope: .countries(countries), appStoreID: appStoreID, in: modelContext)
            case .popularity, .information:
                // They have services of their own.
                return []
            }
        }
    }

    private static func plan(
        for app: TrackedApp, scope: AppDetailManualRefreshScope, shownStorefront: String?, in modelContext: ModelContext
    ) throws -> AppDetailManualRefreshPlan {
        var tracks = try fetchTracks(appStoreID: app.appStoreID, in: modelContext)
        if case .keywords(let ids) = scope {
            tracks.removeAll { !ids.contains($0.identityKey) }
        }
        let storefronts = AppDetailManualRefreshScopeResolver.selection(
            scope: scope,
            trackedStorefronts: tracks.map(\.storefront),
            defaultStorefront: app.storeApp.defaultStorefront,
            shownStorefront: shownStorefront,
            bundledStorefronts: StorefrontCatalog.definitions.map(\.code)
        )
        return AppDetailManualRefreshPlan(
            app: AppDetailRefreshAppSnapshot(app),
            storefrontSelection: storefronts,
            trackIdentityKeys: AppDetailManualRefreshScopeResolver.identityKeys(
                for: tracks.map {
                    AppDetailManualRefreshTrack(identityKey: $0.identityKey, storefront: $0.storefront)
                },
                storefrontSelection: storefronts
            ),
            includesRatingsAndReviews: scope.includesRatingsAndReviews
        )
    }

    private static func sorted(_ apps: [TrackedApp], first appStoreID: Int64) -> [TrackedApp] {
        apps.sorted { lhs, rhs in
            if (lhs.appStoreID == appStoreID) != (rhs.appStoreID == appStoreID) {
                return lhs.appStoreID == appStoreID
            }
            if lhs.sidebarSortOrder != rhs.sidebarSortOrder {
                return lhs.sidebarSortOrder < rhs.sidebarSortOrder
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    private static func fetchTracks(
        appStoreID: Int64, in modelContext: ModelContext
    ) throws -> [TrackedAppKeyword] {
        try modelContext.fetch(FetchDescriptor(
            predicate: #Predicate { $0.appStoreID == appStoreID },
            sortBy: [
                SortDescriptor(\.term, order: .forward),
                SortDescriptor(\.storefront, order: .forward),
                SortDescriptor(\.platformRaw, order: .forward)
            ]
        ))
    }
}
