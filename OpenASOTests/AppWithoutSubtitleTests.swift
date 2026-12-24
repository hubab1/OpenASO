import Foundation
import SwiftData
import Testing
@testable import OpenASO

/// Apple writes the category where other apps have their subtitle.
@MainActor
struct AppWithoutSubtitleTests {
    private let context: ModelContext
    private let catalog = AppCatalogService(appResolver: NoAppResolver())

    init() throws {
        context = ModelContext(try ModelContainerFactory.makeModelContainer(isStoredInMemoryOnly: true))
    }

    @Test
    func theCategoryOnThePageIsNoSubtitle() throws {
        #expect(try page(subtitle: "Health & Fitness", tagline: nil).subtitle == "")
        #expect(try page(subtitle: "Workouts for home", tagline: nil).subtitle == "Workouts for home")
        // A developer may choose the same words as the category.
        #expect(try page(subtitle: "Health & Fitness", tagline: "Health & Fitness").subtitle == "Health & Fitness")
        #expect(try page(subtitle: nil, tagline: nil).subtitle == nil)
    }

    @Test
    func itsPageIsNotLoadedAgainAfterEveryCheck() throws {
        try saveCheck(at: .now.addingTimeInterval(-120))
        #expect(try needsPage())

        _ = try catalog.upsertStoreApp(
            from: page(subtitle: "Health & Fitness", tagline: nil), storefrontCode: "us", in: context
        )
        #expect(try !needsPage())

        try saveCheck(at: .now.addingTimeInterval(60))
        #expect(try !needsPage())
        #expect(try saved().subtitle == "")
        #expect(try saved().storeApp.subtitle == "")
    }

    @Test
    func aCategoryThatWasSavedAsSubtitleGoesAwayWithTheNextCheck() throws {
        try saveCheck(at: .now.addingTimeInterval(-120))
        try saved().subtitle = "Health & Fitness"
        try saved().storeApp.subtitle = "Health & Fitness"

        try saveCheck(at: .now)

        #expect(try saved().subtitle == "")
        #expect(try saved().storeApp.subtitle == "")
    }

    @Test
    func aRealSubtitleStays() throws {
        try saveCheck(at: .now.addingTimeInterval(-120))
        _ = try catalog.upsertStoreApp(
            from: page(subtitle: "Workouts for home", tagline: "Workouts for home"), storefrontCode: "us", in: context
        )

        try saveCheck(at: .now.addingTimeInterval(60))

        #expect(try saved().subtitle == "Workouts for home")
        #expect(try saved().storeApp.subtitle == "Workouts for home")
    }

    private func saveCheck(at date: Date) throws {
        _ = try catalog.upsertStoreApp(
            from: SearchRankingItem(
                position: 1, appStoreID: 7, bundleID: "com.example.workouts", name: "Workouts", sellerName: "Example",
                primaryGenreName: "Health & Fitness", supportedLanguageCodes: ["EN"],
                screenshotURLs: ["https://example.com/phone.png"], platform: .iphone
            ),
            storefrontCode: "us", rankingSource: .iTunesFallback, fetchedAt: date, requestedPlatform: .iphone,
            in: context
        )
        try context.save()
    }

    private func saved() throws -> AppStorefrontMetadata {
        try #require(try context.fetch(FetchDescriptor<AppStorefrontMetadata>()).first)
    }

    private func needsPage() throws -> Bool {
        try catalog.shouldEnrichStorefrontMetadata(
            appStoreID: 7, storefrontCode: "us", platform: .iphone, freshnessInterval: 24 * 60 * 60, in: context
        )
    }

    private func page(subtitle: String?, tagline: String?) throws -> AppStoreWebMetadata {
        var lockup = ["adamId": "7", "title": "Workouts"]
        lockup["subtitle"] = subtitle
        lockup["developerTagline"] = tagline
        let json = try JSONSerialization.data(withJSONObject: ["data": [["data": [
            "title": "Workouts",
            "lockup": lockup,
            "shelfMapping": ["information": ["items": [
                ["$kind": "Annotation", "title": "Seller", "summary": "Example"],
                ["$kind": "Annotation", "title": "Category", "summary": "Health & Fitness"],
            ]]],
        ]]]] as [String: Any])
        let html = Data(#"<script type="application/json" id="serialized-server-data">"#.utf8) + json
            + Data("</script>".utf8)
        return try AppStoreWebMetadataProvider.parse(html, appStoreID: 7, storefrontCode: "us")
    }
}

private struct NoAppResolver: AppResolver {
    func resolve(appStoreID: Int64, storefrontCode: String) async throws -> ResolvedApp {
        throw OpenASOError.appNotFound
    }

    func searchApps(named query: String, storefrontCode: String, limit: Int) async throws -> [ResolvedApp] { [] }
}
