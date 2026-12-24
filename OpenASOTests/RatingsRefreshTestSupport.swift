import Foundation
import SwiftData
import Testing
@testable import OpenASO

/// The app without a user interface, with some apps in the sidebar and a fake App Store.
@MainActor
struct RatingsRefreshFixture {
    let store: FakeAppStore
    let modelStore: BackgroundModelStore
    let services: AppServices
    var log: RatingsDownloadLog { services.ratingsDownloadLog }

    nonisolated static let allCountries = StorefrontCatalog.definitions.map(\.code)

    /// - Parameter keywordCountries: Every app tracks one keyword in each of them.
    init(apps: ClosedRange<Int64> = 1...1, keywordCountries: [String] = ["us"], store: FakeAppStore) async throws {
        self.store = store
        modelStore = BackgroundModelStore(
            modelContainer: try ModelContainerFactory.makeModelContainer(isStoredInMemoryOnly: true)
        )
        let suiteName = "ratings.refresh.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        services = AppServices(
            httpClient: store,
            defaults: defaults,
            keychain: InMemoryKeychainService(),
            loadsEnvironmentCredentials: false,
            allowsIconNetworkFetches: false,
            backgroundModelStore: modelStore,
            providerRequestGateMode: .disabled
        )
        try await modelStore.write { modelContext in
            for id in apps {
                let app = makeTrackedApp(id, sidebarSortOrder: Int(id))
                modelContext.insert(app)
                for country in keywordCountries {
                    try insertKeyword("meeting notes", storefront: country, of: app, in: modelContext)
                }
            }
        }
    }

    func snapshot(_ appStoreID: Int64 = 1) async throws -> AppDetailRefreshAppSnapshot {
        try await modelStore.read { modelContext in
            let apps = try modelContext.fetch(FetchDescriptor<TrackedApp>(predicate: #Predicate { $0.appStoreID == appStoreID }))
            return AppDetailRefreshAppSnapshot(try #require(apps.first))
        }
    }

    func requests(
        _ scope: AppDetailManualRefreshScope, app: Int64 = 1, shownCountry: String? = nil
    ) async throws -> [AppDetailRefreshRequest] {
        try await modelStore.read {
            try AppDetailManualRefreshPlan.load(scope: scope, appStoreID: app, shownStorefront: shownCountry, in: $0)
        }.map { plan in
            services.refreshRequest(
                for: plan.app, workspace: .ratings, storefronts: plan.storefrontSelection,
                trackIdentityKeys: plan.trackIdentityKeys, trigger: scope.trigger,
                includesRatingsAndReviews: plan.includesRatingsAndReviews, coversAllApps: plan.isLastOfAllApps, run: plan.run
            )
        }
    }

    /// What a person starts from the toolbar.
    @discardableResult
    func refresh(
        _ scope: AppDetailManualRefreshScope, app: Int64 = 1, shownCountry: String? = nil
    ) async throws -> [AppDetailRefreshResult] {
        let service = try #require(services.appDetailRefreshService)
        var results: [AppDetailRefreshResult] = []
        for request in try await requests(scope, app: app, shownCountry: shownCountry) {
            results.append(await service.refresh(request))
        }
        return results
    }

    /// The part of the nightly refresh that looks at ranks, ratings and reviews.
    @discardableResult
    func refreshAtNight() async throws -> [AppDetailRefreshResult] {
        let service = try #require(services.appDetailRefreshService)
        let plan = try await DailyRefreshPlanLoader(backgroundModelStore: modelStore).load(configuration: .init(
            fallbackStorefrontCodes: ["us"],
            refreshRatingsAndReviews: true,
            popularityContextAppStoreID: nil,
            appleAdsWebSession: nil,
            appStoreConnectCredentials: AppStoreConnectCredentials(issuerID: "", keyID: "", privateKey: ""),
            refreshPopularity: services.appleAdsWebSessionStore.session != nil
        ))
        var results: [AppDetailRefreshResult] = []
        for app in plan.apps { results.append(await service.refresh(app.appDetailRequest)) }
        return results
    }

    /// The stored number of ratings by country.
    func ratings(of appStoreID: Int64 = 1) async throws -> [String: Int] {
        try await modelStore.read { modelContext in
            let ratings = try modelContext.fetch(FetchDescriptor<LatestAppRating>(
                predicate: #Predicate { $0.appStoreID == appStoreID }
            ))
            return Dictionary(uniqueKeysWithValues: ratings.map { ($0.storefront, $0.ratingCount ?? 0) })
        }
    }

    /// The number of stored reviews by country.
    func reviews(of appStoreID: Int64 = 1) async throws -> [String: Int] {
        try await modelStore.read { modelContext in
            let reviews = try modelContext.fetch(FetchDescriptor<AppStorefrontReview>(
                predicate: #Predicate { $0.appStoreID == appStoreID }
            ))
            return Dictionary(grouping: reviews, by: \.storefront).mapValues(\.count)
        }
    }
}

extension FakeAppStore {
    /// Every app has 100 ratings and 20 reviews in each of these 60 countries.
    static let ratedCountries: Set<String> = {
        let some: Set = ["us", "de", "jp", "fr"]
        return some.union(StorefrontCatalog.definitions.map(\.code).filter { !some.contains($0) }.sorted().prefix(56))
    }()

    static func apps(_ apps: ClosedRange<Int64>) -> FakeAppStore {
        func values(_ count: Int) -> [Int64: Int] { Dictionary(uniqueKeysWithValues: apps.map { ($0, count) }) }
        let codes = StorefrontCatalog.definitions.map(\.code)
        return FakeAppStore(
            ratings: Dictionary(uniqueKeysWithValues: codes.map { ($0, values(ratedCountries.contains($0) ? 100 : 0)) }),
            reviews: Dictionary(uniqueKeysWithValues: ratedCountries.map { ($0, values(20)) })
        )
    }
}
