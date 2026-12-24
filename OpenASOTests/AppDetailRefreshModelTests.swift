import Foundation
import SwiftData
import Testing
@testable import OpenASO

/// Refreshes and keyword additions that a person starts from the app page.
@MainActor
struct AppDetailRefreshModelTests {
    private let modelStore: BackgroundModelStore
    private let services: AppServices
    private let network = PausedNetwork()
    private let model = AppDetailRefreshModel()

    init() throws {
        modelStore = BackgroundModelStore(
            modelContainer: try ModelContainerFactory.makeModelContainer(isStoredInMemoryOnly: true)
        )
        let suiteName = "refresh.model.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        services = AppServices(
            httpClient: network,
            defaults: defaults,
            keychain: InMemoryKeychainService(),
            loadsEnvironmentCredentials: false,
            allowsIconNetworkFetches: false,
            backgroundModelStore: modelStore,
            providerRequestGateMode: .disabled
        )
    }

    @Test
    func refreshRunsUntilTheNetworkAnswersAndReportsItsError() async throws {
        try await addApps([1])
        let options = AppDetailOptions()
        #expect(!model.isBusy(services))

        model.start(.focused, appStoreID: 1, options: options, services: services)
        #expect(model.isRefreshing)
        await network.waitUntilUsed()
        #expect(model.isBusy(services))
        #expect(services.refreshProgressStore.isRefreshRunning)

        await network.resume()
        try await eventually { !model.isRefreshing }
        #expect(model.errorMessage != nil)
        #expect(!services.refreshProgressStore.isRefreshRunning)
        // Once for the app on screen and once at the end.
        #expect(model.finishedCount == 2)
    }

    @Test
    func aStoppedRefreshReportsNoError() async throws {
        try await addApps([1])
        model.start(.allApps, appStoreID: 1, options: .init(), services: services)
        await network.waitUntilUsed()
        model.stop()
        #expect(model.isStopping)
        await network.resume()
        try await eventually { !model.isRefreshing }
        #expect(!model.isStopping)
        #expect(model.errorMessage == nil)
        try await eventually { !model.isBusy(services) }
    }

    @Test
    func addingKeywordsReturnsBeforeTheirRanksAreKnown() async throws {
        try await addApps([1])
        let request = try await makeRequest(["budget", "savings"], ["us", "de"], app: 1)
        #expect(try await model.add(request, services: services))
        #expect(try await terms(ofApp: 1) == ["budget de", "budget us", "savings de", "savings us"])
        #expect(services.keywordWorkspaces.workspace(for: 1).rows?.count == 4)

        #expect(try await !model.add(request, services: services))
        await network.resume()
    }

    /// The person can open another app before the keywords are added.
    @Test
    func queuedKeywordsGoToTheAppTheyWereEnteredFor() async throws {
        try await addApps([1, 2])
        let refreshID = services.refreshProgressStore.beginRefresh(services.refreshRequest(
            for: try await app(2), workspace: .keywords, storefronts: .all(codes: ["us"]),
            trackIdentityKeys: [], trigger: "daily"
        ))
        #expect(model.isBusy(services))

        model.queue(try await makeRequest(["budget"], ["us"], app: 1), services: services)
        model.queue(try await makeRequest(["savings"], ["us", "de"], app: 2), services: services)
        #expect(services.refreshProgressStore.pendingKeywordTrackCountsByAppStoreID == [1: 1, 2: 2])
        #expect(try await terms(ofApp: 1).isEmpty)

        await network.resume()
        services.refreshProgressStore.finish(refreshID: refreshID, error: nil)
        #expect(!services.refreshProgressStore.isRefreshRunning)
        model.addQueuedKeywords(services)
        try await eventually { !model.isBusy(services) }
        #expect(try await terms(ofApp: 1) == ["budget us"])
        #expect(try await terms(ofApp: 2) == ["savings de", "savings us"])
        #expect(services.refreshProgressStore.pendingKeywordTrackCount == 0)
        #expect(await network.requestCount > 0)
    }

    @Test
    func keywordsQueuedAroundAStopAreAddedWithoutAnotherRefresh() async throws {
        try await addApps([1])
        model.start(.focused, appStoreID: 1, options: .init(), services: services)
        await network.waitUntilUsed()
        model.queue(try await makeRequest(["budget"], ["us"], app: 1), services: services)
        model.stop()
        model.queue(try await makeRequest(["savings"], ["us"], app: 1), services: services)
        await network.resume()
        try await eventually { !model.isRefreshing }
        let requestCount = await network.requestCount

        try await eventually { !model.isBusy(services) }
        #expect(try await terms(ofApp: 1) == ["budget us", "savings us"])
        #expect(await network.requestCount == requestCount)
    }

    // MARK: - Helpers

    private func addApps(_ appStoreIDs: [Int64]) async throws {
        try await modelStore.write { modelContext in
            for id in appStoreIDs { modelContext.insert(makeTrackedApp(id)) }
        }
    }

    private func app(_ appStoreID: Int64) async throws -> AppDetailRefreshAppSnapshot {
        try await modelStore.read { modelContext in
            let apps = try modelContext.fetch(FetchDescriptor<TrackedApp>())
            return AppDetailRefreshAppSnapshot(try #require(apps.first { $0.appStoreID == appStoreID }))
        }
    }

    private func makeRequest(
        _ keywords: [String], _ storefronts: Set<String>, app appStoreID: Int64
    ) async throws -> KeywordAddRequest {
        KeywordAddRequest(
            app: try await app(appStoreID), keywords: keywords, storefrontCodes: storefronts, platform: .iphone
        )
    }

    private func terms(ofApp appStoreID: Int64) async throws -> [String] {
        try await modelStore.read { modelContext in
            try modelContext.fetch(FetchDescriptor<TrackedAppKeyword>(
                predicate: #Predicate { $0.appStoreID == appStoreID }
            )).map { "\($0.term) \($0.storefront)" }.sorted()
        }
    }
}

/// Holds every request back until `resume`, and then lets all of them fail.
private actor PausedNetwork: HTTPClient {
    private(set) var requestCount = 0
    private var isPaused = true
    private var requests: [CheckedContinuation<Void, Never>] = []
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        requestCount += 1
        waiters.forEach { $0.resume() }
        waiters = []
        if isPaused { await withCheckedContinuation { requests.append($0) } }
        try Task.checkCancellation()
        return (Data(), makeHTTPURLResponse(url: request.url!, statusCode: 404))
    }

    func waitUntilUsed() async {
        guard requestCount == 0 else { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func resume() {
        isPaused = false
        requests.forEach { $0.resume() }
        requests = []
    }
}
