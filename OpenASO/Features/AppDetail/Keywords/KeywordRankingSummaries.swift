import Foundation

struct KeywordRankingCrawlSummary: Identifiable, Equatable, Sendable {
    let id: String
    let rank: Int?
    let searchedAt: Date
    let source: RankingSource
    let resultCount: Int
    let errorMessage: String?

    init(
        id: String,
        rank: Int?,
        searchedAt: Date,
        source: RankingSource,
        resultCount: Int,
        errorMessage: String? = nil
    ) {
        self.id = id
        self.rank = rank
        self.searchedAt = searchedAt
        self.source = source
        self.resultCount = resultCount
        self.errorMessage = errorMessage
    }

    init(_ snapshot: TrackedKeywordDailyRanking) {
        self.init(
            id: snapshot.snapshotKey,
            rank: snapshot.validRank,
            searchedAt: snapshot.searchedAt,
            source: snapshot.source,
            resultCount: snapshot.resultCount,
            errorMessage: snapshot.errorMessage
        )
    }

    init(_ crawl: RankingResultLists.Crawl, rank: Int?) {
        self.init(
            id: crawl.observationKey,
            rank: rank,
            searchedAt: crawl.observedAt,
            source: crawl.source,
            resultCount: crawl.resultCount
        )
    }
}

struct KeywordRankingAppSummary: Identifiable, Equatable, Sendable {
    let id: Int64
    let position: Int
    let appStoreID: Int64
    let bundleID: String?
    let name: String
    let subtitle: String?
    let sellerName: String?
    let iconURLString: String?

    init(
        position: Int,
        appStoreID: Int64,
        bundleID: String?,
        name: String,
        subtitle: String?,
        sellerName: String?,
        iconURLString: String? = nil
    ) {
        self.id = appStoreID
        self.position = position
        self.appStoreID = appStoreID
        self.bundleID = bundleID
        self.name = name
        self.subtitle = subtitle
        self.sellerName = sellerName
        self.iconURLString = iconURLString
    }

    init(_ result: TrackedKeywordRankedResult) {
        self.init(
            position: result.position,
            appStoreID: result.appStoreID,
            bundleID: result.bundleID,
            name: result.name,
            subtitle: result.subtitle,
            sellerName: result.sellerName
        )
    }

    init(_ app: RankedApp, iconURLString: String? = nil) {
        self.init(
            position: app.position,
            appStoreID: app.appStoreID,
            bundleID: app.bundleID,
            name: app.name,
            subtitle: app.subtitle,
            sellerName: app.sellerName,
            iconURLString: iconURLString
        )
    }
}
