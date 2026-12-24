import SwiftData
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
        /// The file that was saved.
        var fileURL: URL?
    }

    /// Shows the dialog in which a person picks the file to import.
    var isChoosingFile = false
    /// The file that is being imported, while its sheet is open.
    fileprivate(set) var keywordImport: KeywordImportModel?
    fileprivate var choosesOtherFile = false
    fileprivate var isSaving = false
    fileprivate var message: Message?
    /// What the file holds that is about to be saved.
    private var contents: String?
    private var isPreparingFile = false
    fileprivate private(set) var document = CSVDocument(text: "")
    fileprivate private(set) var filename = "keywords.csv"
    private var openFile: ((URL) -> Void)?

    var isImporting: Bool { keywordImport != nil }

    // MARK: - Export

    func export(_ file: File, of app: AppDetailRefreshAppSnapshot, options: AppDetailOptions, services: AppServices) {
        guard !isPreparingFile else { return }
        isPreparingFile = true
        let state = options.keywordState
        let (storefront, searchText) = (options.storefront, options.searchText)
        let export = KeywordCSVExport(
            appStoreID: app.appStoreID, appName: app.name, storefront: storefront, searchText: searchText, state: state,
            rows: services.keywordWorkspaces.workspace(for: app.appStoreID).rows
        )
        let ratingsPeriod = options.ratingsPeriod
        let appStoreConnectStatus = services.ratings.ratings(for: app.appStoreID)
            .appStoreConnectStatus(hasKey: services.appStoreConnectCredentialStore.hasCompleteCredentials)
        let reviewFilter = ReviewFilter(
            appStoreID: app.appStoreID, storefrontCode: options.storefrontCode, options: options,
            canReply: appStoreConnectStatus.mayBeOwnApp
        )
        Task {
            defer { isPreparingFile = false }
            do {
                guard let modelStore = services.backgroundModelStore else { throw Self.unavailable }
                let csvExport = try await modelStore.read { modelContext in
                    switch file {
                    case .keywords:
                        try export.keywords(in: modelContext)
                    case .rankingHistory:
                        try export.rankingHistory(in: modelContext)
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
                        text: csvExport.emptyText ?? "There is nothing for the country, period and filters that you chose."
                    )
                    return
                }
                document = CSVDocument(text: csvExport.csv)
                contents = csvExport.contents
                filename = file.name(
                    appName: app.name, country: storefront.storefrontCode, device: state.selectedPlatformFilter,
                    period: file == .ratingHistory ? ratingsPeriod : state.period
                )
                isSaving = true
                services.analyticsService.capture(.csvExported(type: file.rawValue))
            } catch {
                exportFailed(error)
            }
        }
    }

    /// Says what the saved file holds.
    func exportFinished(_ url: URL) {
        document = CSVDocument(text: "")
        message = Message(
            title: "\(contents ?? "File") exported",
            text: "“\(url.lastPathComponent)” is saved in “\(url.deletingLastPathComponent().lastPathComponent)”.",
            fileURL: url
        )
    }

    fileprivate func exportFailed(_ error: any Error) {
        message = Message(title: "The File Could Not Be Saved", text: ErrorText(error).message)
    }

    // MARK: - Import

    /// Whether a file can be dropped now.
    var canImportFile: Bool { openFile != nil && !isImporting }

    /// Shows what the import of the file will do.
    func importFile(at url: URL) {
        guard canImportFile else { return }
        openFile?(url)
    }

    /// The app on screen gets the next file.
    fileprivate func follow(_ app: AppDetailRefreshAppSnapshot, services: AppServices) {
        openFile = { [weak self] url in
            self?.keywordImport = KeywordImportModel(fileURL: url, app: app, modelStore: services.backgroundModelStore)
        }
    }

    fileprivate func importFile(_ selection: Result<[URL], any Error>) {
        switch selection {
        case .success(let urls):
            if let url = urls.first { importFile(at: url) }
        case .failure(let error):
            message = Message(title: "The File Could Not Be Opened", text: ErrorText(error).message)
        }
    }

    fileprivate func showImportError(_ error: any Error) {
        message = Message(title: "The Import Could Not Be Undone", text: ErrorText(error).message)
    }

    private static var unavailable: OpenASOError {
        .providerUnavailable("The background model store is unavailable.")
    }
}

