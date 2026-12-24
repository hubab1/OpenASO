import Foundation
import Testing
@testable import OpenASO

@MainActor
struct KeywordRankingInfoRefreshTests {
    private typealias App = KeywordRankingInfoRefresh.App

    private let requests = Recorder<AppMetadataRefreshRequest>()

    /// - Parameter failing: Apps whose App Store page can't be loaded.
    private func progressStore(failing: Set<Int64> = [], waits: Bool = false) -> AppMetadataRefreshProgressStore {
        AppMetadataRefreshProgressStore { [requests] request, _ in
            await requests.record(request)
            if waits { try await Task.sleep(for: .seconds(60)) }
            let failure = AppMetadataRefreshFailure(
                provider: .appStoreWeb, stage: .fetch, error: .networkUnavailable
            )
            return AppMetadataRefreshResult(
                appStoreID: request.appStoreID,
                defaultStorefront: "us",
                storefronts: request.requestedStorefronts.map { country in
                    AppMetadataRefreshStorefrontOutcome(
                        storefront: country, iTunesLookup: .succeeded,
                        appStoreWeb: failing.contains(request.appStoreID) ? .failed(failure) : .succeeded
                    )
                },
                iconInvalidated: false
            )
        }
    }

    private func refresh(_ store: AppMetadataRefreshProgressStore) -> KeywordRankingInfoRefresh {
        KeywordRankingInfoRefresh(store: store, storefrontCode: "gb", ownAppStoreID: 1)
    }

    @Test
    func appsAreRefreshedOneAfterTheOther() async throws {
        let store = progressStore()
        let refresh = refresh(store)

        refresh.refresh([App(id: 1, name: "Granola"), App(id: 2, name: "Otter")])
        #expect(refresh.progressText == "Refreshing App Store info of Granola (1 of 2)")
        // One more joins the queue, and one that waits already does not wait twice.
        refresh.refresh([App(id: 2, name: "Otter"), App(id: 3, name: "Fireflies")])
        #expect(refresh.queue.map(\.id) == [1, 2, 3])
        try await eventually { !refresh.isRunning }

        #expect(await requests.values.map(\.appStoreID) == [1, 2, 3])
        #expect(await requests.values.allSatisfy { $0.requestedStorefronts == ["gb"] && $0.includesTrackedStorefronts })
        #expect(refresh.result.message == "App Store info of 3 apps refreshed")
        // The sidebar has nothing to tell about a refresh that worked.
        #expect(store.status == .idle)
        #expect(store.revisionsByAppStoreID == [1: 1, 2: 1, 3: 1])
        refresh.closeResult()
        #expect(refresh.result.message == nil)
    }

    @Test
    func loadingScreenshotsAsksForOneCountryAndIsOnlyShownInItsRow() async throws {
        let refresh = refresh(progressStore())

        refresh.refresh([App(id: 2, name: "Otter", includesOtherCountries: false)])
        #expect(refresh.queue.map(\.id) == [2])
        #expect(refresh.progressText == nil)
        try await eventually { !refresh.isRunning }

        let request = try #require(await requests.values.first)
        #expect(request.requestedStorefronts == ["gb"])
        #expect(!request.includesTrackedStorefronts)
        #expect(!request.includesDefaultStorefront)
        #expect(refresh.result.message == nil)
    }

    @Test
    func failedAppsAreNamedAndCanBeTriedAgain() async throws {
        let store = progressStore(failing: [2])
        let refresh = refresh(store)

        refresh.refresh([App(id: 2, name: "Otter"), App(id: 3, name: "Fireflies")])
        try await eventually { !refresh.isRunning }

        let reason = ErrorText(OpenASOError.networkUnavailable)
        #expect(refresh.result.refreshed.map(\.id) == [3])
        #expect(refresh.result.error == reason)
        #expect(refresh.result.message
            == "The App Store info of Otter could not be refreshed completely. \(reason.message)")

        refresh.tryAgain()
        try await eventually { !refresh.isRunning }
        #expect(await requests.values.map(\.appStoreID) == [2, 3, 2])
        // The sidebar still shows the failure, for people who have closed the sheet, until its message is closed.
        #expect(store.status == .partial)
        refresh.closeResult()
        #expect(store.status == .idle)
    }

    @Test
    func stoppingEmptiesTheQueueAtOnce() async throws {
        let store = progressStore(waits: true)
        let refresh = refresh(store)
        refresh.refresh([App(id: 1, name: "Granola"), App(id: 2, name: "Otter")])
        try await eventually { store.isRunning }

        refresh.stop()

        #expect(!refresh.isRunning)
        #expect(refresh.result.message == nil)
        try await eventually { store.status == .idle }
        #expect(await requests.values.map(\.appStoreID).contains(2) == false)
    }

    @Test
    func stoppingInTheSidebarStopsTheWholeQueue() async throws {
        let store = progressStore(waits: true)
        let refresh = refresh(store)
        refresh.refresh([App(id: 1, name: "Granola"), App(id: 2, name: "Otter")])
        try await eventually { store.isRunning }

        store.cancel()

        try await eventually { !refresh.isRunning }
        #expect(refresh.result.wasStopped)
        #expect(await requests.values.map(\.appStoreID).contains(2) == false)
    }

    @Test
    func manyFailedAppsAreCounted() {
        let apps = (1 ... 4).map { App(id: $0, name: "App \($0)") }

        #expect(KeywordRankingInfoRefreshResult(failed: Array(apps.prefix(3))).message
            == "The App Store info of App 1, App 2 and App 3 could not be refreshed completely.")
        #expect(KeywordRankingInfoRefreshResult(failed: apps).message
            == "The App Store info of 4 apps could not be refreshed completely.")
        #expect(KeywordRankingInfoRefreshResult(refreshed: Array(apps.prefix(2)), wasStopped: true).message
            == "Stopped. App Store info of 2 apps refreshed.")
        #expect(KeywordRankingInfoRefreshResult(refreshed: [apps[0]]).message == "App Store info of App 1 refreshed")
    }
}
