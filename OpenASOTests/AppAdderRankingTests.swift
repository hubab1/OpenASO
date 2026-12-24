import Foundation
import SwiftData
import Testing
@testable import OpenASO

@MainActor
struct AppAdderRankingTests {
    private let container: ModelContainer
    private let context: ModelContext
    private let adder: AppAdder
    private let keyword = RankedKeyword(term: "meeting notes", storefrontCode: "gb", platform: .ipad)

    init() throws {
        container = try ModelContainerFactory.makeModelContainer(isStoredInMemoryOnly: true)
        context = ModelContext(container)
        adder = AppAdder(
            services: .mocked(
                httpClient: MockHTTPClient { _ in throw OpenASOError.networkUnavailable }, modelContainer: container
            )
        )
    }

    private func rows(_ ids: Int64...) -> [KeywordRankingTableRow] {
        let model = KeywordRankingAppsModel(ownAppStoreID: nil)
        model.show(.sample(ids.enumerated().map { index, id in .sample(id, rank: index + 1) }))
        return model.rows
    }

    private func trackedApps() throws -> [TrackedApp] {
        try ModelContext(container).fetch(FetchDescriptor<TrackedApp>(sortBy: [SortDescriptor(\.sidebarSortOrder)]))
    }

    @Test
    func newAppsComeAfterTheAppsThatAreInNoFolder() async throws {
        let folder = AppFolder(name: "Competitors", sortOrder: 0)
        let inFolder = TrackedApp(
            appStoreID: 1, bundleID: nil, name: "App 1", sellerName: nil, defaultPlatform: .iphone,
            sidebarSortOrder: 40
        )
        context.insert(folder)
        context.insert(inFolder)
        inFolder.folder = folder
        context.insert(TrackedApp(
            appStoreID: 2, bundleID: nil, name: "App 2", sellerName: nil, defaultPlatform: .iphone,
            sidebarSortOrder: 6
        ))
        try context.save()

        // The second app is in the sidebar already.
        try await adder.add(rows(3, 2, 4), of: keyword)

        let apps = try trackedApps()
        #expect(apps.map(\.appStoreID) == [2, 3, 4, 1])
        #expect(apps.map(\.sidebarSortOrder) == [6, 7, 8, 40])
    }

    @Test
    func theAppKeepsWhatTheRankingChecksSavedAboutIt() async throws {
        context.insert(StoreApp(
            appStoreID: 3, bundleID: "com.example.notes", name: "Saved Name", sellerName: "Saved Developer",
            iconURLString: "https://example.com/icon.png", defaultStorefront: "us", defaultPlatform: .iphone
        ))
        try context.save()

        try await adder.add(rows(3), of: keyword)

        let app = try #require(trackedApps().first)
        #expect(app.name == "Saved Name")
        #expect(app.bundleID == "com.example.notes")
        #expect(app.storeApp.iconURLString == "https://example.com/icon.png")
        // It opens with the device of the list it was found in.
        #expect(app.defaultPlatform == .ipad)
        #expect(try ModelContext(container).fetchCount(FetchDescriptor<StoreApp>()) == 1)
    }

    @Test
    func anAppThatIsOnlyKnownFromTheListGetsItsNameAndCountryFromThere() async throws {
        try await adder.add(rows(9), of: keyword)

        let app = try #require(trackedApps().first)
        #expect(app.sidebarSortOrder == 0)
        #expect(app.name == "App 9")
        #expect(app.sellerName == "Developer 9")
        #expect(app.storeApp.defaultStorefront == "gb")
    }
}
