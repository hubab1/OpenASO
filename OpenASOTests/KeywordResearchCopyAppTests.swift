import SwiftData
import Testing
@testable import OpenASO

@MainActor
struct KeywordResearchCopyAppTests {
    @Test
    func pinnedAppsComeFirst() throws {
        let container = try ModelContainerFactory.makeModelContainer(isStoredInMemoryOnly: true)
        let modelContext = ModelContext(container)
        for (appStoreID, name, isPinned) in [(1, "Zoom", false), (2, "asana", false), (3, "Otter: AI Notes", true)] {
            let storeApp = StoreApp(
                appStoreID: Int64(appStoreID), bundleID: nil, name: name, sellerName: nil, iconURLString: nil,
                defaultPlatform: .iphone
            )
            let app = TrackedApp(appStoreID: Int64(appStoreID), storeApp: storeApp)
            app.isPinned = isPinned
            modelContext.insert(storeApp)
            modelContext.insert(app)
        }
        try modelContext.save()

        let apps = try KeywordResearchCopyApp.load(in: modelContext)

        #expect(apps.map(\.name) == ["Otter: AI Notes", "asana", "Zoom"])
        #expect(apps.map(\.shortName) == ["Otter", "asana", "Zoom"])
        #expect(apps.map(\.appStoreID) == [3, 2, 1])
    }

    @Test(arguments: [
        ("Granola - AI Meeting Notes", "Granola"),
        ("Otter: Transcribe Voice Notes", "Otter"),
        ("Notion – Notes, Docs | Tasks", "Notion"),
        ("Drop-in Notes", "Drop-in Notes"),
        (": Notes", ": Notes"),
        ("", "")
    ])
    func theShortNameEndsBeforeTheSlogan(name: String, shortName: String) {
        #expect(DisplayText.shortAppName(name) == shortName)
    }
}
