import SwiftData
import Testing
@testable import OpenASO

@Suite
struct AppDetailManualRefreshScopeTests {
    @Test
    func anAppUsesTheCountriesOfItsKeywords() {
        let selection = AppDetailManualRefreshScopeResolver.selection(
            scope: .app,
            trackedStorefronts: [" GB ", "us", "gb", ""],
            defaultStorefront: "ca",
            bundledStorefronts: ["us", "ca", "gb"]
        )

        #expect(selection.codes == ["gb", "us"])
    }

    @Test
    func anAppWithoutKeywordsUsesItsDefaultCountry() {
        let selection = AppDetailManualRefreshScopeResolver.selection(
            scope: .app,
            trackedStorefronts: [],
            defaultStorefront: " CA ",
            bundledStorefronts: ["us", "ca", "gb"]
        )

        #expect(selection.codes == ["ca"])
    }

    @Test
    func anAppWithoutAnyCountryUsesTheUnitedStates() {
        let selection = AppDetailManualRefreshScopeResolver.selection(
            scope: .app,
            trackedStorefronts: [],
            defaultStorefront: nil,
            bundledStorefronts: ["gb", " US ", "ca"]
        )

        #expect(selection.codes == ["us"])
    }

    @Test
    func aSingleCountryLeavesOutTheOthers() {
        let selection = AppDetailManualRefreshScopeResolver.selection(
            scope: .country(" GB "),
            trackedStorefronts: ["us", "ca"],
            defaultStorefront: "us",
            bundledStorefronts: ["us", "ca", "gb"]
        )

        #expect(selection.codes == ["gb"])
    }

    @Test
    func theCountryOnScreenIsPartOfTheRefresh() {
        for scope in [AppDetailManualRefreshScope.app, .allCountries] {
            let selection = AppDetailManualRefreshScopeResolver.selection(
                scope: scope,
                trackedStorefronts: ["gb"],
                defaultStorefront: "gb",
                shownStorefront: " FR ",
                bundledStorefronts: ["gb", "us", "fr"]
            )
            #expect(selection.codes == ["fr", "gb"])
        }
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
        #expect(try load(.allApps, appStoreID: 2).map(\.app.appStoreID) == [2, 1, 3, 2, 1, 3])
        #expect(try load(.allApps, appStoreID: 1).map(\.app.appStoreID) == [1, 3, 2, 1, 3, 2])
    }

    @Test
    func theRanksOfAllAppsComeBeforeTheirRatings() throws {
        let plans = try load(.allApps, appStoreID: 1)
        let (ranks, ratings) = (plans.prefix(3), plans.suffix(3))
        #expect(ranks.allSatisfy { $0.trackIdentityKeys.count == 2 && !$0.includesRatingsAndReviews })
        #expect(ratings.allSatisfy { $0.trackIdentityKeys.isEmpty && $0.includesRatingsAndReviews })
        #expect(ratings.allSatisfy { $0.storefrontSelection.codes == ["de", "us"] })
        // Only then the nightly refresh can leave out the ratings of that day.
        #expect(plans.map(\.isLastOfAllApps) == [false, false, false, false, false, true])
        let run = try #require(plans.first?.run)
        #expect(plans.allSatisfy { $0.run === run })
        #expect(run.apps.map(\.appStoreID) == [1, 3, 2])
    }

    @Test
    func allAppsAreLookedUpWhereOneOfThemHasRatings() throws {
        for (id, storefront, count) in [(Int64(1), "jp", 12), (2, "fr", 0), (3, "it", 3), (99, "br", 40)] {
            modelContext.insert(LatestAppRating(
                appStoreID: id, storefront: storefront, ratingCount: count, averageRating: 4, storeApp: nil
            ))
        }
        try modelContext.save()

        let run = try #require(try load(.allApps, appStoreID: 1).first?.run)

        #expect(run.storefronts == ["de", "it", "jp", "us"])
    }

    @Test
    func theOtherScopesOnlyCoverTheAppOnScreen() throws {
        #expect(try load(.app, appStoreID: 3).map(\.app.appStoreID) == [3])
        let plans = try load(.allCountries, appStoreID: 3)
        #expect(plans.map(\.app.appStoreID) == [3])
        #expect(plans.first?.storefrontSelection.codes == ["de", "us"])
        #expect(plans.first?.trackIdentityKeys.count == 2)
        #expect(plans.first?.run?.storefronts.count == StorefrontCatalog.definitions.count)
        #expect(try load(.app, appStoreID: 3).first?.run == nil)
    }

    @Test
    func chosenCountriesLeaveOutKeywords() throws {
        let plan = try #require(try load(.countries(["fr", "jp"]), appStoreID: 1).first)
        #expect(plan.trackIdentityKeys.isEmpty)
        #expect(plan.run?.storefronts == ["fr", "jp"])
        #expect(plan.includesRatingsAndReviews && !plan.isLastOfAllApps)
    }

    @Test
    func anAppIsRefreshedOnAllDevicesAndInAllCountries() throws {
        let plan = try #require(try load(.app, appStoreID: 1).first)
        #expect(Set(plan.trackIdentityKeys) == ["1::budget::us::iphone", "1::budget::de::ipad"])
        #expect(plan.storefrontSelection.codes == ["de", "us"])
    }

    @Test
    func aCountryLimitsKeywordsAndRatings() throws {
        let plan = try #require(try load(.country("de"), appStoreID: 1).first)
        #expect(plan.trackIdentityKeys == ["1::budget::de::ipad"])
        #expect(plan.storefrontSelection.codes == ["de"])
    }

    @Test
    func singleKeywordsLeaveOutRatings() throws {
        let scope = AppDetailManualRefreshScope.keywords(["1::budget::de::ipad", "deleted"])
        let plan = try #require(try load(scope, appStoreID: 1).first)
        #expect(plan.trackIdentityKeys == ["1::budget::de::ipad"])
        #expect(plan.storefrontSelection.codes == ["de"])
        #expect(!plan.includesRatingsAndReviews)
        #expect(try load(.app, appStoreID: 1).first?.includesRatingsAndReviews == true)
    }

    @Test
    func eachScopeHasItsOwnTrigger() {
        #expect(AppDetailManualRefreshScope.app.trigger == "manual")
        #expect(AppDetailManualRefreshScope.country("de").trigger == "manual")
        #expect(AppDetailManualRefreshScope.allCountries.trigger == "manual_all_storefronts")
        #expect(AppDetailManualRefreshScope.allApps.trigger == "manual_all")
        #expect(AppDetailManualRefreshScope.keywords([]).trigger == "manual_keywords")
    }

    private func load(_ scope: AppDetailManualRefreshScope, appStoreID: Int64) throws -> [AppDetailManualRefreshPlan] {
        try AppDetailManualRefreshPlan.load(scope: scope, appStoreID: appStoreID, in: modelContext)
    }
}
