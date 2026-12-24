import Foundation
import Observation

/// Refreshes the App Store info of several apps, one after the other. It goes on when the sheet closes, because the
/// sidebar shows the same refresh.
@MainActor
@Observable
final class KeywordRankingInfoRefresh {
    struct App: Equatable {
        let id: Int64
        let name: String
        /// False when a person only asked for the missing screenshots of the shown country.
        var includesOtherCountries = true
    }

    /// The first one is being refreshed, the others wait.
    private(set) var queue: [App] = []
    private(set) var result = KeywordRankingInfoRefreshResult()

    @ObservationIgnored private let store: AppMetadataRefreshProgressStore
    @ObservationIgnored private let storefrontCode: String
    /// The app that the list was opened for. The sidebar shows the refresh of other apps in its place.
    @ObservationIgnored private let ownAppStoreID: Int64?
    @ObservationIgnored private var task: Task<Void, Never>?
    /// Tells the refresh of this queue from one that another page has started.
    @ObservationIgnored private var batchID: UUID?

    init(store: AppMetadataRefreshProgressStore, storefrontCode: String, ownAppStoreID: Int64?) {
        self.store = store
        self.storefrontCode = storefrontCode
        self.ownAppStoreID = ownAppStoreID
    }

    var isRunning: Bool { !queue.isEmpty }

    /// What it does right now, or nil when a row of the list shows it already.
    var progressText: String? {
        guard let app = queue.first, queue.contains(where: \.includesOtherCountries) else { return nil }
        let total = result.finishedCount + queue.count
        return "Refreshing App Store info of \(app.name)"
            + (total > 1 ? " (\(result.finishedCount + 1) of \(total))" : "")
    }

    /// Apps that wait already are not added again.
    func refresh(_ apps: [App]) {
        let newApps = apps.filter { app in !queue.contains { $0.id == app.id } }
        guard !newApps.isEmpty else { return }
        guard !isRunning else {
            queue += newApps
            return
        }
        result = KeywordRankingInfoRefreshResult()
        queue = newApps
        task = Task { await refreshQueue() }
    }

    /// Tries the apps again that could not be refreshed.
    func tryAgain() {
        refresh(result.failed)
    }

    func stop() {
        guard isRunning else { return }
        task?.cancel()
        queue = []
        result.wasStopped = true
        if isOwnBatch { store.cancel() }
    }

    func closeResult() {
        guard !isRunning else { return }
        if isOwnBatch { store.dismiss() }
        result = KeywordRankingInfoRefreshResult()
    }

    private var isOwnBatch: Bool {
        batchID != nil && store.batch?.id == batchID
    }

    private func refreshQueue() async {
        while let app = queue.first {
            // Another page may refresh an app at the moment, and only one can be refreshed at a time.
            while store.isRunning {
                await store.waitForCurrentBatch()
                guard !Task.isCancelled else { return }
            }
            store.start(request(for: app), presentationScope: scope(of: app))
            batchID = store.batch?.id
            await store.waitForCurrentBatch()
            guard !Task.isCancelled else {
                // The person who stopped it knows already.
                if isOwnBatch { store.dismiss() }
                return
            }
            queue.removeFirst()
            finish(app)
        }
    }

    private func finish(_ app: App) {
        switch store.status {
        case .succeeded:
            result.refreshed.append(app)
            store.dismiss()
        case .cancelled:
            // Stopped in the sidebar.
            result.wasStopped = true
            queue = []
            store.dismiss()
        default:
            // The sidebar keeps showing it, for people who have closed the sheet.
            result.failed.append(app)
            result.error = result.error ?? store.batch?.error
        }
    }

    private func request(for app: App) -> AppMetadataRefreshRequest {
        AppMetadataRefreshRequest(
            appStoreID: app.id,
            requestedStorefronts: [storefrontCode],
            includesDefaultStorefront: app.includesOtherCountries,
            includesTrackedStorefronts: app.includesOtherCountries
        )
    }

    private func scope(of app: App) -> AppMetadataRefreshProgressStore.PresentationScope {
        app.id == ownAppStoreID ? .trackedApp : .competitors(ownerAppStoreID: ownAppStoreID)
    }
}

/// What a refresh of App Store info has done so far.
struct KeywordRankingInfoRefreshResult: Equatable {
    typealias App = KeywordRankingInfoRefresh.App

    var refreshed: [App] = []
    /// Also those that were only refreshed in part.
    var failed: [App] = []
    /// Why the first of them failed.
    var error: ErrorText?
    var wasStopped = false

    var finishedCount: Int { refreshed.count + failed.count }

    /// Nil when there is nothing to tell. New screenshots, for example, appear in the list by themselves.
    var message: String? {
        if !failed.isEmpty {
            let apps = failed.count > 3 ? "\(failed.count) apps" : failed.map(\.name).englishList
            return ["The App Store info of \(apps) could not be refreshed completely.", error?.message]
                .compactMap { $0 }
                .joined(separator: " ")
        }
        let refreshed = refreshed.filter(\.includesOtherCountries)
        guard let first = refreshed.first else { return nil }
        let apps = refreshed.count > 1 ? "\(refreshed.count) apps" : first.name
        return wasStopped ? "Stopped. App Store info of \(apps) refreshed." : "App Store info of \(apps) refreshed"
    }
}

private extension AppMetadataRefreshProgressStore.Batch {
    /// Why the App Store info is not complete.
    var error: ErrorText? {
        if let message { return ErrorText(message) }
        for provider in storefronts.flatMap(\.providers) {
            if case .failed(let failure) = provider.state { return ErrorText(failure.error) }
        }
        return nil
    }
}
