import Foundation
import SwiftData

/// Puts an app from the App Store into the sidebar.
@MainActor
struct AppAdder {
    let services: AppServices

    /// Saves the app with the country it was found in. An app that is in the sidebar already stays as it is.
    /// - Parameters:
    ///   - device: The device for its keywords. Without one it is the Mac for a Mac app and the iPhone for others.
    ///   - source: Where somebody found the app, for the statistics.
    func add(_ app: ResolvedApp, storefrontCode: String, device: AppPlatform? = nil, source: String) async throws {
        guard let modelStore = services.backgroundModelStore else {
            throw OpenASOError.providerUnavailable("The background model store is unavailable.")
        }
        let catalog = services.appCatalogService
        let newApp: AppDetailRefreshAppSnapshot? = try await modelStore.write { context in
            let trackedApps = try context.fetch(FetchDescriptor<TrackedApp>())
            guard !trackedApps.contains(where: { $0.appStoreID == app.appStoreID }) else { return nil }

            let storeApp = try catalog.upsertStoreApp(
                from: app, storefrontCode: storefrontCode, canonicalStorefrontCode: storefrontCode, in: context
            )
            storeApp.defaultPlatform = device ?? app.defaultPlatform
            let lastPosition = trackedApps.filter { $0.folder == nil }.map(\.sidebarSortOrder).max()
            let trackedApp = TrackedApp(
                appStoreID: app.appStoreID, storeApp: storeApp, sidebarSortOrder: lastPosition.map { $0 + 1 } ?? 0
            )
            context.insert(trackedApp)
            return AppDetailRefreshAppSnapshot(trackedApp)
        }
        guard let newApp else { return }

        services.analyticsService.capture(.trackedAppAdded(platform: newApp.defaultPlatform, source: source))
        refreshRatingsAndReviews(of: newApp)
    }

    private func refreshRatingsAndReviews(of app: AppDetailRefreshAppSnapshot) {
        guard let refreshService = services.appDetailRefreshService else { return }
        let request = AppDetailRefreshRequest(
            app: app,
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
        Task(priority: .utility) {
            _ = await refreshService.refresh(request)
        }
    }
}
