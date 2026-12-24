import Foundation
import Observation
import SwiftData

/// What the sheet "Apps in Ranking" knows about its keyword, and what people can do with the apps in it.
@MainActor
@Observable
final class KeywordRankingSheetModel {
    let keyword: RankedKeyword
    /// Whether the open app tracks the keyword. Then it is worth saying that the app does not rank.
    let isTracked: Bool

    let checks: KeywordRankingChecksModel
    let apps: KeywordRankingAppsModel
    let list = KeywordRankingListModel()
    let prices = KeywordRankingPricingModel()
    let infoRefresh: KeywordRankingInfoRefresh
    let preview = KeywordRankingScreenshotPreview()

    /// The apps in "Prices". Ticks don't change them before that view opens again, because each change asks the App
    /// Store for more prices.
    private(set) var comparedApps: [KeywordPricingComparisonApp] = []
    /// Apps that were put into the sidebar a moment ago.
    private(set) var newlyTracked: [KeywordRankingTableRow] = []
    private(set) var trackingError: ErrorText?

    private let services: AppServices
    @ObservationIgnored private let modelContext: ModelContext
    private var listTryCount = 0
    private var priceTryCount = 0

    /// - Parameters:
    ///   - knownCheck: The check that the page behind the sheet shows.
    ///   - ownAppStoreID: The app that is marked with "This App".
    init(
        keyword: RankedKeyword, knownCheck: KeywordRankingCrawlSummary?, ownAppStoreID: Int64?, isTracked: Bool,
        services: AppServices, modelContext: ModelContext
    ) {
        self.keyword = keyword
        self.isTracked = isTracked
        self.services = services
        self.modelContext = modelContext
        checks = KeywordRankingChecksModel(knownCheck: knownCheck)
        apps = KeywordRankingAppsModel(ownAppStoreID: ownAppStoreID)
        infoRefresh = KeywordRankingInfoRefresh(
            store: services.appMetadataRefreshProgressStore, storefrontCode: keyword.storefrontCode,
            ownAppStoreID: ownAppStoreID
        )
    }

    var countryName: String {
        StorefrontCatalog.country(keyword.storefrontCode).name
    }

    /// "the United States"
    var countryInSentence: String {
        CountryNames.inSentence(keyword.storefrontCode)
    }

    /// Nothing that only the sheet shows goes on without it. Downloads do, because the sidebar shows them too.
    func close() {
        checks.stopChecking()
        preview.close()
    }

    // MARK: Checks

    func loadChecks() async {
        await checks.load(from: checkSource)
    }

    func checkAgain() {
        checks.check(with: checkSource)
    }

    private var checkSource: KeywordRankingChecksModel.Source {
        guard let store = services.backgroundModelStore else { return previewCheckSource }
        let service = KeywordRankingCheckService(store: store, coordinator: services.refreshCoordinator)
        return KeywordRankingChecksModel.Source { [keyword, apps] in
            try await service.savedChecks(of: keyword, appStoreID: apps.ownAppStoreID)
        } check: { [keyword, services] in
            try await service.check(keyword)
            services.markBackgroundModelStoreChanged()
        }
    }

    /// Previews have no store in the background, and no App Store.
    private var previewCheckSource: KeywordRankingChecksModel.Source {
        KeywordRankingChecksModel.Source { [keyword, apps, modelContext] in
            try KeywordRankingCheckService.savedChecks(
                of: keyword, appStoreID: apps.ownAppStoreID, in: modelContext
            )
        } check: {
            throw OpenASOError.networkUnavailable
        }
    }

    // MARK: Apps

    /// Screenshots are only read once a person has opened that view.
    func listRequest(showsScreenshots: Bool) -> KeywordRankingListModel.RequestID? {
        checks.shown.map { check in
            KeywordRankingListModel.RequestID(
                loadID: KeywordRankingListLoader.LoadID(
                    crawlKey: check.id, checkedAt: check.searchedAt, storefrontCode: keyword.storefrontCode,
                    includesScreenshots: showsScreenshots || list.includesScreenshots
                ),
                tryCount: listTryCount,
                infoRefreshCount: services.appMetadataRefreshProgressStore.revisionsByAppStoreID.values.reduce(0, +)
            )
        }
    }