extension AppDetailTransfer.File {
    /// "granola-keywords-germany.csv". Only the name says what the page was limited to.
    func name(appName: String, country: String?, device: PlatformFilter, period: Period) -> String {
        let app = DisplayText.shortAppName(appName)
        let country = country.map { StorefrontCatalog.country($0).name }
        let device = if case .platform(let platform) = device { platform.displayName } else { String?.none }
        let parts = switch self {
        case .keywords: [app, "keywords", country, device]
        case .rankingHistory: [app, "ranking history", country, device, period.title]
        case .ratings: [app, "ratings", country]
        case .ratingHistory: [app, "rating history", country, period.title]
        case .reviews: [app, "reviews", country]
        }
        return parts.compactMap { $0?.lowercased() }
            .flatMap { $0.components(separatedBy: CharacterSet.alphanumerics.inverted) }
            .filter { !$0.isEmpty }
            .joined(separator: "-") + ".csv"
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
    @Environment(MainNavigation.self) private var navigation
    @Environment(UndoOffer.self) private var undoOffer
    @Environment(\.undoManager) private var undoManager
    @Environment(\.modelContext) private var modelContext

    @Bindable var transfer: AppDetailTransfer
    let app: AppDetailRefreshAppSnapshot
    let refresh: AppDetailRefreshModel

    func body(content: Content) -> some View {
        content
            .environment(transfer)
            .onChange(of: app.appStoreID, initial: true) { transfer.follow(app, services: services) }
            .fileExporter(
                isPresented: $transfer.isSaving,
                document: transfer.document,
                contentType: .commaSeparatedText,
                defaultFilename: transfer.filename
            ) { result in
                switch result {
                case .success(let url): transfer.exportFinished(url)
                case .failure(let error): transfer.exportFailed(error)
                }
            }
            .fileImporter(
                isPresented: $transfer.isChoosingFile,
                allowedContentTypes: KeywordFile.contentTypes,
                allowsMultipleSelection: false
            ) { selection in
                transfer.importFile(selection)
            }
            // Would also show when a file is saved.
            .fileDialogMessage(transfer.isSaving ? nil : Text(
                "The file needs a column Keyword. Columns for country, device and note are optional."
            ))
            .sheet(item: $transfer.keywordImport, onDismiss: {
                guard transfer.choosesOtherFile else { return }
                transfer.choosesOtherFile = false
                transfer.isChoosingFile = true
            }) { keywordImport in
                KeywordImportSheet(model: keywordImport) {
                    transfer.choosesOtherFile = true
                    transfer.keywordImport = nil
                } finish: { record in
                    finish(record, of: keywordImport)
                }
            }
            .alert(transfer.message?.title ?? "", isPresented: Binding {
                transfer.message != nil
            } set: {
                if !$0 { transfer.message = nil }
            }, presenting: transfer.message) { message in
                Button("OK") {}
                    .keyboardShortcut(.defaultAction)
                if let fileURL = message.fileURL {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([fileURL]) }
                }
            } message: { message in
                Text(message.text)
            }
    }

    // MARK: - After the import

    /// Checks the new keywords and offers to take them back.
    private func finish(_ record: KeywordImportRecord, of keywordImport: KeywordImportModel) {
        let openAppID = keywordImport.app.appStoreID
        for addedApp in record.apps {
            services.analyticsService.capture(.trackedAppAdded(platform: addedApp.platform, source: "csv_import"))
        }
        services.analyticsService.capture(.csvImported(rowCount: record.keywordCount, result: "success"))

        let checks = refresh.refreshImportedKeywords(record.keywords, first: openAppID, services: services)
        undoOffer.show(record.message, undoManager: undoManager) {
            checks?.cancel()
            takeBack(record, openAppID: openAppID)
        }
    }

    private func takeBack(_ record: KeywordImportRecord, openAppID: Int64) {
        guard let modelStore = services.backgroundModelStore else { return }
        Task {
            do {
                deleteApps(try await KeywordImporter(modelStore: modelStore).takeBack(record), openAppID: openAppID)
            } catch {
                transfer.showImportError(error)
            }
        }
    }

    /// The sidebar works with this context, so apps go away here.
    private func deleteApps(_ appStoreIDs: [Int64], openAppID: Int64) {
        guard !appStoreIDs.isEmpty else { return }
        func fetch(_ appStoreID: Int64) throws -> TrackedApp? {
            try modelContext.fetch(FetchDescriptor<TrackedApp>(predicate: #Predicate { $0.appStoreID == appStoreID })).first
        }
        do {
            if let selectedApp = navigation.selectedApp, appStoreIDs.contains(selectedApp.appStoreID),
               let openApp = try fetch(openAppID) {
                navigation.open(openApp)
            }
            for app in try appStoreIDs.compactMap(fetch) { modelContext.delete(app) }
            try modelContext.save()
        } catch {
            transfer.showImportError(error)
        }
    }
}
