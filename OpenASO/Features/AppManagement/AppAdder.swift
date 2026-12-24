import Foundation
import SwiftData

/// Puts apps from the App Store into the sidebar.
@MainActor
struct AppAdder {
    let services: AppServices

    /// Saves the app with the country it was found in. An app that is in the sidebar already stays as it is.
    /// - Parameters:
    ///   - device: The device for its keywords. Without one it is the Mac for a Mac app and the iPhone for others.
    ///   - source: Where somebody found the app, for the statistics.
    func add(_ app: ResolvedApp, storefrontCode: String, device: AppPlatform? = nil, source: String) async throws {
        let catalog = services.appCatalogService
        try await add([app.appStoreID], storefrontCode: storefrontCode, source: source) { _, context in
            let storeApp = try catalog.upsertStoreApp(
                from: app, storefrontCode: storefrontCode, canonicalStorefrontCode: storefrontCode, in: context
            )
            storeApp.defaultPlatform = device ?? app.defaultPlatform
            return [app.appStoreID: storeApp]
        }
    }

    /// Adds apps of a ranking list. Every ranking check saves what the App Store says about its apps.
    func add(_ rows: [KeywordRankingTableRow], of keyword: RankedKeyword) async throws {
        try await add(rows.map(\.id), storefrontCode: keyword.storefrontCode, source: "ranking") { ids, context in
            let saved = try context.fetch(FetchDescriptor<StoreApp>(predicate: #Predicate { app in
                ids.contains(app.appStoreID)
            }))
            var storeApps = Dictionary(uniqueKeysWithValues: saved.map { ($0.appStoreID, $0) })
            for row in rows where ids.contains(row.id) {
                let app = storeApps[row.id] ?? StoreApp(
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
                storeApps[row.id] = app
            }
            return storeApps
        }
    }

    /// - Parameter storeApps: Gives what is saved about the apps that are not in the sidebar yet.
    private func add(
        _ appStoreIDs: [Int64], storefrontCode: String, source: String,
        storeApps: @Sendable ([Int64], ModelContext) throws -> [Int64: StoreApp]
    ) async throws {
        guard let modelStore = services.backgroundModelStore else {
            throw OpenASOError.providerUnavailable("The background model store is unavailable.")
        }
        let newApps: [AppDetailRefreshAppSnapshot] = try await modelStore.write { context in
            let trackedApps = try context.fetch(FetchDescriptor<TrackedApp>())
            let trackedIDs = Set(trackedApps.map(\.appStoreID))
            let newIDs = appStoreIDs.filter { !trackedIDs.contains($0) }
            guard !newIDs.isEmpty else { return [] }

            let lastPosition = trackedApps.filter { $0.folder == nil }.map(\.sidebarSortOrder).max() ?? -1
            let storeApps = try storeApps(newIDs, context)
            return newIDs.compactMap { storeApps[$0] }.enumerated().map { offset, storeApp in
                let trackedApp = TrackedApp(
                    appStoreID: storeApp.appStoreID, storeApp: storeApp, sidebarSortOrder: lastPosition + 1 + offset
                )
                context.insert(trackedApp)
                return AppDetailRefreshAppSnapshot(trackedApp)
            }
        }

        for app in newApps {
            services.analyticsService.capture(.trackedAppAdded(platform: app.defaultPlatform, source: source))
        }
        services.refreshNewApps(newApps, storefrontCode: storefrontCode)
    }
}
