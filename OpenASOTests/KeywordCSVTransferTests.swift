import Foundation
import SwiftData
import Testing
@testable import OpenASO

struct KeywordCSVExportTests {
    private let modelContext: ModelContext
    private let app = makeTrackedApp(1, name: "Budget, Pro")
    private let now = Date.now

    init() throws {
        modelContext = ModelContext(try ModelContainerFactory.makeModelContainer(isStoredInMemoryOnly: true))
        modelContext.insert(app)
    }

    @Test
    func keywordsHaveTheirLatestRankAndMetrics() throws {
        let budget = try insertKeyword("budget", of: app, in: modelContext)
        budget.notes = "main"
        try insertRanks([12, 9, 4], of: budget)
        try insertMetrics(of: budget, popularity: 60, difficulty: nil)
        try insertRanks([5, nil], of: insertKeyword("savings", storefront: "de", of: app, in: modelContext))
        try insertKeyword("budget", platform: .ipad, of: app, in: modelContext)

        var state = KeywordWorkspaceState()
        let rows = try TrackedKeywordCSVFormat.decode(try export(state: state).keywords(in: modelContext))
        #expect(rows.map(\.keyword) == ["budget", "budget", "savings"])
        #expect(rows.map(\.platform) == ["ipad", "iphone", "iphone"])
        #expect(rows.map(\.ranking) == ["1000", "4", "1000"])
        #expect(rows.map(\.change) == ["0", "5", "0"])
        #expect(rows.map(\.popularity) == ["", "60", ""])
        #expect(rows.map(\.difficulty) == ["", "", ""])
        #expect(rows.map(\.appsInRanking) == ["0", "200", "200"])
        #expect(rows.map(\.note) == ["", "main", ""])
        #expect(rows.map(\.appName) == Array(repeating: "Budget, Pro", count: 3))
        #expect(rows[2].storeDomain == "de")
        #expect(rows[2].store.contains("Germany"))
        #expect(rows[0].lastUpdate.isEmpty)
        #expect(!rows[1].lastUpdate.isEmpty)

        state.selectedPlatformFilter = .platform(.ipad)
        #expect(try TrackedKeywordCSVFormat.decode(try export(state: state).keywords(in: modelContext)).count == 1)
    }

    /// A keyword can contain the characters between the parts of a key.
    @Test
    func keywordsWhoseKeysBeginTheSameHaveTheirOwnRanks() throws {
        try insertKeyword("budget", of: app, in: modelContext)
        try insertRanks([3, 1], of: insertKeyword("budget::us::iphone::planner", of: app, in: modelContext))
        let rows = try TrackedKeywordCSVFormat.decode(try export().keywords(in: modelContext))
        #expect(rows.first { $0.keyword == "budget" }?.ranking == "1000")
        #expect(rows.first { $0.keyword != "budget" }?.ranking == "1")
    }

    /// Earlier versions imported any number from a file.
    @Test
    func ranksThatCannotBeRightAreMissing() throws {
        try insertRanks([5, .min, 1], of: insertKeyword("budget", of: app, in: modelContext))
        let row = try #require(try TrackedKeywordCSVFormat.decode(try export().keywords(in: modelContext)).first)
        #expect(row.ranking == "1")
        #expect(row.change == "0")
        let history = historyRows(try export().rankingHistory(in: modelContext))
        #expect(history.map { $0["Ranking"] } == ["5", "1000", "1"])
        #expect(history.map { $0["Change"] } == ["0", "0", "0"])
    }

    @Test
    func historyHasEveryDayOfThePeriodOldestFirst() throws {
        try insertRanks([30, 20, nil, 25], of: insertKeyword("budget", of: app, in: modelContext))
        // Without a second search there is no history.
        try insertRanks([3], of: insertKeyword("new", of: app, in: modelContext))

        let rows = try historyRows(export().rankingHistory(in: modelContext))
        #expect(rows.map(\.["Ranking"]) == ["30", "20", "1000", "25"])
        #expect(rows.map(\.["Change"]) == ["0", "+10", "0", "0"])
        #expect(rows.map(\.["Period Change"]) == ["0", "+10", "0", "+5"])
    }

