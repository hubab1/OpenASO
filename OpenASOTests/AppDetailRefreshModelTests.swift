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
        #expect(!model.isBusy(services))

        model.start(.app, appStoreID: 1, workspace: .keywords, services: services)
        #expect(model.isRefreshing)
        await network.waitUntilUsed()
        #expect(model.isBusy(services))
        #expect(services.refreshProgressStore.isRefreshRunning)

        await network.resume()
        try await eventually { !model.isRefreshing }
        #expect(model.problems[1]?.ratings != nil)
        #expect(!services.refreshProgressStore.isRefreshRunning)
        // Once for the app on screen and once at the end.
        #expect(model.finishedCount == 2)
    }

    @Test
    func aStoppedRefreshReportsNoError() async throws {
        try await addApps([1])
        model.start(.allApps, appStoreID: 1, workspace: .keywords, services: services)
        await network.waitUntilUsed()
        model.stop()
        #expect(model.isStopping)
        await network.resume()
        try await eventually { !model.isRefreshing }
        #expect(!model.isStopping)
        #expect(model.problems.isEmpty)
        #expect(model.checkingKeywordIDs.isEmpty)
        try await eventually { !model.isBusy(services) }
    }

    @Test
    func addingKeywordsReturnsBeforeTheirRanksAreKnown() async throws {
        try await addApps([1])
        let request = try await makeRequest(["budget", "savings"], ["us", "de"], app: 1)
        #expect(try await model.add(request, services: services).count == 4)
        #expect(try await terms(ofApp: 1) == ["budget de", "budget us", "savings de", "savings us"])
        #expect(services.keywordWorkspaces.workspace(for: 1).rows?.count == 4)

        #expect(try await model.add(request, services: services).isEmpty)
        await network.resume()
    }

    /// The person can open another app or stop the refresh in the meantime.
    @Test
    func keywordsAreSavedAtOnceWhileAnotherAppIsRefreshed() async throws {
        try await addApps([1, 2])
        model.start(.app, appStoreID: 2, workspace: .keywords, services: services)
        await network.waitUntilUsed()

        let added = try await model.add(try await makeRequest(["budget"], ["us", "de"], app: 1), services: services)
        #expect(added.map(\.appStoreID) == [1, 1])
        #expect(model.isRefreshing)
        #expect(try await terms(ofApp: 1) == ["budget de", "budget us"])
        #expect(try await terms(ofApp: 2).isEmpty)

        model.stop()
        await network.resume()
        try await eventually { !model.isBusy(services) && services.refreshProgressStore.pendingAppRefreshCount == 0 }
        #expect(try await terms(ofApp: 1) == ["budget de", "budget us"])
    }

    @Test
    func newKeywordsAreCheckedAndKeepTheReasonOfAFailure() async throws {
        try await addApps([1, 2])
        let added = try await model.add(try await makeRequest(["budget"], ["us", "de"], app: 1), services: services)
        let ids = Set(added.map(\.id))
        try await eventually { model.checkingKeywordIDs == ids }

        await network.resume()
        try await eventually { model.checkingKeywordIDs.isEmpty }
        let problem = try #require(model.problems[1])
        #expect(Set(problem.keywords.keys) == ids)
        #expect(problem.reason(on: .keywords) != nil)
        #expect(problem.reason(on: .ratings) == nil)
        #expect(model.problems[2] == nil)

        model.closeProblem(ofApp: 1)
        #expect(model.problems.isEmpty)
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
