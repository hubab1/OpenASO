import Foundation
import SwiftData
import Testing
@testable import OpenASO

@MainActor
struct KeywordResearchResultsTests {
    private let container: ModelContainer
    private let modelContext: ModelContext

    init() throws {
        container = try ModelContainerFactory.makeModelContainer(isStoredInMemoryOnly: true)
        modelContext = ModelContext(container)
    }

    @discardableResult
    private func insertCheck(
        of term: String, hoursAgo: Double, apps: [Int64], observationKey: String? = nil
    ) throws -> String {
        let query = try KeywordQuery.fetchOrInsert(term: term, storefront: "us", platform: .iphone, in: modelContext)
        let check = RankingCrawlRecord(
            keyword: term,
            storefront: "us",
            platform: .iphone,
            observedAt: testDate.addingTimeInterval(-hoursAgo * 3_600),
            source: .appStoreWeb,
            resultCount: apps.count,
            query: query
        )
        if let observationKey { check.observationKey = observationKey }
        modelContext.insert(check)
        for (index, appStoreID) in apps.enumerated() {
            try addRankedApp(
                position: index + 1, appStoreID: appStoreID, bundleID: nil, name: "App \(appStoreID)",
                sellerName: nil, to: check, in: modelContext
            )
        }
        return query.queryKey
    }

    @Test
    func theNewestCheckGivesTheFirstFiveAppsInTheirOrder() throws {
        let queryKey = try insertCheck(of: "meeting notes", hoursAgo: 1, apps: [11, 12, 13, 14, 15, 16, 17])
        try insertCheck(of: "meeting notes", hoursAgo: 30, apps: [99])
        modelContext.insert(StoreApp(
            appStoreID: 12, bundleID: nil, name: "App 12", sellerName: nil,
            iconURLString: "https://example.com/12.png", defaultPlatform: .iphone
        ))
        try modelContext.save()

        let results = try KeywordResearchResults.load(for: [queryKey], in: modelContext)

        let result = try #require(results[queryKey])
        #expect(result.checkedAt == testDate.addingTimeInterval(-3_600))
        #expect(result.topApps.map(\.appStoreID) == [11, 12, 13, 14, 15])
        #expect(result.topApps.map(\.name) == ["App 11", "App 12", "App 13", "App 14", "App 15"])
        #expect(result.topApps[1].iconURLString == "https://example.com/12.png")
        #expect(result.popularity == nil)
    }

    @Test
    func everyKeywordGetsItsOwnResults() throws {
        let first = try insertCheck(of: "meeting notes", hoursAgo: 1, apps: [11, 12])
        let second = try insertCheck(of: "ai notetaker", hoursAgo: 2, apps: [21])
        let withoutApps = try insertCheck(of: "a keyword nobody uses", hoursAgo: 3, apps: [])
        try modelContext.save()

        let results = try KeywordResearchResults.load(for: [first, second, withoutApps, "missing"], in: modelContext)

        #expect(results[first]?.topApps.map(\.appStoreID) == [11, 12])
        #expect(results[second]?.topApps.map(\.appStoreID) == [21])
        #expect(results[withoutApps]?.topApps == [])
        #expect(results[withoutApps]?.checkedAt != nil)
        #expect(results["missing"] == nil)
    }

    @Test
    func recoveredRecordsAreNoChecks() throws {
        let queryKey = try insertCheck(of: "meeting notes", hoursAgo: 5, apps: [11])
        try insertCheck(
            of: "meeting notes", hoursAgo: 1, apps: [99],
            observationKey: RankingCrawlRecord.trackedRecoveryObservationKeyPrefix + "meeting notes"
        )
        try modelContext.save()

        let result = try KeywordResearchResults.load(for: [queryKey], in: modelContext)[queryKey]

        #expect(result?.topApps.map(\.appStoreID) == [11])
    }

    @Test
    func popularityNeedsNoCheck() throws {
        let queryKey = KeywordQuery.makeQueryKey(term: "meeting notes", storefront: "us", platform: .iphone)
        let unknownKey = KeywordQuery.makeQueryKey(term: "unknown", storefront: "us", platform: .iphone)
        for (key, popularity) in [(queryKey, 64), (unknownKey, nil)] {
            modelContext.insert(KeywordDailyMetric(
                queryKey: key, keyword: key, storefront: "us", platform: .iphone,
                popularityScore: popularity, difficultyScore: nil, source: .appleAdsPopularity, updatedAt: testDate
            ))
        }
        try modelContext.save()

        let results = try KeywordResearchResults.load(for: [queryKey, unknownKey], in: modelContext)

        #expect(results == [queryKey: KeywordResearchResults(popularity: 64, popularityUpdatedAt: testDate)])
    }
}
