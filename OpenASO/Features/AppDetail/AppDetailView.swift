import SwiftUI

/// The pages of the app that is selected in the sidebar. One instance shows
/// every app, so that the choices in the toolbar stay.
struct AppDetailView: View {
    @Environment(AppServices.self) private var services
    @Environment(MainNavigation.self) private var navigation

    let trackedApp: TrackedApp

    @State private var options = AppDetailOptions()
    @State private var refresh = AppDetailRefreshModel()
    @State private var isPresentingAddKeywords = false
    @State private var didAddKeywords = false
    @State private var isImportingCSV = false
    @State private var isProcessingCSVImport = false
    @State private var isExportingCSV = false
    @State private var exportDocument = CSVDocument(text: "")
    @State private var exportDefaultFilename = "keywords.csv"
    @State private var transferAlert: TrackedKeywordTransferAlert?

    var body: some View {
        let app = AppDetailRefreshAppSnapshot(trackedApp)
        let workspace = services.keywordWorkspaces.workspace(for: app.appStoreID)

        VStack(alignment: .leading, spacing: 0) {
            AppDetailErrorMessage(refresh: refresh, workspace: workspace)
            AppDetailPages(
                app: app,
                workspace: workspace,
                ratings: services.ratings.ratings(for: app.appStoreID),
                options: options,
                refresh: refresh
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .navigationTitle("")
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                AppDetailRefreshToolbarButton(refresh: refresh, options: options) { scope in
                    refresh.start(scope, appStoreID: app.appStoreID, options: options, services: services)
                }
                AppDetailWorkspaceViewPicker(options: options)
                AppDetailStorefrontPickerButton(workspace: workspace, options: options)
            }

            ToolbarItemGroup {
                if options.workspaceView == .keywords {
                    AppDetailFilterToolbarItems(options: options)
                }
            }

            if options.workspaceView == .keywords {
                ToolbarItem(placement: .principal) {
                    AppDetailAddKeywordsToolbarButton {
                        isPresentingAddKeywords = true
                    }
                }
            }

            ToolbarItemGroup(placement: .primaryAction) {
                switch options.workspaceView {
                case .keywords:
                    AppDetailImportExportToolbarMenu(
                        exportAction: { export(.keywords, of: app) },
                        exportHistoryAction: { export(.rankingHistory, of: app) },
                        importAction: { isImportingCSV = true },
                        isImportDisabled: isProcessingCSVImport || isImportingCSV
                    )
                case .ratings:
                    AppDetailExportToolbarButton(title: "Export", help: "Export Ratings CSV") {
                        export(.ratings, of: app)
                    }
                }

                AppDetailToolbarSearchField(options: options)
            }
        }
        .sheet(isPresented: $isPresentingAddKeywords, onDismiss: {
            navigation.closeKeywordDraft(didAdd: didAddKeywords)
            didAddKeywords = false
        }) {
            AddKeywordsSheet(
                app: app,
                workspace: workspace,
                refresh: refresh,
                initialKeywords: navigation.keywordDraft?.keywords ?? [],
                initialStorefrontCode: navigation.keywordDraft?.storefrontCode ?? options.storefront.storefrontCode
            ) {
                didAddKeywords = true
            }
        }
        .onChange(of: navigation.keywordDraft, initial: true) { _, draft in
            if draft != nil {
                isPresentingAddKeywords = true
            }
        }
        .onChange(of: options.workspaceView, initial: true) { _, workspaceView in
            services.analyticsService.capture(.workspaceViewed(workspaceView))
        }
        .onChange(of: refresh.isBusy(services)) {
            refresh.addQueuedKeywords(services)
        }
        .fileExporter(
            isPresented: $isExportingCSV,
            document: exportDocument,
            contentType: .commaSeparatedText,
            defaultFilename: exportDefaultFilename
        ) { result in
            if case let .failure(error) = result {
                transferAlert = TrackedKeywordTransferAlert(title: "Export Failed", message: error.localizedDescription)
            }
        }
        .fileImporter(
            isPresented: $isImportingCSV,
            allowedContentTypes: [.commaSeparatedText, .plainText],
            allowsMultipleSelection: false
        ) { result in
            importCSV(from: result, into: app)
        }
        .alert(item: $transferAlert) { alert in
            Alert(
                title: Text(alert.title),
                message: Text(alert.message),
                dismissButton: .default(Text("OK"))
            )
        }
    }

    // MARK: - CSV export

    private enum ExportType: String {
        case keywords
        case rankingHistory = "keyword_history"
        case ratings
    }

    private func export(_ type: ExportType, of app: AppDetailRefreshAppSnapshot) {
        let state = options.keywordState
        let (storefront, searchText) = (options.storefront, options.searchText)
        let export = KeywordCSVExport(
            appStoreID: app.appStoreID, appName: app.name, storefront: storefront, searchText: searchText, state: state
        )
        Task {
            do {
                guard let modelStore = services.backgroundModelStore else {
                    throw OpenASOError.providerUnavailable("The background model store is unavailable.")
                }
                let csv = try await modelStore.read { modelContext in
                    switch type {
                    case .keywords:
                        try export.keywords(in: modelContext)
                    case .rankingHistory:
                        try export.rankingHistory(in: modelContext)
                    case .ratings:
                        try AppDetailRatingsCSVExporter.csv(
                            appStoreID: app.appStoreID,
                            appName: app.name,
                            selectedStorefrontFilter: storefront,
                            searchText: searchText,
                            in: modelContext
                        )
                    }
                }
                exportDocument = CSVDocument(text: csv)
                exportDefaultFilename = Self.filename(for: type, appName: app.name, dateRange: state.selectedDateRange)
                isExportingCSV = true
                services.analyticsService.capture(.csvExported(type: type.rawValue))
            } catch {
                transferAlert = TrackedKeywordTransferAlert(title: "Export Failed", message: error.localizedDescription)
            }
        }
    }

