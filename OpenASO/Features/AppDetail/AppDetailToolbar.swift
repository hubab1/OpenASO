import SwiftUI

/// The buttons at the top of the window while an app is open.
struct AppDetailToolbar: ToolbarContent {
    let app: AppDetailRefreshAppSnapshot
    let options: AppDetailOptions
    let refresh: AppDetailRefreshModel
    let transfer: AppDetailTransfer

    var body: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            AppDetailWorkspaceViewPicker(options: options)
        }

        ToolbarItem(placement: .primaryAction) {
            AppDetailRefreshButton(app: app, options: options, refresh: refresh)
        }

        AppDetailToolbarSpacer()

        ToolbarItem(placement: .primaryAction) {
            AppDetailTransferMenu(app: app, options: options, transfer: transfer)
        }

        if options.workspaceView == .keywords {
            AppDetailToolbarSpacer()

            ToolbarItem(placement: .primaryAction) {
                AppDetailAddKeywordsButton(app: app, options: options)
            }
        }
    }
}

/// Keeps two buttons apart. Before macOS 26 they always are.
private struct AppDetailToolbarSpacer: ToolbarContent {
    var body: some ToolbarContent {
        if #available(macOS 26.0, *) {
            ToolbarSpacer(.fixed, placement: .primaryAction)
        }
    }
}

private struct AppDetailWorkspaceViewPicker: View {
    @Bindable var options: AppDetailOptions

    var body: some View {
        Picker("View", selection: $options.workspaceView) {
            ForEach(AppDetailWorkspaceView.allCases) { view in
                Text(view.title).tag(view)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .help("Choose View")
    }
}

/// Refreshes the app, or stops that. Both are at the same place, as in Safari.
private struct AppDetailRefreshButton: View {
    @Environment(AppServices.self) private var services

    let app: AppDetailRefreshAppSnapshot
    let options: AppDetailOptions
    let refresh: AppDetailRefreshModel

    var body: some View {
        Menu {
            if let code = options.storefrontCode {
                Button("Refresh \(StorefrontCatalog.country(code).name) Only") { start(.country(code)) }
            }
            Button("Refresh All Countries") { start(.allCountries) }
            Button(allAppsTitle) { start(.allApps) }
        } label: {
            if refresh.isRefreshing {
                Label("Stop", systemImage: "xmark")
            } else {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
        } primaryAction: {
            if refresh.isRefreshing {
                refresh.stop()
            } else {
                start(.app)
            }
        }
        .disabled(refresh.isStopping)
        .accessibilityLabel(refresh.isRefreshing ? "Stop" : "Refresh")
        .help(refresh.isRefreshing ? "Stop Refreshing" : "Refresh \(app.name)")
    }

    private var allAppsTitle: String {
        let count = services.keywordWorkspaces.keywordCounts.count
        return count > 1 ? "Refresh All \(count.formatted()) Apps" : "Refresh All Apps"
    }

    private func start(_ scope: AppDetailManualRefreshScope) {
        refresh.start(
            scope, appStoreID: app.appStoreID, storefrontCode: options.storefrontCode,
            workspace: options.workspaceView, services: services
        )
    }
}

/// Files of the page on screen.
private struct AppDetailTransferMenu: View {
    @Environment(AppServices.self) private var services

    let app: AppDetailRefreshAppSnapshot
    let options: AppDetailOptions
    let transfer: AppDetailTransfer

    var body: some View {
        Menu {
            switch options.workspaceView {
            case .keywords:
                Button("Export Keywords…") { export(.keywords) }
                Button("Export Ranking History…") { export(.rankingHistory) }
                Divider()
                Button("Import Keywords…") { transfer.isChoosingFile = true }
                    .disabled(transfer.isImporting)
            case .ratings:
                Button("Export Ratings by Country…") { export(.ratings) }
                Button("Export Rating History…") { export(.ratingHistory) }
                Button("Export Reviews…") { export(.reviews) }
            }
        } label: {
            Label {
                Text("Import and Export")
            } icon: {
                // Before macOS 26 VoiceOver reads the name of the symbol, "Share".
                Image(systemName: "square.and.arrow.up").accessibilityLabel("Import and Export")
            }
        }
        .help(options.workspaceView == .keywords ? "Import or Export CSV Files" : "Export CSV Files")
    }

    private func export(_ file: AppDetailTransfer.File) {
        transfer.export(file, of: app, options: options, services: services)
    }
}

private struct AppDetailAddKeywordsButton: View {
    @Environment(AppServices.self) private var services

    let app: AppDetailRefreshAppSnapshot
    let options: AppDetailOptions

    var body: some View {
        let button = Button("Add Keywords", systemImage: "plus") { options.isAddingKeywords = true }
            .labelStyle(.titleAndIcon)
            .help("Add Keywords")

        // Without keywords the page has the same button in its middle.
        if services.keywordWorkspaces.keywordCounts[app.appStoreID] == 0 {
            button
        } else {
            button.toolbarMainButton()
        }
    }
}