    @Test
    func historyFollowsTheFiltersOfThePage() throws {
        let budget = try insertKeyword("budget", of: app, in: modelContext)
        try insertRanks([30, 20], of: budget)
        try insertMetrics(of: budget, popularity: 60, difficulty: 30)
        try insertRanks([8, 8], of: insertKeyword("savings", of: app, in: modelContext))
        try insertRanks([40, 50], of: insertKeyword("budget", storefront: "de", of: app, in: modelContext))
        let old = try insertKeyword("old", of: app, in: modelContext)
        try insertRanks([4, 2], of: old, latest: now.addingTimeInterval(-60 * 86_400))

        func keywords(
            _ storefront: StorefrontFilter = .all, search: String = "", _ change: (inout KeywordWorkspaceState) -> Void = { _ in }
        ) throws -> [String] {
            var state = KeywordWorkspaceState()
            state.period = .last30Days
            change(&state)
            let csv = try export(storefront: storefront, search: search, state: state).rankingHistory(in: modelContext)
            var names = historyRows(csv).map { "\($0["Keyword"] ?? "") \($0["Store Domain"] ?? "")" }
            names = names.reduce(into: []) { if $0.last != $1 { $0.append($1) } }
            return names
        }
        #expect(try keywords() == ["budget de", "budget us", "savings us"])
        #expect(try keywords(.storefront(code: "de", title: "Germany")) == ["budget de"])
        #expect(try keywords(search: " SAV ") == ["savings us"])
        #expect(try keywords { $0.period = .allTime } == ["budget de", "budget us", "old us", "savings us"])
        #expect(try keywords { $0.change = KeywordChangeFilter(change: .up, since: .period) } == ["budget us"])
        #expect(try keywords { $0.popularity = NumberRange(50...100) } == ["budget us"])
        #expect(try keywords { $0.rank = .range(NumberRange(1...10)) } == ["savings us"])
        #expect(try keywords { $0.selectedPlatformFilter = .platform(.mac) }.isEmpty)
    }

    @Test
    func historyHasKeywordsThatLostOrGotTheirRank() throws {
        try insertRanks([12, nil], of: insertKeyword("lost", of: app, in: modelContext))
        try insertRanks([nil, 30], of: insertKeyword("found", of: app, in: modelContext))
        try insertRanks([5, 4], of: insertKeyword("steady", of: app, in: modelContext))

        func keywords(_ change: (inout KeywordWorkspaceState) -> Void = { _ in }) throws -> Set<String> {
            var state = KeywordWorkspaceState()
            change(&state)
            return Set(historyRows(try export(state: state).rankingHistory(in: modelContext)).compactMap { $0["Keyword"] })
        }
        #expect(try keywords() == ["lost", "found", "steady"])
        #expect(try keywords { $0.rank = .notRanked } == ["lost"])
        #expect(try keywords { $0.change = KeywordChangeFilter(change: .droppedOut, since: .lastCheck) } == ["lost"])
        #expect(try keywords { $0.change = KeywordChangeFilter(change: .new, since: .period) } == ["found"])
        #expect(try keywords { $0.rank = .allRanks } == ["found", "steady"])
        #expect(try keywords { $0.rank = .notChecked }.isEmpty)
    }

    // MARK: - Helpers

    private func export(
        storefront: StorefrontFilter = .all, search: String = "", state: KeywordWorkspaceState = .init()
    ) -> KeywordCSVExport {
        KeywordCSVExport(
            appStoreID: 1, appName: "Budget, Pro", storefront: storefront, searchText: search, state: state
        )
    }

    /// One search a day, the last one at `latest`.
    private func insertRanks(_ ranks: [Int?], of track: TrackedAppKeyword, latest: Date? = nil) throws {
        for (index, rank) in ranks.enumerated() {
            modelContext.insert(TrackedKeywordDailyRanking(
                rank: rank,
                searchedAt: (latest ?? now).addingTimeInterval(TimeInterval(index + 1 - ranks.count) * 86_400),
                source: .appStoreWeb,
                resultCount: 200,
                keywordTrack: track
            ))
        }
    }

    private func insertMetrics(of track: TrackedAppKeyword, popularity: Int?, difficulty: Int?) throws {
        modelContext.insert(KeywordDailyMetric(
            queryKey: track.queryKey, keyword: track.term, storefront: track.storefront, platform: track.platform,
            popularityScore: popularity, difficultyScore: difficulty, source: .appleAdsPopularity
        ))
    }

