import Foundation
import SwiftData
import Testing
@testable import OpenASO

@MainActor
struct AppAdderTests {
    private let container: ModelContainer
    private let modelContext: ModelContext
    private let services: AppServices
    private let adder: AppAdder

    init() throws {
        container = try ModelContainerFactory.makeModelContainer(isStoredInMemoryOnly: true)
        modelContext = ModelContext(container)
        services = .mocked(
            httpClient: MockHTTPClient { _ in throw URLError(.notConnectedToInternet) }, modelContainer: container
        )
        adder = AppAdder(services: services)
    }

    @Test
    func savesTheCountryAndTheDevice() async throws {
        try await adder.add(pages(), storefrontCode: "de", device: .ipad, source: "search")

        let app = try #require(try trackedApps().first)
        #expect(app.appStoreID == 361_309_726)
        #expect(app.name == "Pages: Create Documents")
        #expect(app.storeApp.defaultStorefront == "de")
        #expect(app.defaultPlatform == .ipad)
    }

    @Test(arguments: [AppPlatform.iphone, .mac])
    func withoutADeviceTheKindOfTheAppCounts(kind: AppPlatform) async throws {
        try await adder.add(pages(kind: kind), storefrontCode: "us", source: "search")

        #expect(try trackedApps().first?.defaultPlatform == kind)
    }

    @Test
    func anAppKnownFromRankingsGetsTheNewCountryAndDevice() async throws {
        modelContext.insert(StoreApp(
            appStoreID: 361_309_726, bundleID: nil, name: "Pages", sellerName: nil, iconURLString: nil,
            defaultStorefront: "us", defaultPlatform: .iphone
        ))
        try modelContext.save()

        try await adder.add(pages(), storefrontCode: "de", device: .ipad, source: "search")

        #expect(try ModelContext(container).fetchCount(FetchDescriptor<StoreApp>()) == 1)
        let app = try #require(try trackedApps().first)
        #expect(app.name == "Pages: Create Documents")
        #expect(app.storeApp.defaultStorefront == "de")
        #expect(app.defaultPlatform == .ipad)
    }

    @Test
    func aRefreshFromTheAppStoreKeepsTheDevice() async throws {
        try await adder.add(pages(), storefrontCode: "us", device: .ipad, source: "search")

        try services.appCatalogService.upsertStoreApp(from: pages(), storefrontCode: "us", in: modelContext)
        try modelContext.save()

        #expect(try trackedApps().first?.defaultPlatform == .ipad)
    }

    @Test
    func aNewAppGoesBelowTheOthers() async throws {
        let folder = AppFolder(name: "Recorders", sortOrder: 0)
        modelContext.insert(folder)
        insertTrackedApp(id: 1, position: 3)
        insertTrackedApp(id: 2, position: 7)
        insertTrackedApp(id: 3, position: 20).folder = folder
        try modelContext.save()

        try await adder.add(pages(), storefrontCode: "us", source: "search")

        let app = try #require(try trackedApps().first { $0.appStoreID == 361_309_726 })
        #expect(app.folder == nil)
        #expect(app.sidebarSortOrder == 8)
    }

    @Test
    func anAppThatIsInTheSidebarStaysAsItIs() async throws {
        insertTrackedApp(id: 361_309_726, position: 3)
        try modelContext.save()

        try await adder.add(pages(), storefrontCode: "de", device: .ipad, source: "search")

        let apps = try trackedApps()
        #expect(apps.count == 1)
        #expect(apps.first?.name == "App 361309726")
        #expect(apps.first?.sidebarSortOrder == 3)
        #expect(apps.first?.defaultPlatform == .iphone)
    }

    private func pages(kind: AppPlatform = .iphone) -> ResolvedApp {
        ResolvedApp(
            appStoreID: 361_309_726, bundleID: "com.apple.Pages", name: "Pages: Create Documents", sellerName: "Apple Inc.",
            defaultPlatform: kind
        )
    }

    @discardableResult
    private func insertTrackedApp(id: Int64, position: Int) -> TrackedApp {
        let app = TrackedApp(
            appStoreID: id, bundleID: nil, name: "App \(id)", sellerName: nil, defaultPlatform: .iphone, sidebarSortOrder: position
        )
        modelContext.insert(app)
        return app
    }

    private func trackedApps() throws -> [TrackedApp] {
        try ModelContext(container).fetch(FetchDescriptor<TrackedApp>())
    }
}

@MainActor
struct TrackedAppsReaderTests {
    @Test
    func readsTheAppsAndTheCountriesInUse() async throws {
        let container = try ModelContainerFactory.makeModelContainer(isStoredInMemoryOnly: true)
        let reader = TrackedAppsReader(store: BackgroundModelStore(modelContainer: container))
        #expect(await reader.appStoreIDs().isEmpty)
        #expect(await reader.keywordCounts() == nil)

        let modelContext = ModelContext(container)
        let app = TrackedApp(appStoreID: 1, bundleID: nil, name: "Pages", sellerName: nil, defaultPlatform: .iphone)
        modelContext.insert(app)
        for (term, country) in [("meeting notes", "de"), ("voice memo", "de"), ("meeting notes", "us")] {
            let query = try KeywordQuery.fetchOrInsert(term: term, storefront: country, platform: .iphone, in: modelContext)
            modelContext.insert(TrackedAppKeyword(
                term: term, storefront: country, platform: .iphone, trackedApp: app, query: query
            ))
        }
        try modelContext.save()

        #expect(await reader.appStoreIDs() == [1])
        #expect(await reader.keywordCounts() == CountryCounts(title: "Keywords", values: ["de": 2, "us": 1]))
    }
}