    func loadList(_ request: KeywordRankingListModel.RequestID?) async {
        guard let request else { return }
        await list.load(request: request.loadID, using: .production(
            backgroundModelStore: services.backgroundModelStore, fallbackModelContext: modelContext
        ))
        guard !Task.isCancelled else { return }
        apps.show(list.snapshot)
        apps.show(revisions: services.appMetadataRefreshProgressStore.revisionsByAppStoreID)
    }

    /// Whether the list still has the apps of the check that was open before.
    var isLoadingOtherCheck: Bool {
        list.isLoading && list.snapshot?.crawlKey != checks.shown?.id
    }

    func loadListAgain() {
        listTryCount += 1
    }

    var priceRequest: KeywordRankingPricingModel.RequestID {
        KeywordRankingPricingModel.RequestID(
            appStoreIDs: apps.apps.map(\.appStoreID), storefrontCode: keyword.storefrontCode,
            platform: keyword.platform, retryToken: priceTryCount
        )
    }

    func loadPrices(_ request: KeywordRankingPricingModel.RequestID) async {
        await prices.load(request: request, using: services.rankedAppPricingService)
        apps.show(prices: prices.pricesByAppStoreID)
    }

    func loadPricesAgain() {
        priceTryCount += 1
    }

    func comparePrices() {
        comparedApps = apps.priceApps.map(KeywordPricingComparisonApp.init)
    }

    var comparesPricesFromToday: Bool {
        comparedApps.allSatisfy { app in
            prices.pricesByAppStoreID[app.id].map { Calendar.current.isDateInToday($0.observedAt) } ?? false
        }
    }

    // MARK: What people do with apps

    func track(_ rows: [KeywordRankingTableRow]) {
        Task {
            do {
                try await AppAdder(services: services).add(rows, of: keyword)
                apps.markTracked(rows.map(\.id))
                newlyTracked = rows
                trackingError = nil
            } catch {
                trackingError = ErrorText(error)
            }
        }
    }

    func closeTrackingMessage() {
        newlyTracked = []
        trackingError = nil
    }

    func refreshInfo(of rows: [KeywordRankingTableRow]) {
        infoRefresh.refresh(rows.map { KeywordRankingInfoRefresh.App(id: $0.id, name: $0.name) })
    }

    func loadScreenshots(of row: KeywordRankingTableRow) {
        infoRefresh.refresh([
            KeywordRankingInfoRefresh.App(id: row.id, name: row.name, includesOtherCountries: false),
        ])
    }

    // MARK: Download of screenshots

    /// Tells this list from others in the messages about a download.
    var listTitle: String { "\(keyword.term), \(countryName)" }

    var canDownloadScreenshots: Bool {
        !apps.apps.isEmpty && !services.screenshotDownloadProgressStore.isDownloading
    }

    /// Saves the screenshots of the first apps, whatever the list shows and however it is sorted.
    func downloadScreenshots(to folder: URL) {
        guard let check = checks.shown, let source = downloadSource(for: check) else { return }
        let download = KeywordRankingScreenshotDownload(
            source: source,
            export: KeywordRankingScreenshotExport(keyword: keyword, parentFolder: folder, date: .now),
            downloader: services.screenshotDownloadService
        )
        services.screenshotDownloadProgressStore.start(title: listTitle) { [weak self] report in
            let summary = await download.run(report: report)
            // It may have loaded screenshots that the list does not show yet.
            self?.loadListAgain()
            return summary
        }
    }

    private func downloadSource(for check: KeywordRankingCrawlSummary) -> KeywordRankingScreenshotDownload.Source? {
        guard let store = services.backgroundModelStore, let refreshService = services.appMetadataRefreshService
        else { return nil }
        return KeywordRankingScreenshotDownload.Source(
            keyword: keyword, checkID: check.id, store: store, catalogService: services.appCatalogService,
            refreshService: refreshService
        )
    }
}
