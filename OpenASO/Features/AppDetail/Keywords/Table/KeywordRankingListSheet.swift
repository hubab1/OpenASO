import AppKit
import QuickLook
import SwiftData
import SwiftUI

/// Everything about the apps that rank for a keyword: their ranks and numbers, their screenshots and their prices.
struct KeywordRankingListSheet: View {
    private let keyword: RankedKeyword
    private let knownCheck: KeywordRankingCrawlSummary?
    private let trackedAppStoreID: Int64?

    @Environment(AppServices.self) private var services
    @Environment(\.modelContext) private var modelContext
    /// Missing in previews.
    @Environment(MainNavigation.self) private var navigation: MainNavigation?

    /// For a keyword that an app tracks.
    init(row: KeywordWorkspaceRow, trackedAppStoreID: Int64) {
        keyword = RankedKeyword(
            term: row.track.term, storefrontCode: row.track.storefront, platform: row.track.platform,
            queryKey: row.track.queryKey
        )
        knownCheck = row.latestSnapshot
        self.trackedAppStoreID = trackedAppStoreID
    }

    /// For any other keyword. It shows the newest saved check, or checks the keyword when nothing is saved. The app
    /// that is open in the sidebar is marked with "This App".
    init(keyword: String, storefrontCode: String, platform: AppPlatform) {
        self.keyword = RankedKeyword(term: keyword, storefrontCode: storefrontCode, platform: platform)
        knownCheck = nil
        trackedAppStoreID = nil
    }

    var body: some View {
        KeywordRankingSheetContent(model: KeywordRankingSheetModel(
            keyword: keyword, knownCheck: knownCheck,
            ownAppStoreID: trackedAppStoreID ?? navigation?.selectedApp?.appStoreID,
            isTracked: trackedAppStoreID != nil, services: services, modelContext: modelContext
        ))
    }
}

private struct KeywordRankingSheetContent: View {
    @State private var model: KeywordRankingSheetModel
    @State private var showsPrices = false
    @AppStorage("keywordRankingListShowsScreenshots", store: .openASOShared) private var showsScreenshots = false
    @State private var idealSize = KeywordRankingSheetSize.fitting(NSApp.mainWindow?.frame.size)
    @State private var width: CGFloat = 0
    @FocusState private var isSearchFocused: Bool

    @Environment(AppServices.self) private var services
    @Environment(\.modelContext) private var modelContext
    @Environment(MainNavigation.self) private var navigation: MainNavigation?
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss

    init(model: KeywordRankingSheetModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                KeywordRankingHeader(
                    model: model, ownAppName: ownAppName, mode: mode, isSearchFocused: $isSearchFocused
                )
                KeywordRankingCheckMessages(model: model)
            }
            .padding(EdgeInsets(top: 20, leading: 20, bottom: 14, trailing: 20))

            Divider()
            list.frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()

            VStack(alignment: .leading, spacing: 10) {
                KeywordRankingActivityMessages(
                    model: model, showsPrices: showsPrices, downloads: services.screenshotDownloadProgressStore,
                    showApp: showApp
                )
                KeywordRankingFooter(
                    mode: mode.wrappedValue, model: model, comparePrices: { mode.wrappedValue = .prices },
                    download: chooseDownloadFolder
                )
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
        .frame(
            minWidth: KeywordRankingSheetSize.minimum.width, idealWidth: idealSize.width,
            minHeight: KeywordRankingSheetSize.minimum.height, idealHeight: idealSize.height
        )
        .presentationSizing(.fitted)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .task(id: services.backgroundModelStoreRevision) { await model.loadChecks() }
        .task(id: listRequest) { await model.loadList(listRequest) }
        .task(id: model.priceRequest) { await model.loadPrices(model.priceRequest) }
        .onChange(of: model.apps.apps.map(\.id)) {
            if showsPrices { model.comparePrices() }
        }
        .onDisappear(perform: model.close)
        .quickLookPreview(Bindable(model.preview).file, in: model.preview.files)
    }

    @ViewBuilder
    private var list: some View {
        if model.apps.apps.isEmpty {
            KeywordRankingEmptyState(model: model)
        } else {
            // Both views stay when the other one is open, so that they keep their place and what people chose in them.
            ZStack {
                table
                    .environment(\.isCovered, showsPrices)
                    .opacity(showsPrices ? 0 : 1)
                    .disabled(showsPrices)
                    .hiddenFromVoiceOver(showsPrices)
                if !model.comparedApps.isEmpty {
                    AppPricesView(
                        apps: model.comparedApps, storefrontCode: model.keyword.storefrontCode,
                        platform: model.keyword.platform, trackedAppStoreID: model.apps.ownAppStoreID
                    )
                    .environment(\.isCovered, !showsPrices)
                    .opacity(showsPrices ? 1 : 0)
                    .disabled(!showsPrices)
                }
                if model.isLoadingOtherCheck {
                    KeywordRankingLoadingCover()
                }
            }
        }
    }

