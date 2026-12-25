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
    private var model: AppDetailRefreshModel { services.appRefresh }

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
    func onlyTheRefreshOfADeletedAppStops() async throws {
        try await addApps([1, 2])
        _ = try await model.add(try await makeRequest(["budget"], ["us"], app: 1), services: services)
        await network.waitUntilUsed()
        _ = try await model.add(try await makeRequest(["savings"], ["us"], app: 2), services: services)

        #expect(services.refreshProgressStore.checkedAppID == 1)

        model.stop(ofApp: 1)
        #expect(services.refreshProgressStore.jobs.filter(\.isStopping).map(\.deletedAppStoreIDs) == [[1]])
        #expect(!model.isStopping)

        // The other app is checked as if nothing happened. Its error shows that it was.
        await network.resume()
        try await eventually { !model.isBusy(services) }
        #expect(model.problems.keys.map(\.self) == [2])
        #expect(services.refreshProgressStore.result == nil)
    }

    @Test
    func aRefreshOfAllAppsGoesOnWithoutADeletedApp() async throws {
        try await addApps([1, 2, 3])
        model.start(.allApps, appStoreID: 1, workspace: .keywords, services: services)
        await network.waitUntilUsed()

        // The app that is refreshed at the moment, and one that waits.
        model.stop(ofApp: 1)
        model.stop(ofApp: 3)
        #expect(services.refreshProgressStore.currentJob?.appStoreIDs == [2])
        #expect(services.refreshProgressStore.currentJob?.isStopping == false)

        await network.resume()
        try await eventually { !model.isBusy(services) }
        #expect(model.problems.keys.map(\.self) == [2])
        #expect(model.checkingKeywordIDs.isEmpty)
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

    /// The whole way from the text in the sheet to the database.
    @Test
    func typedKeywordsGoToTheAppOfTheSheetWhileAnotherOneIsRefreshed() async throws {
        try await addApps([1, 2])
        model.start(.app, appStoreID: 1, workspace: .keywords, services: services)
        await network.waitUntilUsed()

        let sheet = try await makeSheet(app: 2)
        sheet.text = "budget\nsavings, Budget"
        sheet.countries = ["us", "de"]
        #expect(sheet.plan.newCount == 4)
        #expect(await sheet.add(services: services)?.count == 4)
        #expect(model.isRefreshing)
        #expect(try await terms(ofApp: 2) == ["budget de", "budget us", "savings de", "savings us"])
        #expect(try await terms(ofApp: 1).isEmpty)

        model.stop()
        await network.resume()
        try await eventually { !model.isBusy(services) }
        #expect(try await terms(ofApp: 2).count == 4)
        #expect(try await terms(ofApp: 1).isEmpty)
    }

    @Test(arguments: ["one", "one,two , THREE", "Café\tcafe\ncafe\u{301}", "two  words\n two words ", "one\nnew"])
    func theSheetAddsAsManyKeywordsAsItSays(text: String) async throws {
        try await addApps([1])
        let sheet = try await makeSheet(app: 1)
        sheet.text = "ONE, three, caf\u{E9}"
        sheet.countries = ["us", "gb"]
        #expect(await sheet.add(services: services)?.count == 6)

        let next = try await makeSheet(app: 1)
        next.text = text
        next.countries = ["us", "gb", "de"]
        let announcedCount = next.plan.newCount
        #expect(await next.add(services: services)?.count == announcedCount)

        let last = try await makeSheet(app: 1)
        last.text = text
        last.countries = ["us", "gb", "de"]
        #expect(last.plan.newCount == 0)
        #expect(!last.plan.canAdd)
        await network.resume()
    }

    @Test
    func aFailedSaveKeepsTheText() async throws {
        let app = AppDetailRefreshAppSnapshot(
            appStoreID: 9, bundleID: nil, name: "Gone", subtitle: nil, sellerName: nil, defaultPlatform: .iphone
        )
        let sheet = AddKeywordsModel(
            app: app, workspace: services.keywordWorkspaces.workspace(for: 9), refresh: model, keywords: [], country: "us"
        )
        sheet.update(rows: [])
        sheet.text = "budget"

        #expect(await sheet.add(services: services) == nil)
        #expect(sheet.failure != nil)
        #expect(!sheet.isSaving)
        #expect(sheet.text == "budget")
    }

    @Test
    func theSheetTicksACountryOnlyOnce() async throws {
        try await addApps([1])
        let sheet = try await makeSheet(app: 1)
        #expect(sheet.countries.count == 1)
        sheet.countries = []
        sheet.update(rows: [])
        #expect(sheet.countries.isEmpty)
    }

    @Test
    func closingAsksOnlyAfterTyping() async throws {
        try await addApps([1])
        let sheet = try await makeSheet(app: 1, keywords: ["a", "b", "c", "d"])
        #expect(sheet.plan.keywords.count == 4)
        #expect(sheet.discardQuestion == nil)
        sheet.text += "\ne"
        #expect(sheet.discardQuestion?.message == "The 5 keywords you typed won't be added.")
        sheet.text = "a, b, c"
        #expect(sheet.discardQuestion == nil)
    }

    @Test
    func newKeywordsAreMadeVisible() {
        let options = AppDetailOptions()
        options.workspaceView = .ratings
        options.storefrontCode = "de"
        options.searchText = "notes"
        let table = options.keywordTable(for: 1)
        options.show([track("us")], ofApp: 1)
        #expect(options.workspaceView == .keywords)
        #expect(options.storefrontCode == nil)
        #expect(options.searchText.isEmpty)
        #expect(table.selection == [track("us").identityKey])
        #expect(table.revealsSelection)

        options.storefrontCode = "de"
        options.show([track("us"), track("de")], ofApp: 1)
        #expect(options.storefrontCode == "de")
    }

    @Test
    func newKeywordsAreCheckedAndKeepTheReasonOfAFailure() async throws {
        try await addApps([1, 2])
        let added = try await model.add(try await makeRequest(["budget"], ["us", "de"], app: 1), services: services)
        let ids = Set(added.map(\.id))
        try await eventually { model.checkingKeywordIDs == ids }

        await network.resume()
        try await eventually { model.checkingKeywordIDs.isEmpty }
        let workspace = services.keywordWorkspaces.workspace(for: 1)
        await workspace.reload()
        #expect(Set(workspace.failedChecks.map(\.keywordID)) == ids)
        #expect(workspace.failedChecks.allSatisfy { !$0.reason.isEmpty && !$0.reason.hasPrefix("Ranking failed") })
        #expect(model.problems.keys.map(\.self) == [1])
        #expect(Set((model.problems[1]?.keywords ?? [:]).keys) == ids)
    }

    @Test
    func tryAgainChecksOnlyTheKeywordsThatFailed() async throws {
        try await addApps([1])
        let added = try await model.add(try await makeRequest(["budget"], ["us", "de"], app: 1), services: services)
        await network.resume()
        try await eventually { model.problems[1] != nil && !services.refreshProgressStore.hasJobs }
        #expect(services.refreshProgressStore.result == nil)
        // The database has the reason, for the row of the keyword and for the page.
        #expect(try await failedKeywordCount() == 2)

        await network.pause()
        model.tryAgain([1], services: services)
        try await eventually { model.checkingKeywordIDs == Set(added.map(\.id)) }
        let job = try #require(services.refreshProgressStore.currentJob)
        #expect(job.steps == [.init(appStoreID: 1, appName: "App 1", keywordCount: 2)])
        #expect(job.covers(1))
        await network.resume()
        try await eventually { !model.isBusy(services) }
        #expect(model.problems[1]?.keywords.count == 2)
    }

    @Test
    func stopEndsWaitingWorkTooAndSaysWhatWasDone() async throws {
        try await addApps([1, 2])
        _ = try await model.add(try await makeRequest(["budget"], ["us", "de"], app: 1), services: services)
        await network.waitUntilUsed()
        _ = try await model.add(try await makeRequest(["savings"], ["us"], app: 2), services: services)
        let store = services.refreshProgressStore
        #expect(RefreshJob.waitingText(store.waitingJobs) == "1 keyword waiting")

        model.stop()
        #expect(store.jobs.map(\.isStopping) == [true, true])
        await network.resume()
        try await eventually { !store.hasJobs }
        #expect(store.result?.text == "Stopped. 0 of 2 keywords updated.")
        #expect(model.problems.isEmpty)
        #expect(model.checkingKeywordIDs.isEmpty)
    }

    // MARK: - Helpers

    private func makeSheet(app appStoreID: Int64, keywords: [String] = []) async throws -> AddKeywordsModel {
        let workspace = services.keywordWorkspaces.workspace(for: appStoreID)
        await workspace.reload()
        let sheet = AddKeywordsModel(
            app: try await app(appStoreID), workspace: workspace, refresh: model, keywords: keywords, country: nil
        )
        sheet.update(rows: workspace.rows)
        return sheet
    }

    private func track(_ country: String) -> KeywordTrackSnapshot {
        KeywordTrackSnapshot(
            identityKey: country, appStoreID: 1, queryKey: country, term: "notes", storefront: country, platform: .iphone,
            rankingAppCount: nil, lastRefreshAt: nil, notes: "", statusMessage: nil, createdAt: .now
        )
    }

    private func failedKeywordCount() async throws -> Int {
        try await modelStore.read { modelContext in
            let tracks = try modelContext.fetch(FetchDescriptor<TrackedAppKeyword>())
            return try TrackedKeywordRefreshStatusStore.snapshots(for: tracks.map(\.identityKey), in: modelContext).values
                .count { $0.rankingMessage != nil }
        }
    }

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

    func pause() {
        isPaused = true
    }

    func resume() {
        isPaused = false
        requests.forEach { $0.resume() }
        requests = []
    }
}
