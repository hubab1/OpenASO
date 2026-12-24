import Foundation

/// Saves the App Store screenshots of the first apps of a ranking list in a new folder. Pages that were not loaded
/// before are loaded first, so that an app is only said to have no screenshots when that is true.
struct KeywordRankingScreenshotDownload: Sendable {
    static let appCount = 10

    struct App: Sendable {
        let row: KeywordRankingCatalogRow
        /// Whether its App Store page has to be loaded, because the saved info is old or lacks the screenshots.
        let needsPage: Bool
    }

    struct Source: Sendable {
        /// The first apps of the list by rank, with their saved screenshots.
        let loadApps: @Sendable () async throws -> [App]
        /// Loads the App Store page of one app and saves what it says.
        let loadPage: @Sendable (_ appStoreID: Int64) async throws -> Void
    }

    let source: Source
    let export: KeywordRankingScreenshotExport
    let downloader: ScreenshotDownloadService

    func run(
        report: @escaping @Sendable (ScreenshotDownloadStep) async -> Void
    ) async -> ScreenshotDownloadSummary {
        var summary = ScreenshotDownloadSummary()
        do {
            var apps = try await source.loadApps()
            let unknownApps = apps.filter(\.needsPage)
            var failedIDs: Set<Int64> = []
            for (index, app) in unknownApps.enumerated() {
                try Task.checkCancellation()
                await report(.loadingPage(
                    appName: app.row.appName, number: index + 1, total: unknownApps.count
                ))
                do {
                    try await source.loadPage(app.row.appStoreID)
                } catch {
                    try Task.checkCancellation()
                    failedIDs.insert(app.row.appStoreID)
                    summary.error = summary.error ?? ErrorText(error)
                }
            }
            if !unknownApps.isEmpty { apps = try await source.loadApps() }

            let emptyApps = apps.map(\.row).filter(\.screenshots.isEmpty)
            summary.failedApps = emptyApps.filter { failedIDs.contains($0.appStoreID) }.map(\.appName)
            summary.appsWithoutScreenshots = emptyApps.filter { !failedIDs.contains($0.appStoreID) }.map(\.appName)
            // The saved screenshots of an app are still good when its page could not be loaded again.
            if summary.failedApps.isEmpty { summary.error = nil }

            let result = try await export.save(
                apps.map { KeywordRankingScreenshotExport.App($0.row) }, with: downloader
            ) { completed, total, _ in
                await report(.saving(completed, of: total))
            }
            summary.savedCount = result.completed.count
            summary.failedCount = result.failed.count
            summary.folder = result.completed.isEmpty ? nil : export.folder
            if let failure = result.failed.first {
                summary.error = ErrorText("Check your connection and try again", details: failure.errorDescription)
            }
            summary.wasStopped = Task.isCancelled
        } catch {
            summary.wasStopped = Task.isCancelled || error is CancellationError
            if !summary.wasStopped { summary.error = ErrorText(error) }
        }
        return summary
    }
}

extension KeywordRankingScreenshotDownload.Source {
    /// Reads the apps from the store and their missing pages from the App Store.
    init(
        keyword: RankedKeyword, checkID: String, store: BackgroundModelStore, catalogService: AppCatalogService,
        refreshService: AppMetadataRefreshService
    ) {
        let country = keyword.storefrontCode
        self.init {
            try await store.read { context in
                let list = try KeywordRankingListLoader.load(
                    crawlKey: checkID, storefrontCode: country, includesScreenshots: true, in: context
                )
                return try list.rows.prefix(KeywordRankingScreenshotDownload.appCount).map { row in
                    // A page that was read lately and shows no screenshots does not have to be read again.
                    let needsPage = try row.screenshots.isEmpty && catalogService.shouldEnrichStorefrontMetadata(
                        appStoreID: row.appStoreID, storefrontCode: country, platform: keyword.platform,
                        freshnessInterval: RankingRefreshCoordinator.metadataEnrichmentFreshnessInterval, in: context
                    )
                    return KeywordRankingScreenshotDownload.App(row: row, needsPage: needsPage)
                }
            }
        } loadPage: { appStoreID in
            let result = try await refreshService.refresh(AppMetadataRefreshRequest(
                appStoreID: appStoreID, requestedStorefronts: [country], includesDefaultStorefront: false,
                includesTrackedStorefronts: false
            ))
            for page in result.storefronts {
                // Only the web page has the screenshots of all devices.
                if case .failed(let failure) = page.appStoreWeb { throw failure.error }
            }
        }
    }
}
