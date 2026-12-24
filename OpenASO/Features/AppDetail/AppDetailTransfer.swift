import SwiftUI

/// The files a person saves from the pages of an app, or adds to them.
@Observable
@MainActor
final class AppDetailTransfer {
    enum File: String {
        case keywords
        case rankingHistory = "keyword_history"
        case ratings
        case ratingHistory = "rating_history"
        case reviews
    }

    struct Message: Identifiable {
        let id = UUID()
        let title: String
        let text: String
    }

    /// Shows the dialog in which a person picks the file to import.
    var isChoosingFile = false
    private(set) var isImporting = false
    fileprivate var isSaving = false
    fileprivate var message: Message?
    /// What to say once the file is saved.
    private var savedMessage: Message?
    fileprivate private(set) var document = CSVDocument(text: "")
    fileprivate private(set) var filename = "keywords.csv"

    // MARK: - Export

    func export(_ file: File, of app: AppDetailRefreshAppSnapshot, options: AppDetailOptions, services: AppServices) {
        let state = options.keywordState
        let (storefront, searchText) = (options.storefront, options.searchText)
        let export = KeywordCSVExport(
            appStoreID: app.appStoreID, appName: app.name, storefront: storefront, searchText: searchText, state: state
        )
        let ratingsPeriod = options.ratingsPeriod
        let appStoreConnectStatus = services.ratings.ratings(for: app.appStoreID)
            .appStoreConnectStatus(hasKey: services.appStoreConnectCredentialStore.hasCompleteCredentials)
        let reviewFilter = ReviewFilter(
            appStoreID: app.appStoreID, storefrontCode: options.storefrontCode, options: options,
            canReply: appStoreConnectStatus.mayBeOwnApp
        )
        Task {
            do {
                guard let modelStore = services.backgroundModelStore else { throw Self.unavailable }
                let csvExport = try await modelStore.read { modelContext in
                    switch file {
                    case .keywords:
                        CSVExport(csv: try export.keywords(in: modelContext))
                    case .rankingHistory:
                        CSVExport(csv: try export.rankingHistory(in: modelContext))
                    case .ratings:
                        try AppDetailRatingsCSVExporter.latest(
                            appStoreID: app.appStoreID, appName: app.name,
                            selectedStorefrontFilter: storefront, in: modelContext
                        )
                    case .ratingHistory:
                        try AppDetailRatingsCSVExporter.history(
                            appStoreID: app.appStoreID, appName: app.name,
                            storefrontCode: storefront.storefrontCode, period: ratingsPeriod, in: modelContext
                        )
                    case .reviews:
                        try ReviewsCSVExporter.csv(reviewFilter, appName: app.name, in: modelContext)
                    }
                }
                guard !csvExport.isEmpty else {
                    message = Message(
                        title: "Nothing to Export",
                        text: "There is nothing for the country, period and filters that you chose."
                    )
                    return
                }
                document = CSVDocument(text: csvExport.csv)
                savedMessage = csvExport.contents.map { Message(title: "Export Complete", text: "\($0) exported.") }
                let period = file == .ratingHistory ? ratingsPeriod : state.period
                filename = Self.filename(for: file, appName: app.name, period: period)
                isSaving = true
                services.analyticsService.capture(.csvExported(type: file.rawValue))
            } catch {
                exportFailed(error)
            }
        }
    }

    fileprivate func exportFinished() {
        message = savedMessage
    }

    fileprivate func exportFailed(_ error: Error) {
        message = Message(title: "Export Failed", text: OpenASOError.map(error).localizedDescription)
    }

    private static func filename(for file: File, appName: String, period: Period) -> String {
        func slug(_ text: String) -> String {
            text.components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { !$0.isEmpty }
                .joined(separator: "-")
                .lowercased()
        }
        let app = slug(appName)
        return switch file {
        case .keywords:
            app.isEmpty ? "keywords.csv" : "\(app)-keywords.csv"
        case .rankingHistory:
            "\(app.isEmpty ? "keywords" : app)-ranking-history-\(slug(period.title)).csv"
        case .ratings:
            app.isEmpty ? "ratings.csv" : "\(app)-ratings.csv"
        case .ratingHistory:
            "\(app.isEmpty ? "app" : app)-rating-history-\(slug(period.title)).csv"
        case .reviews:
            app.isEmpty ? "reviews.csv" : "\(app)-reviews.csv"
        }
    }