    private static func filename(for type: ExportType, appName: String, dateRange: TrendDateRange) -> String {
        func slug(_ text: String) -> String {
            text.components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { !$0.isEmpty }
                .joined(separator: "-")
                .lowercased()
        }
        let app = slug(appName)
        return switch type {
        case .keywords:
            app.isEmpty ? "keywords.csv" : "\(app)-keywords.csv"
        case .rankingHistory:
            "\(app.isEmpty ? "keywords" : app)-ranking-history-\(slug(dateRange.title)).csv"
        case .ratings:
            app.isEmpty ? "ratings.csv" : "\(app)-ratings.csv"
        }
    }

    // MARK: - CSV import

    private func importCSV(from selection: Result<[URL], Error>, into app: AppDetailRefreshAppSnapshot) {
        guard !isProcessingCSVImport else { return }
        isProcessingCSVImport = true
        Task {
            defer { isProcessingCSVImport = false }
            do {
                guard let url = try selection.get().first else { return }
                guard let modelStore = services.backgroundModelStore else {
                    throw OpenASOError.providerUnavailable("The background model store is unavailable.")
                }
                let csvImport = KeywordCSVImport(
                    appStoreID: app.appStoreID,
                    platform: app.defaultPlatform,
                    appCatalogService: services.appCatalogService
                )
                let rows = try await KeywordCSVImport.readRows(ofFileAt: url)
                let result = try await modelStore.write { try csvImport.add(rows, in: $0) }
                finishImport(result, into: app)
            } catch {
                services.analyticsService.capture(.csvImported(rowCount: 0, result: "failure"))
                transferAlert = TrackedKeywordTransferAlert(title: "Import Failed", message: error.localizedDescription)
            }
        }
    }

    private func finishImport(_ result: KeywordCSVImport.Result, into app: AppDetailRefreshAppSnapshot) {
        let summary = result.summary
        for platform in result.createdAppPlatforms {
            services.analyticsService.capture(.trackedAppAdded(platform: platform, source: "csv_import"))
        }
        services.analyticsService.capture(.csvImported(rowCount: summary.insertedCount, result: "success"))
        refresh.refreshImportedKeywords(result.addedKeywords, first: app.appStoreID, services: services)
        transferAlert = if summary.insertedCount == 0 {
            TrackedKeywordTransferAlert(title: "Nothing Imported", message: summary.nothingImportedMessage)
        } else {
            TrackedKeywordTransferAlert(
                title: "Import Complete",
                message: "Imported \(summary.insertedCount) keyword track\(summary.insertedCount == 1 ? "" : "s") across \(summary.importedAppIDs.count) app\(summary.importedAppIDs.count == 1 ? "" : "s"). Created \(summary.createdAppCount) app\(summary.createdAppCount == 1 ? "" : "s"). \(summary.skippedRowsMessage)"
            )
        }
    }
}

/// The last failure of a refresh, or of reading keywords that are still shown.
private struct AppDetailErrorMessage: View {
    let refresh: AppDetailRefreshModel
    let workspace: KeywordWorkspaceModel

    var body: some View {
        if let message = refresh.errorMessage ?? (workspace.rows == nil ? nil : workspace.loadError) {
            Text(message)
                .foregroundStyle(.red)
                .padding([.horizontal, .top], 24)
                .padding(.bottom, 18)
        }
    }
}

/// Both pages stay once they were open, because building one anew takes much
/// longer than updating it. The one on screen covers the other.
private struct AppDetailPages: View {
    let app: AppDetailRefreshAppSnapshot
    let workspace: KeywordWorkspaceModel
    let ratings: AppRatingsModel
    let options: AppDetailOptions
    let refresh: AppDetailRefreshModel

    @State private var hasShownRatings = false

    var body: some View {
        let showsRatings = options.workspaceView == .ratings

        ZStack {
            PausablePage(isActive: !showsRatings, content: AppKeywordsView(
                workspace: workspace,
                table: options.keywordTable(for: app.appStoreID),
                storefront: options.storefront,
                searchText: options.searchText,
                state: options.keywordState
            ))

            if showsRatings || hasShownRatings {
                PausablePage(isActive: showsRatings, content: AppRatingsView(
                    model: ratings,
                    bundleID: app.bundleID,
                    storefront: options.storefront,
                    searchText: options.searchText,
                    finishedRefreshCount: refresh.finishedCount
                ))
            }
        }
        .onChange(of: showsRatings) {
            hasShownRatings = true
        }
        .task(id: app.appStoreID) {
            // Its page then opens with numbers.
            if ratings.ratings == nil { await ratings.reload() }
        }
    }
}

/// A page that can be covered by another one. It ignores new content then.
private struct PausablePage<Content: View>: View {
    let isActive: Bool
    let content: Content

    var body: some View {
        PausableContent(isActive: isActive, content: content)
            .equatable()
            .background(.background)
            .environment(\.isCovered, !isActive)
            .allowsHitTesting(isActive)
            .accessibilityHidden(!isActive)
            .zIndex(isActive ? 1 : 0)
    }
}

private struct PausableContent<Content: View>: View, Equatable {
    let isActive: Bool
    let content: Content

    var body: some View { content }

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        !lhs.isActive && !rhs.isActive
    }
}
