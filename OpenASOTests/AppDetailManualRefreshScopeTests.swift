import SwiftData
import Testing
@testable import OpenASO

@Suite
struct AppDetailManualRefreshScopeTests {
    @Test
    func focusedAllCountriesUsesTrackedStorefronts() {
        let selection = AppDetailManualRefreshScopeResolver.selection(
            scope: .focused,
            selectedStorefrontFilter: .all,
            trackedStorefronts: [" GB ", "us", "gb", ""],
            defaultStorefront: "ca",
            bundledStorefronts: ["us", "ca", "gb"]
        )

        #expect(selection.codes == ["gb", "us"])
    }

    @Test
    func focusedAllCountriesFallsBackToDefaultStorefront() {
        let selection = AppDetailManualRefreshScopeResolver.selection(
            scope: .focused,
            selectedStorefrontFilter: .all,
            trackedStorefronts: [],
            defaultStorefront: " CA ",
            bundledStorefronts: ["us", "ca", "gb"]
        )

        #expect(selection.codes == ["ca"])
    }

    @Test
    func focusedAllCountriesFallsBackToUnitedStates() {
        let selection = AppDetailManualRefreshScopeResolver.selection(
            scope: .focused,
            selectedStorefrontFilter: .all,
            trackedStorefronts: [],
            defaultStorefront: nil,
            bundledStorefronts: ["gb", " US ", "ca"]
        )

        #expect(selection.codes == ["us"])
    }

    @Test
    func focusedSpecificCountryUsesOnlySelectedStorefront() {
        let selection = AppDetailManualRefreshScopeResolver.selection(
            scope: .focused,
            selectedStorefrontFilter: .storefront(code: " GB ", title: "🇬🇧 United Kingdom"),
            trackedStorefronts: ["us", "ca"],
            defaultStorefront: "us",
            bundledStorefronts: ["us", "ca", "gb"]
        )

        #expect(selection.codes == ["gb"])
    }

    @Test
    func allStorefrontsUsesEveryBundledStorefront() {
        let selection = AppDetailManualRefreshScopeResolver.selection(
            scope: .allStorefronts,
            selectedStorefrontFilter: .storefront(code: "gb", title: "United Kingdom"),
            trackedStorefronts: ["gb"],
            defaultStorefront: "gb",
            bundledStorefronts: [" GB ", "us", "ca", "us", ""]
        )

        #expect(selection.codes == ["ca", "gb", "us"])
    }

    @Test
    func selectedCountryIncludesOnlyMatchingKeywordTracks() {
        let identityKeys = AppDetailManualRefreshScopeResolver.identityKeys(
            for: [
                AppDetailManualRefreshTrack(identityKey: "us-phone", storefront: " US "),
                AppDetailManualRefreshTrack(identityKey: "gb-phone", storefront: "gb"),
                AppDetailManualRefreshTrack(identityKey: "us-tablet", storefront: "us"),
            ],
            storefrontSelection: .storefront(code: "us")
        )

        #expect(identityKeys == ["us-phone", "us-tablet"])
    }

    @Test
    func allCountriesIncludesTracksFromEverySelectedStorefront() {
        let identityKeys = AppDetailManualRefreshScopeResolver.identityKeys(
            for: [
                AppDetailManualRefreshTrack(identityKey: "ca", storefront: "ca"),
                AppDetailManualRefreshTrack(identityKey: "gb", storefront: "gb"),
                AppDetailManualRefreshTrack(identityKey: "us", storefront: "us"),
            ],
            storefrontSelection: .all(codes: ["gb", " US "])
        )

        #expect(identityKeys == ["gb", "us"])
    }
}

struct AppDetailManualRefreshPlanTests {
    private let modelContext: ModelContext

    init() throws {
        modelContext = ModelContext(try ModelContainerFactory.makeModelContainer(isStoredInMemoryOnly: true))
        for (id, position) in [(Int64(1), 0), (2, 1), (3, 1)] {
            let app = makeTrackedApp(id, name: id == 2 ? "Zebra" : "App \(id)", sidebarSortOrder: position)
            modelContext.insert(app)
            try insertKeyword("budget", of: app, in: modelContext)
            try insertKeyword("budget", storefront: "de", platform: .ipad, of: app, in: modelContext)
        }
        try modelContext.save()
    }

    @Test
    func theAppOnScreenComesFirstAndTheOthersFollowTheSidebar() throws {
        let plans = try load(.allApps, appStoreID: 2)
        #expect(plans.map(\.app.appStoreID) == [2, 1, 3])
        #expect(try load(.allApps, appStoreID: 1).map(\.app.appStoreID) == [1, 3, 2])
        #expect(plans.allSatisfy { $0.trackIdentityKeys.count == 2 })
        #expect(plans.allSatisfy { $0.storefrontSelection.codes == ["de", "us"] })
    }

    @Test
    func theOtherScopesOnlyCoverTheAppOnScreen() throws {
        #expect(try load(.focused, appStoreID: 3).map(\.app.appStoreID) == [3])
        let plans = try load(.allStorefronts, appStoreID: 3)
        #expect(plans.map(\.app.appStoreID) == [3])
        #expect(plans.first?.storefrontSelection.codes.count == StorefrontCatalog.definitions.count)
        #expect(plans.first?.trackIdentityKeys.count == 2)
    }

    @Test
    func theDeviceLimitsKeywordsButNotCountries() throws {
        let plan = try #require(try load(.focused, appStoreID: 1, platform: .platform(.iphone)).first)
        #expect(plan.trackIdentityKeys == ["1::budget::us::iphone"])
        #expect(plan.storefrontSelection.codes == ["de", "us"])
    }

    @Test
    func theCountryLimitsBoth() throws {
        let germany = StorefrontFilter.storefront(code: "de", title: "Germany")
        let plan = try #require(try load(.focused, appStoreID: 1, storefront: germany).first)
        #expect(plan.trackIdentityKeys == ["1::budget::de::ipad"])
        #expect(plan.storefrontSelection.codes == ["de"])
    }

    @Test
    func eachScopeHasItsOwnTrigger() {
        #expect(AppDetailManualRefreshScope.focused.trigger == "manual")
        #expect(AppDetailManualRefreshScope.allStorefronts.trigger == "manual_all_storefronts")
        #expect(AppDetailManualRefreshScope.allApps.trigger == "manual_all")
    }

    private func load(
        _ scope: AppDetailManualRefreshScope, appStoreID: Int64,
        storefront: StorefrontFilter = .all, platform: PlatformFilter = .all
    ) throws -> [AppDetailManualRefreshPlan] {
        try AppDetailManualRefreshPlan.load(
            scope: scope, appStoreID: appStoreID, storefront: storefront, platform: platform, in: modelContext
        )
    }
}
