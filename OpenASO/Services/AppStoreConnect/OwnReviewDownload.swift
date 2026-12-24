import Foundation
import Observation
import SwiftData

/// Loads the reviews of all own apps in the sidebar as soon as App Store
/// Connect is connected, so that nobody has to refresh each app to answer them.
/// What is missing when the app is quit comes with the next refresh.
@Observable
@MainActor
final class OwnReviewDownload {
    enum State: Equatable {
        case idle
        /// Asks App Store Connect which apps belong to the key.
        case findingApps
        /// The number of the app that is loading starts with 1.
        case loading(number: Int, count: Int)
        case finished(appNames: [String])
        case noOwnApps
        case failed(ErrorText)

        var isRunning: Bool {
            switch self {
            case .findingApps, .loading: true
            case .idle, .finished, .noOwnApps, .failed: false
            }
        }
    }

    private(set) var state = State.idle
    /// The apps whose turn has not ended yet, by App Store ID.
    private(set) var waitingAppIDs: Set<Int64> = []

    @ObservationIgnored private var task: Task<Void, Never>?
    private let reviewService: AppStoreConnectReviewService
    private let credentialStore: AppStoreConnectCredentialStore
    private let refreshService: AppDetailRefreshService?
    private let modelStore: BackgroundModelStore?

    init(
        reviewService: AppStoreConnectReviewService,
        credentialStore: AppStoreConnectCredentialStore,
        refreshService: AppDetailRefreshService?,
        modelStore: BackgroundModelStore?
    ) {
        self.reviewService = reviewService
        self.credentialStore = credentialStore
        self.refreshService = refreshService
        self.modelStore = modelStore
    }

    /// Call this after App Store Connect has accepted the saved key.
    func start() {
        stop()
        let credentials = credentialStore.credentials
        guard credentials.isComplete, let refreshService, let modelStore else { return }
        state = .findingApps
        stopWhenKeyChanges(from: credentials)
        task = Task(priority: .utility) {
            do {
                try await load(with: credentials, refreshService: refreshService, modelStore: modelStore)
            } catch {
                // Whoever stopped it has set the state already.
                guard !Task.isCancelled else { return }
                state = .failed(ErrorText(error))
            }
            waitingAppIDs = []
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        waitingAppIDs = []
        state = .idle
    }

    /// Hides the result.
    func close() {
        if !state.isRunning { state = .idle }
    }

    private func load(
        with credentials: AppStoreConnectCredentials,
        refreshService: AppDetailRefreshService,
        modelStore: BackgroundModelStore
    ) async throws {
        let ownApps = try await reviewService.fetchApps(using: credentials)
        let apps = try await modelStore.read { modelContext in
            try modelContext.fetch(FetchDescriptor<TrackedApp>(sortBy: [SortDescriptor(\.sidebarSortOrder)]))
                .map(AppDetailRefreshAppSnapshot.init)
        }.compactMap { $0.ownApp(in: ownApps) }
        try Task.checkCancellation()
        guard !apps.isEmpty else {
            state = .noOwnApps
            return
        }

        waitingAppIDs = Set(apps.map(\.appStoreID))
        var failures: [OpenASOError] = []
        for (index, app) in apps.enumerated() {
            state = .loading(number: index + 1, count: apps.count)
            let result = try await refreshService.refreshCancellable(.reviews(of: app, credentials: credentials))
            try Task.checkCancellation()
            waitingAppIDs.remove(app.appStoreID)
            if let error = result.firstError { failures.append(error) }
            // The other apps would fail in the same way, some of them only after a long wait.
            if result.firstError == .networkUnavailable || result.firstError == .rateLimited { break }
        }
        if let failure = failures.first {
            state = .failed(ErrorText(failure))
        } else {
            state = .finished(appNames: apps.map(\.name))
        }
    }

    /// Without its key, or with the key of another account, it must not go on.
    private func stopWhenKeyChanges(from credentials: AppStoreConnectCredentials) {
        withObservationTracking {
            _ = credentialStore.credentials
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.state.isRunning else { return }
                if self.credentialStore.credentials == credentials {
                    self.stopWhenKeyChanges(from: credentials)
                } else {
                    self.stop()
                }
            }
        }
    }
}

private extension AppDetailRefreshAppSnapshot {
    /// Nil when the app belongs to somebody else.
    func ownApp(in ownApps: [AppStoreConnectApp]) -> AppDetailRefreshAppSnapshot? {
        let bundleID = bundleID?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let app = ownApps.first(where: { $0.id == String(appStoreID) || ($0.bundleID != nil && $0.bundleID == bundleID) })
        else { return nil }
        return AppDetailRefreshAppSnapshot(
            appStoreID: appStoreID, bundleID: app.bundleID ?? bundleID, name: name, subtitle: subtitle,
            sellerName: sellerName, defaultPlatform: defaultPlatform
        )
    }
}

private extension AppDetailRefreshRequest {
    static func reviews(
        of app: AppDetailRefreshAppSnapshot, credentials: AppStoreConnectCredentials
    ) -> AppDetailRefreshRequest {
        AppDetailRefreshRequest(
            app: app,
            workspace: .ratings,
            // App Store Connect sends the reviews of all countries at once.
            storefrontSelection: .all(codes: []),
            trackIdentityKeys: [],
            trigger: "app_store_connect_connection",
            refreshKeywords: false,
            refreshMetrics: false,
            refreshRatings: false,
            recordsRatingsReviewsRefresh: false,
            popularityContextAppStoreID: nil,
            appleAdsWebSession: nil,
            appStoreConnectCredentials: credentials
        )
    }
}
