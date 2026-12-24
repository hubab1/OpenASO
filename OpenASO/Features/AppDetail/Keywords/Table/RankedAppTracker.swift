import Foundation
import SwiftData

/// Puts apps of a ranking list into the sidebar, the way Add App does.
@MainActor
struct RankedAppTracker {
    let services: AppServices
    let modelContext: ModelContext

    /// Apps that are in the sidebar already stay as they are.
    func track(_ rows: [KeywordRankingTableRow], of keyword: RankedKeyword) throws {
        let trackedApps = try modelContext.fetch(FetchDescriptor<TrackedApp>())
        let trackedIDs = Set(trackedApps.map(\.appStoreID))
        let newRows = rows.filter { !trackedIDs.contains($0.id) }
        guard !newRows.isEmpty else { return }

        let lastPosition = trackedApps.filter { $0.folder == nil }.map(\.sidebarSortOrder).max() ?? -1
        let newApps: [TrackedApp]
        do {
            let storeApps = try storeApps(of: newRows, in: keyword)
            newApps = zip(newRows, storeApps).enumerated().map { offset, app in
                TrackedApp(appStoreID: app.0.id, storeApp: app.1, sidebarSortOrder: lastPosition + 1 + offset)
            }
            newApps.forEach(modelContext.insert)
            try modelContext.save()
        } catch {
            // Otherwise the apps would appear later, although the sheet says that it failed.
            modelContext.rollback()
            throw error
        }
        for app in newApps {
            services.analyticsService.capture(.trackedAppAdded(platform: app.defaultPlatform, source: "ranking"))
        }
        refreshRatingsAndReviews(of: newApps)
    }

    /// Every ranking check saves what the App Store says about its apps.
    private func storeApps(of rows: [KeywordRankingTableRow], in keyword: RankedKeyword) throws -> [StoreApp] {
        let ids = rows.map(\.id)
        let saved = try modelContext.fetch(FetchDescriptor<StoreApp>(predicate: #Predicate { app in
            ids.contains(app.appStoreID)
        }))
        let savedByID = Dictionary(uniqueKeysWithValues: saved.map { ($0.appStoreID, $0) })
        return rows.map { row in
            let app = savedByID[row.id] ?? StoreApp(
                appStoreID: row.id,
                bundleID: nil,
                name: row.name,
                subtitle: nil,
                sellerName: row.sellerName,
                iconURLString: row.iconURLString,
                defaultStorefront: keyword.storefrontCode,
                defaultPlatform: keyword.platform
            )
            app.defaultPlatform = keyword.platform
            return app
        }
    }

    private func refreshRatingsAndReviews(of apps: [TrackedApp]) {
        guard let refreshService = services.appDetailRefreshService else { return }
        let requests = apps.map(refreshRequest)
        Task(priority: .utility) {
            for request in requests {
                _ = await refreshService.refresh(request)
            }
        }
    }

    private func refreshRequest(for app: TrackedApp) -> AppDetailRefreshRequest {
        AppDetailRefreshRequest(
            app: AppDetailRefreshAppSnapshot(
                appStoreID: app.appStoreID,
                bundleID: app.bundleID,
                name: app.name,
                subtitle: app.subtitle,
                sellerName: app.sellerName,
                defaultPlatform: app.defaultPlatform
            ),
            workspace: .ratings,
            storefrontSelection: .all(codes: StorefrontCatalog.definitions.map(\.code).sorted()),
            trackIdentityKeys: [],
            trigger: "after_add_app",
            refreshKeywords: false,
            refreshMetrics: false,
            refreshRatings: true,
            refreshReviews: true,
            recordsRatingsReviewsRefresh: false,
            popularityContextAppStoreID: services.settingsStore.popularityContextAppStoreID,
            appleAdsWebSession: services.appleAdsWebSessionStore.recoverSessionIfNeeded(),
            appStoreConnectCredentials: services.appStoreConnectCredentialStore.credentials
        )
    }
}
