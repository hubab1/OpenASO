import Foundation
import SwiftData
import Testing
@testable import OpenASO

/// A keyword as the keyword page shows it. `ranks` is one search a day, the
/// last one on `latestSearch`.
@MainActor
func makeKeywordRow(
    _ term: String,
    appStoreID: Int64 = 1,
    storefront: String = "us",
    platform: AppPlatform = .iphone,
    ranks: [Int?] = [],
    latestSearch: Date = Date(timeIntervalSince1970: 2_000_000_000),
    popularity: Int? = nil,
    difficulty: Int? = nil,
    notes: String = ""
) -> KeywordWorkspaceRow {
    let track = TrackedAppKeyword(
        term: term,
        storefront: storefront,
        platform: platform,
        trackedApp: makeTrackedApp(appStoreID),
        query: KeywordQuery(term: term, storefront: storefront, platform: platform)
    )
    track.notes = notes
    return KeywordWorkspaceRow(
        track: KeywordTrackSnapshot(track),
        storefront: StorefrontCatalog.definitionsByCode[storefront],
        metrics: KeywordMetricsSnapshot(
            popularityScore: popularity, difficultyScore: difficulty, updatedAt: latestSearch, notes: nil
        ),
        history: ranks.enumerated().map { index, rank in
            KeywordRankingCrawlSummary(
                id: "\(track.identityKey)-\(index)",
                rank: rank,
                searchedAt: latestSearch.addingTimeInterval(TimeInterval(index + 1 - ranks.count) * 86_400),
                source: .appStoreWeb,
                resultCount: 200
            )
        },
        rankingApps: []
    )
}

func makeTrackedApp(_ appStoreID: Int64, name: String? = nil, sidebarSortOrder: Int = 0) -> TrackedApp {
    let app = TrackedApp(
        appStoreID: appStoreID,
        bundleID: "com.example.\(appStoreID)",
        name: name ?? "App \(appStoreID)",
        sellerName: "Example",
        defaultPlatform: .iphone
    )
    app.sidebarSortOrder = sidebarSortOrder
    return app
}

/// Tracks a keyword with its query. The caller saves.
@discardableResult
func insertKeyword(
    _ term: String, storefront: String = "us", platform: AppPlatform = .iphone,
    of app: TrackedApp, in modelContext: ModelContext
) throws -> TrackedAppKeyword {
    let tracks = try TrackedKeywordWriter.add(
        [.init(term: term, storefront: storefront, platform: platform)], toApp: app.appStoreID, in: modelContext
    )
    return try #require(tracks.first)
}

/// Stores a search and the apps it found, best rank first.
@discardableResult
func insertSearch(
    for track: TrackedAppKeyword, at date: Date, apps appStoreIDs: [Int64], in modelContext: ModelContext
) throws -> RankingCrawlRecord {
    let crawl = RankingCrawlRecord(
        keyword: track.term,
        storefront: track.storefront,
        platform: track.platform,
        observedAt: date,
        source: .appStoreWeb,
        resultCount: appStoreIDs.count
    )
    modelContext.insert(crawl)
    let apps = appStoreIDs.enumerated().map { index, id in
        RankedApp(
            position: index + 1, appStoreID: id, bundleID: "com.example.\(id)", name: "App \(id)",
            subtitle: nil, sellerName: "Example"
        )
    }
    try RankingResultStore.replaceList(of: crawl, with: apps, in: modelContext)
    return crawl
}

/// Waits for something that happens in another task.
@MainActor
func eventually(
    _ comment: Comment? = nil, sourceLocation: SourceLocation = #_sourceLocation, _ condition: () -> Bool
) async throws {
    let deadline = ContinuousClock.now + .seconds(20)
    while !condition() {
        try #require(ContinuousClock.now < deadline, comment, sourceLocation: sourceLocation)
        try await Task.sleep(for: .milliseconds(10))
    }
}
