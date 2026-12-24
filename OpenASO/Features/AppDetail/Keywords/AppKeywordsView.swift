import SwiftUI

/// The keyword page. One instance shows every app and only takes over their
/// values, because building the chart and the table anew takes much longer.
struct AppKeywordsView: View {
    @Environment(AppServices.self) private var services
    @Environment(\.isCovered) private var isCovered
    @CodableAppStorage("keywordRankingChartSelectionByApp", defaultValue: [:], store: .openASOShared)
    private var chartPlaces: [String: [String]]
    /// Nil until a person showed or hid the chart.
    @AppStorage("showsKeywordRankingChart", store: .openASOShared) private var chosenShowsChart: Bool?

    let app: AppDetailRefreshAppSnapshot
    let workspace: KeywordWorkspaceModel
    let table: KeywordTableState
    let storefront: StorefrontFilter
    let searchText: String
    let state: KeywordWorkspaceState
    /// Shows the chart as long as nobody decided about it.
    var hasRoomForChart = true

    @State private var windowID = UUID()

    private var chartSelectionKey: String {
        "\(workspace.appStoreID)::\(storefront.id)"
    }

    var body: some View {
        let showsChart = chosenShowsChart ?? hasRoomForChart
        let page = workspace.page(for: KeywordWorkspaceOptions(
            storefront: storefront,
            searchText: searchText,
            state: state,
            chartSelection: chartPlaces[chartSelectionKey].map(KeywordChartSelection.init),
            showsChart: showsChart,
            sortOrder: table.sortOrder
        ))
        let content = KeywordPageContent(
            appKeywordCount: workspace.rows?.count,
            loadError: workspace.loadError,
            keywordCount: page.keywordCount,
            matchCount: page.rows.count
        )

        VStack(spacing: 0) {
            if content != .noKeywords {
                KeywordFilterBar(countryCounts: workspace.countryCounts, page: page)
                Divider()
            }

            VStack(spacing: 0) {
                if page.lastCheckedAt != nil {
                    KeywordWorkspaceHeader(
                        page: page, period: state.period,
                        showsChart: Binding { showsChart } set: { chosenShowsChart = $0 }
                    )
                } else if page.keywordCount > 0 {
                    KeywordFirstCheckRow(workspace: workspace, country: storefront)
                }

                KeywordFilterTagsRow(matchCount: page.rows.count, keywordCount: page.keywordCount)
            }
            .overlay(alignment: .bottom) {
                if page.keywordCount > 0 { Divider() }
            }

            ZStack {
                KeywordTableView(
                    app: app, workspace: workspace, page: page, table: table, period: state.period
                ) { chartSelection in
                    chartPlaces[chartSelectionKey] = chartSelection.places.map(\.value)
                }
                .environment(\.isCovered, isCovered || content != .table)
                .accessibilityHidden(content != .table)

                if content != .table {
                    // It covers the table, which stays for the next app.
                    KeywordPagePlaceholder(
                        content: content, app: app, country: storefront, keywordCount: page.keywordCount
                    ) {
                        services.keywordWorkspaces.show(workspace.appStoreID, in: windowID)
                    }
                }
            }
            .keywordFileDrop()
        }
        .background(.background)
        .onChange(of: workspace.appStoreID, initial: true) {
            services.keywordWorkspaces.show(workspace.appStoreID, in: windowID)
        }
        .onDisappear {
            services.keywordWorkspaces.close(windowID)
        }
    }
}

#Preview("Keyword Workspace") {
    KeywordTablePreview()
}
