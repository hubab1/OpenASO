import SwiftUI

/// The keyword page. One instance shows every app and only takes over their
/// values, because building the chart and the table anew takes much longer.
struct AppKeywordsView: View {
    @Environment(AppServices.self) private var services
    @CodableAppStorage("keywordRankingChartSelectionByApp", defaultValue: [:], store: .openASOShared)
    private var chartSelections: [String: [String]]

    let workspace: KeywordWorkspaceModel
    let table: KeywordTableState
    let storefront: StorefrontFilter
    let searchText: String
    let state: KeywordWorkspaceState

    @State private var windowID = UUID()

    private var chartSelectionKey: String {
        "\(workspace.appStoreID)::\(storefront.id)"
    }

    var body: some View {
        let page = workspace.page(for: KeywordWorkspaceOptions(
            storefront: storefront,
            searchText: searchText,
            state: state,
            chartKeys: chartSelections[chartSelectionKey].map { Set($0.map(ExactText.init)) },
            sortOrder: table.sortOrder
        ))
        let isReady = workspace.rows != nil && page.hasKeywords

        ZStack {
            VStack(spacing: 0) {
                KeywordWorkspaceHeader(
                    chart: page.chart,
                    summary: page.summary,
                    screenshotDownloadProgressStore: services.screenshotDownloadProgressStore
                )
                KeywordTableView(workspace: workspace, page: page, table: table) { keywordIDs in
                    chartSelections[chartSelectionKey] = keywordIDs.sorted().map(\.value)
                }
            }
            .frame(minHeight: 300)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .overlay {
                RoundedRectangle(cornerRadius: 4)
                    .stroke(.quaternary)
            }
            .accessibilityHidden(!isReady)

            if !isReady {
                // It covers the page, which stays for the next app.
                KeywordWorkspacePlaceholder(isLoaded: workspace.rows != nil, loadError: workspace.loadError) {
                    services.keywordWorkspaces.show(workspace.appStoreID, in: windowID)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.background)
            }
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

private struct KeywordWorkspacePlaceholder: View {
    let isLoaded: Bool
    let loadError: String?
    let retry: () -> Void

    var body: some View {
        if isLoaded {
            ContentUnavailableView(
                "No Keywords Yet",
                systemImage: "list.bullet.rectangle",
                description: Text("Add one or more keywords and choose countries to start tracking this app.")
            )
        } else if let loadError {
            ContentUnavailableView {
                Label("Keywords Unavailable", systemImage: "exclamationmark.triangle")
            } description: {
                Text(loadError)
            } actions: {
                Button("Try Again", action: retry)
            }
        } else {
            DelayedProgressView(title: "Loading keywords…")
        }
    }
}

#Preview("Keyword Workspace") {
    KeywordTablePreview()
}
