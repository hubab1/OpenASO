import SwiftData
import SwiftUI

struct KeywordPricingComparisonApp: Identifiable, Equatable, Hashable, Sendable {
    let id: Int64
    let rank: Int
    let name: String
    let sellerName: String
    let iconURLString: String?
}

extension KeywordPricingComparisonApp {
    init(row: KeywordRankingCatalogRow) {
        self.init(
            id: row.appStoreID,
            rank: row.position,
            name: row.appName,
            sellerName: row.sellerName,
            iconURLString: row.iconURLString
        )
    }
}

/// What the ticked apps and their purchases cost in several countries: the "Prices" view of Apps in Ranking.
struct AppPricesView: View {
    @Environment(AppServices.self) private var services

    let apps: [KeywordPricingComparisonApp]
    let storefrontCode: String
    let platform: AppPlatform
    let trackedAppStoreID: Int64?

    @AppStorage("priceCountries", store: .openASOShared) private var savedCountries = ""
    @State private var showsKeywordCountry = true
    @State private var model = AppPricesModel()
    @State private var trackedIDs: Set<Int64> = []
    @State private var keywordCounts: [String: Int] = [:]

    private var countries: ComparedCountries {
        ComparedCountries(
            saved: savedCountries,
            keywordCountry: storefrontCode,
            showsKeywordCountry: showsKeywordCountry
        )
    }

    var body: some View {
        let countries = countries
        let priceRequest = model.nextPriceRequest
        let page = model.nextPage

        VStack(spacing: 0) {
            PriceCountryBar(
                countries: countries,
                keywordCounts: keywordCounts,
                allPurchases: apps.isEmpty ? nil : model.allPurchases,
                add: { code in change { $0.add(code) } },
                remove: { code in change { $0.remove(code) } },
                showAll: model.showAll,
                hideAll: model.hideAll,
                stop: model.stop
            )
            Divider()
            if let problem = model.problem {
                MessageRow(error: problem, action: .tryAgain(model.tryAgain), close: model.closeProblem)
                    .padding(.horizontal, PriceColumns.margin)
                    .padding(.vertical, 10)
                Divider()
            }
            if apps.isEmpty {
                ContentUnavailableView(
                    "No Apps to Compare",
                    systemImage: "checklist",
                    description: Text("Tick up to 10 apps in the table first.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                AppPriceList(
                    apps: apps,
                    countries: countries.codes,
                    thisAppID: trackedAppStoreID,
                    trackedIDs: trackedIDs,
                    model: model
                )
            }
        }
        .onChange(of: apps.map(\.id), initial: true) { updateModel() }
        .onChange(of: countries.codes) { updateModel() }
        .task(id: priceRequest) {
            if let priceRequest {
                await model.load(priceRequest, using: services.rankedAppPricingService)
            }
        }
        .task(id: page) {
            if let page {
                await model.load(page, using: services.visibleProductPricingService)
            }
        }
        .task(id: services.backgroundModelStoreRevision) { await readTrackedApps() }
    }

    /// For the "Tracked" tags, and to offer the countries of the open app's keywords first.
    private func readTrackedApps() async {
        let openAppID = trackedAppStoreID
        let result = try? await services.backgroundModelStore?.read { context in
            let ids = Set(try context.fetch(FetchDescriptor<TrackedApp>()).map(\.appStoreID))
            guard let openAppID else { return (ids: ids, counts: [String: Int]()) }
            var keywords = FetchDescriptor<TrackedAppKeyword>(predicate: #Predicate { $0.appStoreID == openAppID })
            keywords.propertiesToFetch = [\.storefront]
            let counts = Dictionary(try context.fetch(keywords).map { ($0.storefront, 1) }, uniquingKeysWith: +)
            return (ids: ids, counts: counts)
        }
        trackedIDs = result?.ids ?? []
        keywordCounts = result?.counts ?? [:]
    }

    private func updateModel() {
        model.show(apps.map(\.id), in: countries.codes, on: platform)
    }

    private func change(_ change: (inout ComparedCountries) -> Void) {
        var countries = countries
        change(&countries)
        savedCountries = countries.saved
        showsKeywordCountry = countries.showsKeywordCountry
    }
}