    // MARK: - Import

    fileprivate func importFile(
        _ selection: Result<[URL], Error>, into app: AppDetailRefreshAppSnapshot,
        refresh: AppDetailRefreshModel, services: AppServices
    ) {
        guard !isImporting else { return }
        isImporting = true
        Task {
            defer { isImporting = false }
            do {
                guard let url = try selection.get().first else { return }
                guard let modelStore = services.backgroundModelStore else { throw Self.unavailable }
                let csvImport = KeywordCSVImport(
                    appStoreID: app.appStoreID,
                    platform: app.defaultPlatform,
                    appCatalogService: services.appCatalogService
                )
                let rows = try await KeywordCSVImport.readRows(ofFileAt: url)
                let result = try await modelStore.write { try csvImport.add(rows, in: $0) }
                finishImport(result, into: app, refresh: refresh, services: services)
            } catch {
                services.analyticsService.capture(.csvImported(rowCount: 0, result: "failure"))
                message = Message(title: "Import Failed", text: OpenASOError.map(error).localizedDescription)
            }
        }
    }

    private func finishImport(
        _ result: KeywordCSVImport.Result, into app: AppDetailRefreshAppSnapshot,
        refresh: AppDetailRefreshModel, services: AppServices
    ) {
        let summary = result.summary
        for platform in result.createdAppPlatforms {
            services.analyticsService.capture(.trackedAppAdded(platform: platform, source: "csv_import"))
        }
        services.analyticsService.capture(.csvImported(rowCount: summary.insertedCount, result: "success"))
        refresh.refreshImportedKeywords(result.addedKeywords, first: app.appStoreID, services: services)
        message = if summary.insertedCount == 0 {
            Message(title: "Nothing Imported", text: summary.nothingImportedMessage)
        } else {
            Message(
                title: "Import Complete",
                text: "Imported \(DisplayText.count(summary.insertedCount, "keyword")) across \(DisplayText.count(summary.importedAppIDs.count, "app")). Created \(DisplayText.count(summary.createdAppCount, "app")). \(summary.skippedRowsMessage)"
            )
        }
    }

    private static var unavailable: OpenASOError {
        .providerUnavailable("The background model store is unavailable.")
    }
}

extension View {
    /// Shows the file dialogs and messages of a transfer.
    func appDetailTransfer(
        _ transfer: AppDetailTransfer, app: AppDetailRefreshAppSnapshot, refresh: AppDetailRefreshModel
    ) -> some View {
        modifier(AppDetailTransferDialogs(transfer: transfer, app: app, refresh: refresh))
    }
}

private struct AppDetailTransferDialogs: ViewModifier {
    @Environment(AppServices.self) private var services

    @Bindable var transfer: AppDetailTransfer
    let app: AppDetailRefreshAppSnapshot
    let refresh: AppDetailRefreshModel

    func body(content: Content) -> some View {
        content
            .fileExporter(
                isPresented: $transfer.isSaving,
                document: transfer.document,
                contentType: .commaSeparatedText,
                defaultFilename: transfer.filename
            ) { result in
                switch result {
                case .success: transfer.exportFinished()
                case .failure(let error): transfer.exportFailed(error)
                }
            }
            .fileImporter(
                isPresented: $transfer.isChoosingFile,
                allowedContentTypes: [.commaSeparatedText, .plainText],
                allowsMultipleSelection: false
            ) { selection in
                transfer.importFile(selection, into: app, refresh: refresh, services: services)
            }
            .alert(item: $transfer.message) { message in
                Alert(title: Text(message.title), message: Text(message.text), dismissButton: .default(Text("OK")))
            }
    }
}
