import Foundation
import Testing
@testable import OpenASO

@MainActor
struct AppleAdsOwnedAppsModelTests {
    private let api = FakeAppleAdsPageAPI()
    private let resolver = FakeAppResolver()
    private let model: AppleAdsOwnedAppsModel

    init() throws {
        let store = try makeAppleAdsCredentialStore()
        try store.saveAPICredentials(.sample)
        model = AppleAdsOwnedAppsModel(api: api, credentialStore: store, appResolver: resolver)
    }

    @Test
    func appsAreSearchedByNameDeveloperAndID() async throws {
        model.loadIfNeeded()
        try await eventually { model.apps != nil }
        #expect(model.rows.map(\.appName) == ["Goodnotes", "Granola"])
        #expect(model.countText == "2 apps")

        model.searchText = "GRAN"
        #expect(model.rows.map(\.adamId) == [6_739_429_409])
        #expect(model.countText == "1 of 2 apps")
        model.searchText = "limited"
        #expect(model.rows.map(\.appName) == ["Goodnotes"])
        model.searchText = " 14443 "
        #expect(model.rows.map(\.appName) == ["Goodnotes"])
        #expect(api.requests == ["apps"])
    }

    @Test
    func anAppIsLookedUpWhereItIsSold() async throws {
        let app = AppleAdsPromotedApp(adamId: 1, appName: "Granola", developerName: "", countryOrRegionCodes: ["DE", "FR"])
        var saved: [(ResolvedApp, String)] = []

        model.add(app) { saved.append(($0, $1)) }
        #expect(model.addingIDs == [1])
        try await eventually { model.addingIDs.isEmpty }

        #expect(saved.map(\.0.appStoreID) == [1])
        #expect(saved.map(\.1) == ["de"])
        #expect(model.failedApp == nil)
    }

    @Test
    func theUnitedStatesComeFirst() {
        func country(_ codes: [String]) -> String {
            AppleAdsPromotedApp(adamId: 1, appName: "", developerName: "", countryOrRegionCodes: codes).lookupCountryCode
        }

        #expect(country(["DE", "US"]) == "us")
        #expect(country(["DE"]) == "de")
        #expect(country([]) == "us")
    }

    @Test
    func anAppThatCannotBeAddedSaysWhy() async throws {
        let app = AppleAdsPromotedApp(adamId: 1, appName: "Granola", developerName: "", countryOrRegionCodes: ["DE"])
        resolver.error = OpenASOError.appNotFound

        model.add(app) { _, _ in Issue.record("An app without data must not be saved") }
        try await eventually { model.failedApp != nil }

        #expect(model.failedApp?.text.message == "“Granola” wasn't added, because it isn't in the App Store in Germany.")
        #expect(model.addingIDs.isEmpty)
        model.closeFailedApp()
        #expect(model.failedApp == nil)
    }
}