    private var table: some View {
        KeywordRankingTable(
            keyword: model.keyword,
            source: model.checks.shown?.source,
            apps: model.apps,
            showsScreenshots: showsScreenshots,
            isWide: width >= KeywordRankingColumn.wideWidth,
            isLoadingPrices: model.prices.isLoading,
            refreshingIDs: Set(model.infoRefresh.queue.map(\.id)),
            icons: KeywordRankingIcons(
                modelContext: modelContext, catalogService: services.appCatalogService,
                iconStore: services.appIconStore
            ),
            actions: KeywordRankingAppActions(
                openInAppStore: openInAppStore,
                track: model.track,
                comparePrices: { rows in
                    model.apps.tickOnly(rows.map(\.id))
                    mode.wrappedValue = .prices
                },
                refreshInfo: model.refreshInfo,
                copyIDs: copyIDs
            ),
            performInCell: performInCell
        )
    }

    private var listRequest: KeywordRankingListModel.RequestID? {
        model.listRequest(showsScreenshots: showsScreenshots && !showsPrices)
    }

    private var mode: Binding<KeywordRankingViewMode> {
        Binding {
            showsPrices ? .prices : showsScreenshots ? .screenshots : .table
        } set: { mode in
            showsPrices = mode == .prices
            if showsPrices {
                model.comparePrices()
            } else {
                showsScreenshots = mode == .screenshots
            }
        }
    }

    private var ownAppName: String? {
        let app = navigation?.selectedApp
        return app?.appStoreID == model.apps.ownAppStoreID ? app?.name : nil
    }

    private func performInCell(_ action: KeywordRankingCellAction) {
        switch action {
        case .toggleTick(let id): model.apps.toggleTicks(of: [id])
        case .openScreenshot(let screenshot, let row):
            model.preview.open(screenshot, of: row, platform: model.keyword.platform)
        case .loadScreenshots(let row): model.loadScreenshots(of: row)
        }
    }

    private func openInAppStore(_ rows: [KeywordRankingTableRow]) {
        guard rows.count <= KeywordRankingMenu.maximumAppCount else { return }
        for row in rows {
            if let url = URL(string: "https://apps.apple.com/\(model.keyword.storefrontCode)/app/id\(row.id)") {
                openURL(url)
            }
        }
    }

    private func copyIDs(_ rows: [KeywordRankingTableRow]) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(rows.map { "\($0.id)" }.joined(separator: "\n"), forType: .string)
    }

    private func showApp(withID id: Int64) {
        dismiss()
        navigation?.openApp(withID: id)
    }

    private func chooseDownloadFolder() {
        let panel = NSOpenPanel()
        panel.message = "Choose where to save the screenshots of the first \(KeywordRankingScreenshotDownload.appCount) apps."
        panel.prompt = "Save Here"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        guard let window = NSApp.keyWindow else { return }
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let folder = panel.url else { return }
            model.downloadScreenshots(to: folder)
        }
    }
}

/// How large the sheet opens.
enum KeywordRankingSheetSize {
    static let minimum = CGSize(width: 940, height: 520)
    private static let maximum = CGSize(width: 1_400, height: 900)

    /// The list has many rows and columns, so the sheet takes most of the window behind it.
    static func fitting(_ window: CGSize?) -> CGSize {
        guard let window else { return CGSize(width: 1_240, height: 760) }
        return CGSize(
            width: min(max(window.width - 120, minimum.width), maximum.width),
            height: min(max(window.height - 100, minimum.height), maximum.height)
        )
    }
}

#Preview("Ranking Sheet") {
    let previewContainer = OpenASOPreviewContainer(seed: KeywordRankingListPreviewFixtures.seed)
    KeywordRankingListSheet(
        row: previewContainer.seedData.row,
        trackedAppStoreID: previewContainer.seedData.trackedAppStoreID
    )
    .openASOPreviewEnvironment(previewContainer, allowsIconNetworkFetches: true)
}

#Preview("Ranking Sheet - Empty") {
    let previewContainer = OpenASOPreviewContainer(seed: KeywordRankingListPreviewFixtures.seedEmptyRanking)
    KeywordRankingListSheet(
        row: previewContainer.seedData.row,
        trackedAppStoreID: previewContainer.seedData.trackedAppStoreID
    )
    .openASOPreviewEnvironment(previewContainer)
}