    private func historyRows(_ csv: String) -> [[String: String]] {
        let table = CSVTable.parse(csv)
        guard let headers = table.first else { return [] }
        return table.dropFirst().map { Dictionary(zip(headers, $0)) { first, _ in first } }
    }
}

struct KeywordCSVImportTests {
    private let modelContext: ModelContext
    private let app = makeTrackedApp(1, name: "Old Name")

    init() throws {
        modelContext = ModelContext(try ModelContainerFactory.makeModelContainer(isStoredInMemoryOnly: true))
        modelContext.insert(app)
        try insertKeyword("budget", of: app, in: modelContext)
        try modelContext.save()
    }

    @Test
    func importCountsWhatItAddsAndSkips() throws {
        let result = try importCSV("""
        App Name,App Id,Platform,Keyword,Store Domain,Note,Last Update,Ranking,Popularity,Difficulty,Apps in Ranking
        ,,iphone,budget,us,,,,,,
        ,,,Savings,US,first,2026-05-04 10:00:00 +0000,7,55,20,180
        ,,iphone,savings,us,second,,,,,
        ,,ipad,savings,us,,2026-05-04 10:00:00 +0000,1000,,,
        ,abc,iphone,broken,us,,,,,,
        New App,42,mac,photo,de,,,,,,
        New App,42,mac,photos,de,,,,,,
        """)

        #expect(result.summary.insertedCount == 4)
        #expect(result.summary.skippedExistingCount == 1)
        #expect(result.summary.skippedDuplicateCount == 1)
        #expect(result.summary.skippedInvalidCount == 1)
        #expect(result.summary.createdAppCount == 1)
        #expect(result.summary.importedAppIDs == [1, 42])
        #expect(result.createdAppPlatforms == [.mac])
        #expect(result.addedKeywords.map(\.app.appStoreID) == [1, 42])
        #expect(result.addedKeywords.map(\.app.name) == ["Old Name", "New App"])
        #expect(result.addedKeywords.map(\.identityKeys.count) == [2, 2])

        let tracks = try modelContext.fetch(FetchDescriptor<TrackedAppKeyword>())
        let savings = try #require(tracks.first { $0.term.lowercased() == "savings" && $0.platform == .iphone })
        #expect(savings.notes == "first")
        #expect(savings.rankingAppCount == 180)
        #expect(savings.lastRefreshAt != nil)

        let ranks = try modelContext.fetch(FetchDescriptor<TrackedKeywordDailyRanking>())
        #expect(ranks.first { $0.trackIdentityKey == savings.identityKey }?.rank == 7)
        // 1000 stands for "not among the results".
        #expect(ranks.count == 2)
        #expect(ranks.count { $0.rank == nil } == 1)

        let metrics = try modelContext.fetch(FetchDescriptor<KeywordDailyMetric>())
        #expect(metrics.map(\.popularityScore) == [55])
        #expect(metrics.map(\.difficultyScore) == [20])
        #expect(metrics.first?.updatedAt == .distantPast)
    }

    @Test
    func numbersThatCannotBeRightAreLeftOut() throws {
        let smallest = String(Int.min)
        try importCSV("""
        Keyword,Store Domain,Last Update,Ranking,Popularity,Difficulty,Apps in Ranking
        negative,us,2026-05-04 10:00:00 +0000,\(smallest),\(smallest),-1,\(smallest)
        zero,us,2026-05-04 10:00:00 +0000,0,0,0,0
        largest,us,2026-05-04 10:00:00 +0000,\(Int.max),,,\(Int.max)
        """)

        let tracks = try modelContext.fetch(FetchDescriptor<TrackedAppKeyword>())
        let counts = Dictionary(uniqueKeysWithValues: tracks.map { ($0.term, $0.rankingAppCount) })
        #expect(counts == ["budget": nil, "negative": nil, "zero": 0, "largest": .max])
        #expect(try modelContext.fetch(FetchDescriptor<TrackedKeywordDailyRanking>()).map(\.rank) == [nil, nil, nil])
        #expect(try modelContext.fetch(FetchDescriptor<KeywordDailyMetric>()).map(\.popularityScore) == [0])

        // The page counts with them.
        let rows = try KeywordWorkspaceLoader.load(appStoreID: 1, in: modelContext).rows
        #expect(rows.first { $0.track.term == "largest" }?.remainingRankingAppCount == .max)
    }

