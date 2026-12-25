import SwiftUI

struct RootView: View {
    @Environment(AppServices.self) private var services

    @State private var navigation = MainNavigation()
    @State private var columnVisibility = NavigationSplitViewVisibility.automatic
    @State private var undoOffer = UndoOffer()
    @State private var allApps = AllAppsModel()
    @State private var keywordResearchDetailModelCache =
        KeywordResearchProjectDetailModelCache()

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            RootSidebarView()
                .navigationSplitViewColumnWidth(min: 280, ideal: 320)
        } detail: {
            Group {
                switch navigation.page {
                case .app:
                    RootDetailView(selectedApp: navigation.selectedApp, appCount: navigation.appCount)
                case .allApps:
                    AllAppsView(model: allApps)
                case .keywordResearch:
                    KeywordResearchWorkspaceLauncher(
                        detailModelCache: keywordResearchDetailModelCache
                    )
                case .appleAds:
                    AppleAdsPlatformWorkspaceView()
                }
            }
            .undoBar(undoOffer)
            // Before macOS 26 a window is gray, and the lists are white.
            .background(.background)
        }
        .navigationTitle("OpenASO")
        .onChange(of: columnVisibility) { navigation.showsSidebar = columnVisibility != .detailOnly }
        .environment(navigation)
        .environment(undoOffer)
        .environment(services.appRefresh)
        .mainWindowCommands(MainWindowContext(navigation: navigation, services: services))
        .task {
            guard !Self.isRunningUnderTests else {
                return
            }
            await services.observeHeadlessRefreshes()
        }
        .task(id: services.inAppDailyRefreshConfiguration) {
            guard !Self.isRunningUnderTests else {
                return
            }
            guard !services.backgroundRefreshAgentController.isEnabled else {
                return
            }
            await services.dailyRefreshScheduler?.run()
        }
    }

    private static var isRunningUnderTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }
}

private struct RootDetailView: View {
    let selectedApp: TrackedApp?
    let appCount: Int?

    @State private var isPresentingAddApp = false

    var body: some View {
        Group {
            if let selectedApp {
                AppDetailView(trackedApp: selectedApp)
            } else if appCount == nil {
                // The apps are not read yet. Nothing is shown that would have to be replaced a moment later.
                Color.clear
            } else if appCount == 0 {
                FirstStepsView(addApp: { isPresentingAddApp = true })
            } else {
                ContentUnavailableView(
                    label: {
                        Label("Select an App", systemImage: "app.dashed")
                    },
                    description: {
                        Text("Choose an app in the sidebar, or add another one.")
                    },
                    actions: {
                        Button {
                            isPresentingAddApp = true
                        } label: {
                            Label("Add App", systemImage: "plus")
                        }
                    }
                )
            }
        }
        .sheet(isPresented: $isPresentingAddApp) {
            AddAppSheet()
        }
    }
}
