import Foundation
import Observation

/// The Owned Apps tab.
@MainActor
@Observable
final class AppleAdsOwnedAppsModel {
    /// Apple sends no more apps than this.
    static let maximumCount = 1_000

    /// Nil before the first answer. They stay when Apple doesn't answer the next time.
    private(set) var apps: [AppleAdsPromotedApp]?
    private(set) var request = AppleAdsRequest.idle
    private(set) var loadedAt: Date?
    /// The apps that match the search, in the order of the table.
    private(set) var rows: [AppleAdsPromotedApp] = []

    var selection: Set<AppleAdsPromotedApp.ID> = []
    var searchText = "" {
        didSet { updateRows() }
    }
    var sortOrder = [KeyPathComparator(\AppleAdsPromotedApp.appName, comparator: .localizedStandard)] {
        didSet { updateRows() }
    }

    /// Apps that OpenASO looks up in the App Store to add them.
    private(set) var addingIDs: Set<Int64> = []
    /// The last app that could not be added.
    private(set) var failedApp: FailedApp?

    struct FailedApp {
        let app: AppleAdsPromotedApp
        let text: ErrorText
    }

    @ObservationIgnored private var task: Task<Void, Never>?
    private let api: any AppleAdsPlatformAPI
    private let credentialStore: AppleAdsCredentialStore
    private let appResolver: any AppResolver
    private let now: () -> Date

    init(
        api: any AppleAdsPlatformAPI,
        credentialStore: AppleAdsCredentialStore,
        appResolver: any AppResolver,
        now: @escaping () -> Date = { .now }
    ) {
        self.api = api
        self.credentialStore = credentialStore
        self.appResolver = appResolver
        self.now = now
    }

    // MARK: - List

    /// "12 apps" or, after a search, "3 of 12 apps".
    var countText: String {
        let count = apps?.count ?? 0
        let allApps = count < Self.maximumCount
            ? DisplayText.count(count, "app")
            : "the first \(DisplayText.count(count, "app"))"
        if rows.count < count { return "\(rows.count.formatted()) of \(allApps)" }
        return count < Self.maximumCount ? allApps : "Showing \(allApps)"
    }

    func loadIfNeeded() {
        if apps == nil, request == .idle { load() }
    }

    func load() {
        request = .running
        task?.cancel()
        task = Task {
            do {
                let apps = try await api.searchOwnedApps(
                    named: nil, using: credentialStore.apiCredentials, limit: Self.maximumCount
                )
                guard !Task.isCancelled else { return }
                self.apps = apps
                loadedAt = now()
                request = .idle
                updateRows()
                selection.formIntersection(apps.map(\.id))
            } catch {
                guard !Task.isCancelled else { return }
                request = .failed(AppleAdsFailure(error))
            }
        }
    }

    /// Forgets everything that belongs to one ad account.
    func reset() {
        task?.cancel()
        apps = nil
        loadedAt = nil
        request = .idle
        selection = []
        failedApp = nil
        searchText = ""
    }

    private func updateRows() {
        let searchText = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        rows = (apps ?? [])
            .filter { app in
                searchText.isEmpty
                    || app.appName.localizedStandardContains(searchText)
                    || app.developerName.localizedStandardContains(searchText)
                    || String(app.adamId).hasPrefix(searchText)
            }
            .sorted(using: sortOrder)
    }

    // MARK: - Add App

    /// Looks the app up in the App Store.
    /// - Parameter save: Gets the app and the country it was found in.
    func add(_ app: AppleAdsPromotedApp, save: @escaping @MainActor (ResolvedApp, String) async throws -> Void) {
        guard addingIDs.insert(app.adamId).inserted else { return }
        failedApp = nil
        Task {
            defer { addingIDs.remove(app.adamId) }
            do {
                let countryCode = app.lookupCountryCode
                let resolvedApp = try await appResolver.resolve(
                    appStoreID: app.adamId, storefrontCode: countryCode
                )
                try await save(resolvedApp, countryCode)
            } catch {
                failedApp = FailedApp(app: app, text: Self.text(for: error, app: app))
            }
        }
    }

    func closeFailedApp() {
        failedApp = nil
    }

    private static func text(for error: any Error, app: AppleAdsPromotedApp) -> ErrorText {
        switch OpenASOError.map(error) {
        case .networkUnavailable:
            ErrorText("“\(app.appName)” wasn't added. Check your internet connection and try again.")
        case .appNotFound:
            ErrorText("“\(app.appName)” wasn't added, because it isn't in the App Store "
                + "in \(StorefrontCatalog.country(app.lookupCountryCode).name).")
        case let error:
            ErrorText("“\(app.appName)” wasn't added. Try again in a few minutes.", details: error.localizedDescription)
        }
    }
}

extension AppleAdsPromotedApp {
    /// A country whose App Store has the app: the United States if possible, as in Add App.
    var lookupCountryCode: String {
        let codes = countryOrRegionCodes.map { $0.lowercased() }
        return codes.contains("us") ? "us" : codes.first ?? "us"
    }
}
