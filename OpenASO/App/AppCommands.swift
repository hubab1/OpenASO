import SwiftUI

/// The commands of the app in the menu bar. Their titles are the ones of the buttons in the window.
struct AppCommands: Commands {
    var body: some Commands {
        CommandGroup(after: .newItem) {
            Divider()
            FileCommands()
        }
        CommandGroup(after: .textEditing) {
            FindCommand()
        }
        SidebarCommands()
        CommandGroup(before: .sidebar) {
            ViewCommands()
            Divider()
        }
        CommandMenu("Refresh") {
            RefreshCommands()
        }
        CommandGroup(before: .windowList) {
            WindowCommands()
            Divider()
        }
        CommandGroup(replacing: .help) {
            HelpCommands()
        }
    }
}

private struct FileCommands: View {
    @FocusedValue(\.mainWindow) private var window
    @FocusedValue(\.openApp) private var shownApp

    private var openApp: OpenAppContext? { window == nil ? nil : shownApp }

    var body: some View {
        Button("Add App…") { window?.navigation.sheetRequest = .addApp }
            .keyboardShortcut("a", modifiers: [.command, .shift])
            .disabled(window == nil)
        Button("New Folder…") { window?.navigation.sheetRequest = .newFolder }
            .keyboardShortcut("n", modifiers: [.command, .shift])
            .disabled(window?.navigation.appCount ?? 0 == 0)
        Button("Add Keywords…") { openApp?.options.isAddingKeywords = true }
            .keyboardShortcut("k")
            .disabled(openApp == nil)

        Divider()

        if let openApp, let services = window?.services, openApp.options.workspaceView == .ratings {
            Button("Export Ratings by Country…") { openApp.export(.ratings, services: services) }
            Button("Export Rating History…") { openApp.export(.ratingHistory, services: services) }
            Button("Export Reviews…") { openApp.export(.reviews, services: services) }
        } else {
            Button("Import Keywords…") { openApp?.transfer.isChoosingFile = true }
                .disabled(openApp?.transfer.isImporting ?? true)
            Button("Export Keywords…") { export(.keywords) }
                .disabled(openApp == nil)
            Button("Export Ranking History…") { export(.rankingHistory) }
                .disabled(openApp == nil)
        }
    }

    private func export(_ file: AppDetailTransfer.File) {
        guard let openApp, let window else { return }
        openApp.export(file, services: window.services)
    }
}

private extension OpenAppContext {
    @MainActor
    func export(_ file: AppDetailTransfer.File, services: AppServices) {
        transfer.export(file, of: app, options: options, services: services)
    }
}

private struct FindCommand: View {
    @FocusedValue(\.mainWindow) private var window
    @FocusedValue(\.findAction) private var find

    var body: some View {
        Button("Find") { find?.perform() }
            .keyboardShortcut("f")
            .disabled(window == nil || find == nil)
    }
}

private struct ViewCommands: View {
    @FocusedValue(\.mainWindow) private var window
    @FocusedValue(\.openApp) private var shownApp

    private var openApp: OpenAppContext? { window == nil ? nil : shownApp }

    var body: some View {
        Toggle("Keywords", isOn: isShown(.keywords))
            .keyboardShortcut("1")
            .disabled(window?.navigation.selectedApp == nil)
        Toggle("Ratings", isOn: isShown(.ratings))
            .keyboardShortcut("2")
            .disabled(window?.navigation.selectedApp == nil)
        Toggle("All Apps", isOn: Binding {
            window?.navigation.page == .allApps
        } set: { _ in
            window?.navigation.open(.allApps)
        })
        .keyboardShortcut("0")
        .disabled(window?.services.keywordWorkspaces.hasSeveralAppsWithKeywords != true)
    }

    /// The tick marks the page on screen. Choosing it again keeps it.
    private func isShown(_ workspaceView: AppDetailWorkspaceView) -> Binding<Bool> {
        Binding {
            window?.navigation.page == .app && openApp?.options.workspaceView == workspaceView
        } set: { _ in
            window?.navigation.open(workspaceView)
        }
    }
}

private struct RefreshCommands: View {
    @FocusedValue(\.mainWindow) private var window
    @FocusedValue(\.openApp) private var shownApp
    @FocusedValue(\.pageRefresh) private var shownPage

    private var openApp: OpenAppContext? { window == nil ? nil : shownApp }
    private var page: PageRefreshAction? { window == nil ? nil : shownPage }

    var body: some View {
        let isRefreshing = window?.refresh.isRefreshing == true

        Button(title, action: refreshPage)
            .keyboardShortcut("r")
            .disabled(!canRefreshPage)
        Button("Refresh All Apps", action: refreshAllApps)
            .keyboardShortcut("r", modifiers: [.command, .shift])
            .disabled(isRefreshing || window?.navigation.appCount ?? 0 == 0)

        Divider()

        Button("Stop") {
            if let stopPage { stopPage() } else { stopCards() }
        }
        .keyboardShortcut(".")
        .disabled(stopPage == nil && !canStop)
    }

    private var title: String {
        openApp.map { "Refresh \($0.app.name)" } ?? "Refresh"
    }

    private var stopPage: (@MainActor () -> Void)? {
        page.flatMap { $0.isRunning ? $0.stop : nil }
    }

    /// Whether a card in the sidebar has something to stop.
    private var canStop: Bool {
        guard let window else { return false }
        let services = window.services
        let downloads = services.screenshotDownloadProgressStore
        return services.refreshProgressStore.hasJobs && !window.refresh.isStopping
            || [.preparing, .refreshing].contains(services.appMetadataRefreshProgressStore.status)
            || downloads.isDownloading && !downloads.isStopping
    }

    private func stopCards() {
        guard let window else { return }
        window.refresh.stop()
        window.services.appMetadataRefreshProgressStore.cancel()
        window.services.screenshotDownloadProgressStore.stop()
    }

    private var canRefreshPage: Bool {
        if let page { return !page.isRunning }
        guard let window, !window.refresh.isRefreshing else { return false }
        return openApp != nil || window.navigation.page == .allApps
    }

    private func refreshPage() {
        if let page {
            page.start()
        } else if let window, let openApp {
            window.refresh.start(
                .app, appStoreID: openApp.app.appStoreID, workspace: openApp.options.workspaceView,
                services: window.services
            )
        } else {
            refreshAllApps()
        }
    }

    private func refreshAllApps() {
        guard let window else { return }
        window.refresh.refreshAllApps(first: window.navigation.selectedApp, services: window.services)
    }
}

private struct WindowCommands: View {
    @FocusedValue(\.mainWindow) private var window

    var body: some View {
        Group {
            Button("Keyword Research") { window?.navigation.open(.keywordResearch) }
            Button("Apple Ads") { window?.navigation.open(.appleAds) }
            Button("MCP Server") { window?.navigation.sheetRequest = .mcpServer }
        }
        .disabled(window == nil)
    }
}

private struct HelpCommands: View {
    var body: some View {
        Link("OpenASO Help", destination: URL(string: "https://openaso.thirdtechapps.com/docs")!)
            .keyboardShortcut("?")
        Link("What’s New", destination: URL(string: "https://github.com/hubab1/OpenASO/releases")!)
        Link("Report a Problem…", destination: URL(string: "https://github.com/hubab1/OpenASO/issues")!)
    }
}
