import Foundation
import SwiftData

enum AppDetailManualRefreshScope: Equatable, Sendable {
    case focused
    case allStorefronts
    /// Every tracked app, each like `focused`.
    case allApps

    var trigger: String {
        switch self {
        case .focused:
            return "manual"
        case .allStorefronts:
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
        selectedStorefrontFilter: StorefrontFilter,
        trackedStorefronts: [String],
        defaultStorefront: String?,
        bundledStorefronts: [String]
    ) -> AppDetailRefreshStorefrontSelection {
        switch scope {
        case .focused, .allApps:
            switch selectedStorefrontFilter {
            case .all:
                return .all(codes: DailyRefreshStorefrontScope.codes(
                    trackedStorefronts: trackedStorefronts,
                    defaultStorefront: defaultStorefront,
                    fallback: bundledStorefronts
                ))
            case .storefront(let code, _):
                guard let code = normalized(code) else {
                    return .all(codes: DailyRefreshStorefrontScope.codes(
                        trackedStorefronts: trackedStorefronts,
                        defaultStorefront: defaultStorefront,
                        fallback: bundledStorefronts
                    ))
                }
                return .storefront(code: code)
            }
        case .allStorefronts:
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

    /// The app on screen comes first. The device only limits the keywords, not
    /// the countries whose ratings are refreshed.
    static func load(
        scope: AppDetailManualRefreshScope,
        appStoreID: Int64,
        storefront: StorefrontFilter,
        platform: PlatformFilter,
        in modelContext: ModelContext
    ) throws -> [AppDetailManualRefreshPlan] {
        let includesAllApps = scope == .allApps
        let apps = try modelContext.fetch(FetchDescriptor<TrackedApp>(
            predicate: #Predicate { includesAllApps || $0.appStoreID == appStoreID }
        ))
        return try sorted(apps, first: appStoreID).map { app in
            let tracks = try fetchTracks(appStoreID: app.appStoreID, in: modelContext)
            let storefronts = AppDetailManualRefreshScopeResolver.selection(
                scope: scope,
                selectedStorefrontFilter: storefront,
                trackedStorefronts: tracks.map(\.storefront),
                defaultStorefront: app.storeApp.defaultStorefront,
                bundledStorefronts: StorefrontCatalog.definitions.map(\.code)
            )
            return AppDetailManualRefreshPlan(
                app: AppDetailRefreshAppSnapshot(app),
                storefrontSelection: storefronts,
                trackIdentityKeys: AppDetailManualRefreshScopeResolver.identityKeys(
                    for: tracks.filter { platform.matches($0.platform) }.map {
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
