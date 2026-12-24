import Foundation
import SwiftData

enum AppDetailManualRefreshScope: Equatable, Sendable {
    /// All keywords of the app, and ratings and reviews of their countries.
    case app
    /// The same for a single country.
    case country(String)
    /// Ratings and reviews of all countries, not only those with keywords.
    case allCountries
    /// Every tracked app, each like `app`.
    case allApps
    /// Only these keywords, by their IDs, without ratings and reviews.
    case keywords(Set<String>)

    var includesRatingsAndReviews: Bool {
        if case .keywords = self { false } else { true }
    }

    var trigger: String {
        switch self {
        case .app, .country:
            return "manual"
        case .keywords:
            return "manual_keywords"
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
        bundledStorefronts: [String]
    ) -> AppDetailRefreshStorefrontSelection {
        switch scope {
        case .app, .allApps, .keywords:
            return .all(codes: DailyRefreshStorefrontScope.codes(
                trackedStorefronts: trackedStorefronts,
                defaultStorefront: defaultStorefront,
                fallback: bundledStorefronts
            ))
        case .country(let code):
            return .storefront(code: normalized(code) ?? code)
        case .allCountries:
            return .all(codes: normalized(bundledStorefronts).sorted())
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

/// What a manual refresh covers for one app.
struct AppDetailManualRefreshPlan: Sendable {
    let app: AppDetailRefreshAppSnapshot
    let storefrontSelection: AppDetailRefreshStorefrontSelection
    let trackIdentityKeys: [String]

    /// The app on screen comes first.
    static func load(
        scope: AppDetailManualRefreshScope,
        appStoreID: Int64,
        in modelContext: ModelContext
    ) throws -> [AppDetailManualRefreshPlan] {
        let includesAllApps = scope == .allApps
        let apps = try modelContext.fetch(FetchDescriptor<TrackedApp>(
            predicate: #Predicate { includesAllApps || $0.appStoreID == appStoreID }
        ))
        return try sorted(apps, first: appStoreID).map { app in
            var tracks = try fetchTracks(appStoreID: app.appStoreID, in: modelContext)
            if case .keywords(let ids) = scope {
                tracks.removeAll { !ids.contains($0.identityKey) }
            }
            let storefronts = AppDetailManualRefreshScopeResolver.selection(
                scope: scope,
                trackedStorefronts: tracks.map(\.storefront),
                defaultStorefront: app.storeApp.defaultStorefront,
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
                )
            )
        }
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