    @Test
    func newAppsGoToTheEndOfTheSidebarAndTheLastNameWins() throws {
        app.sidebarSortOrder = 4
        let result = try importCSV("""
        App Name,App Id,Keyword,Store Domain
        First,42,photo,us
        Second,42,photos,us
        New Name,1,savings,us
        ,43,video,us
        """)

        let apps = try modelContext.fetch(FetchDescriptor<TrackedApp>(sortBy: [SortDescriptor(\.sidebarSortOrder)]))
        #expect(apps.map(\.appStoreID) == [1, 42, 43])
        #expect(apps.map(\.sidebarSortOrder) == [4, 5, 6])
        #expect(apps.map(\.name) == ["New Name", "Second", "App ID 43"])
        #expect(result.createdAppPlatforms == [.iphone, .iphone])
    }

    /// Apps share their searches, so rows of several apps can describe the
    /// same one, also when the file does not keep the rows of an app together.
    @Test
    func theFirstRowOfASearchDecidesItsSpellingAndTheLastOneItsMetrics() throws {
        let result = try importCSV("""
        App Id,Keyword,Store Domain,Popularity,Difficulty
        1,savings,us,30,
        42,Photo,us,40,10
        1,photo,us,50,
        42,PHOTO,us,60,60
        43,photo,us,,
        """)
        #expect(result.summary.insertedCount == 4)
        #expect(result.summary.skippedDuplicateCount == 1)
        #expect(result.addedKeywords.map(\.app.appStoreID) == [1, 42, 43])

        let query = try modelContext.fetch(FetchDescriptor<KeywordQuery>()).first { $0.term.lowercased() == "photo" }
        #expect(query?.term == "Photo")
        let metrics = try modelContext.fetch(FetchDescriptor<KeywordDailyMetric>()).first { $0.queryKey == query?.queryKey }
        #expect(metrics?.popularityScore == 50)
        #expect(metrics?.difficultyScore == nil)
    }

    @Test
    func anImportOfKnownKeywordsChangesNothing() throws {
        let result = try importCSV("App Name,Keyword,Store Domain\nOther Name,budget,us\n")
        #expect(result.summary.insertedCount == 0)
        #expect(result.summary.skippedExistingCount == 1)
        #expect(result.addedKeywords.isEmpty)
        #expect(app.name == "Old Name")
        #expect(!modelContext.hasChanges)
    }

    @Test
    func anExportCanBeImportedAgain() throws {
        let track = try #require(try modelContext.fetch(FetchDescriptor<TrackedAppKeyword>()).first)
        track.notes = "a note, with a comma"
        modelContext.insert(TrackedKeywordDailyRanking(
            rank: 5, searchedAt: .now, source: .appStoreWeb, resultCount: 150, keywordTrack: track
        ))
        let csv = try KeywordCSVExport(
            appStoreID: 1, appName: app.name, storefront: .all, searchText: "", state: .init()
        ).keywords(in: modelContext)

        let copy = ModelContext(try ModelContainerFactory.makeModelContainer(isStoredInMemoryOnly: true))
        let result = try importCSV(csv, into: copy)
        #expect(result.summary.insertedCount == 1)
        #expect(result.summary.createdAppCount == 1)
        let imported = try #require(try copy.fetch(FetchDescriptor<TrackedAppKeyword>()).first)
        #expect(imported.identityKey == track.identityKey)
        #expect(imported.notes == track.notes)
        #expect(try copy.fetch(FetchDescriptor<TrackedKeywordDailyRanking>()).map(\.rank) == [5])
    }

    @discardableResult
    private func importCSV(_ csv: String, into modelContext: ModelContext? = nil) throws -> KeywordCSVImport.Result {
        let modelContext = modelContext ?? self.modelContext
        let result = try KeywordCSVImport(
            appStoreID: 1, platform: .iphone, appCatalogService: AppCatalogService(appResolver: NoResolver())
        ).add(TrackedKeywordCSVFormat.decode(csv), in: modelContext)
        if modelContext.hasChanges { try modelContext.save() }
        return result
    }
}

private struct NoResolver: AppResolver {
    func resolve(appStoreID: Int64, storefrontCode: String) async throws -> ResolvedApp {
        throw OpenASOError.appNotFound
    }

    func searchApps(named query: String, storefrontCode: String, limit: Int) async throws -> [ResolvedApp] { [] }
}
