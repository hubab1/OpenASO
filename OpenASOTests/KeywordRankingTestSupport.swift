import Foundation
import SwiftData
@testable import OpenASO

extension KeywordRankingCatalogRow {
    /// An app in a ranking list that is not in any store.
    static func sample(
        _ id: Int64, rank: Int, name: String? = nil, subtitle: String? = nil, languages: [String] = [],
        releaseDate: Date? = nil, screenshots: [String] = [], isFromSearch: Bool = false
    ) -> KeywordRankingCatalogRow {
        let name = name ?? "App \(id)"
        let storeApp = StoreApp(
            appStoreID: id, bundleID: nil, name: name, sellerName: "Developer \(id)", iconURLString: nil,
            supportedLanguageCodes: languages, releaseDate: releaseDate, defaultPlatform: .iphone
        )
        let metadata = AppStorefrontMetadata(
            appStoreID: id, storefront: "us", defaultPlatform: .iphone, name: name, subtitle: subtitle,
            source: isFromSearch ? .appStoreWebSearch : .appStoreWeb, storeApp: storeApp
        )
        return KeywordRankingCatalogRow(
            item: KeywordRankingListItem(
                id: id, position: rank, appStoreID: id, name: name, subtitle: subtitle, sellerName: nil
            ),
            storeApp: StoreAppDisplayValue(storeApp),
            storefrontMetadata: AppStorefrontMetadataDisplayValue(
                metadata,
                screenshots: screenshots.enumerated().map { makeListingScreenshot(sortOrder: $0, url: $1) }
            ),
            usMetadata: nil,
            latestRating: nil,
            newRatings: NewRatings(checks: [], calendar: RatingCalendar()),
            countryLanguageCode: "en-US"
        )
    }
}

extension KeywordRankingListLoader.Snapshot {
    static func sample(
        _ rows: [KeywordRankingCatalogRow], checkID: String = "check", tracked: Set<Int64> = [],
        includesScreenshots: Bool = false
    ) -> KeywordRankingListLoader.Snapshot {
        KeywordRankingListLoader.Snapshot(
            crawlKey: checkID, items: rows.map(\.item), rows: rows, trackedAppStoreIDs: tracked,
            includesScreenshots: includesScreenshots
        )
    }
}

extension KeywordRankingCrawlSummary {
    static func sample(
        _ id: String, checkedAt: Date = .now, rank: Int? = nil, resultCount: Int = 200,
        source: RankingSource = .appStoreWeb
    ) -> KeywordRankingCrawlSummary {
        KeywordRankingCrawlSummary(
            id: id, rank: rank, searchedAt: checkedAt, source: source, resultCount: resultCount,
            errorMessage: nil
        )
    }
}

extension ModelContext {
    /// Saves a check of "meeting notes" in the United States on the iPhone.
    /// - Parameter apps: By rank.
    @discardableResult
    func insertRankingCheck(
        _ apps: [(id: Int64, name: String)], checkedAt: Date = .now, resultCount: Int? = nil
    ) throws -> RankingCrawlRecord {
        let query = try KeywordQuery.fetchOrInsert(
            term: "meeting notes", storefront: "us", platform: .iphone, in: self
        )
        let check = RankingCrawlRecord(
            keyword: query.term, storefront: query.storefront, platform: query.platform, observedAt: checkedAt,
            source: .appStoreWeb, resultCount: resultCount ?? apps.count, query: query
        )
        insert(check)
        for (index, app) in apps.enumerated() {
            try addRankedApp(
                position: index + 1, appStoreID: app.id, bundleID: nil, name: app.name, sellerName: "Developer",
                to: check, in: self
            )
        }
        try save()
        return check
    }
}
