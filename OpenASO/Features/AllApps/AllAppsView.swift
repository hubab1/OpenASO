import SwiftUI

/// The page "All Apps": what moved in any app, without opening them one by one.
struct AllAppsView: View {
    @Environment(AppServices.self) private var services
    @Environment(MainNavigation.self) private var navigation

    let model: AllAppsModel

    @FocusState private var isSearchFocused: Bool

    private struct LoadID: Equatable {
        let readCount: Int
        let period: Period?
        let today: Date
    }

    var body: some View {
        let store = services.keywordWorkspaces
        let page = model.page

        VStack(spacing: 0) {
            AllAppsFilterBar(
                model: model, page: page, checkedAt: store.lastCheckedAt, isSearchFocused: $isSearchFocused
            )
            Divider()
            AllAppsProblemRow(loadError: model.content == nil ? nil : model.loadError, load: load)
            if let content = model.content, content.comparedCount > 0 {
                AllAppsFigures(model: model, figures: page.figures)
                Divider()
            }
            AllAppsTable(model: model, page: page, open: open)
                .overlay {
                    if page.rows.isEmpty {
                        AllAppsEmptyState(model: model, checkedAt: store.lastCheckedAt, tryAgain: load)
                    }
                }
        }
        // The window keeps its size when one of the apps opens.
        .frame(minWidth: AppDetailView.minWidth, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.background)
        .navigationTitle("All Apps")
        .navigationSubtitle(subtitle)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                AllAppsRefreshButton()
            }
        }
        .focusedSceneValue(\.findAction, FindAction { isSearchFocused = true })
        .background {
            // The periods move on when a new day begins.
            TimelineView(.everyDay) { timeline in
                Color.clear.task(id: LoadID(
                    readCount: store.readCount, period: model.options.period,
                    today: Calendar.current.startOfDay(for: timeline.date)
                )) {
                    await model.load(from: services.backgroundModelStore)
                }
            }
        }
    }

    /// Empty until the keywords were counted.
    private var subtitle: String {
        let counts = services.keywordWorkspaces.keywordCounts
        guard !counts.isEmpty else { return "" }
        return "\(DisplayText.count(counts.count, "app")), \(DisplayText.count(counts.values.reduce(0, +), "keyword"))"
    }

    private func load() {
        Task { await model.load(from: services.backgroundModelStore) }
    }

    private func open(_ row: AllAppsRow) {
        navigation.open(MainNavigation.KeywordRequest(
            appStoreID: row.app.id, keywordID: row.id, storefrontCode: row.keyword.track.storefront
        ))
    }
}

extension KeywordWorkspaceStore {
    /// The newest check in any app.
    var lastCheckedAt: Date? {
        checkSummaries?.values.compactMap(\.lastCheckedAt).max()
    }
}

/// Refreshes every app, or stops that. Both are at the same place.
struct AllAppsRefreshButton: View {
    @Environment(AppServices.self) private var services
    @Environment(MainNavigation.self) private var navigation
    @Environment(AppDetailRefreshModel.self) private var refresh

    var body: some View {
        Group {
            if refresh.isRefreshing {
                Button("Stop", systemImage: "xmark", action: refresh.stop)
                    .help("Stop Refreshing")
            } else {
                Button("Refresh All Apps", systemImage: "arrow.clockwise") {
                    refresh.refreshAllApps(first: navigation.selectedApp, services: services)
                }
                .help("Refresh All Apps")
            }
        }
        .disabled(refresh.isStopping)
    }
}

extension AppDetailRefreshModel {
    /// - Parameter app: The app that was open last. It comes first.
    func refreshAllApps(first app: TrackedApp?, services: AppServices) {
        start(.allApps, appStoreID: app?.appStoreID ?? 0, workspace: .keywords, services: services)
    }
}
