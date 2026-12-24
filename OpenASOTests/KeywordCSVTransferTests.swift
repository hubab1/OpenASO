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
    func keywordsHaveTheirLastRankAndMetrics() throws {
        let budget = try insertKeyword("budget", of: app, in: modelContext)
        budget.notes = "main"
        try insertRanks([12, 9, 4], of: budget)
        try insertMetrics(of: budget, popularity: 60, difficulty: nil)
        try insertRanks([5, nil], of: insertKeyword("savings", storefront: "de", of: app, in: modelContext))
        try insertKeyword("budget", platform: .ipad, of: app, in: modelContext)

        let export = try export().keywords(in: modelContext)
        let rows = rows(of: export)
        #expect(rows.map(\.["Keyword"]) == ["budget", "budget", "savings"])
        #expect(rows.map(\.["Platform"]) == ["ipad", "iphone", "iphone"])
        #expect(rows.map(\.["Ranking"]) == ["", "4", ""])
        #expect(rows.map(\.["Change"]) == ["", "5", ""])
        #expect(rows.map(\.["Status"]) == ["Not checked yet", "Ranked", "Not ranked"])
        #expect(rows.map(\.["Popularity"]) == ["", "60", ""])
        #expect(rows.map(\.["Difficulty"]) == ["", "", ""])
        #expect(rows.map { $0["Apps in Ranking"]?.isEmpty } == [true, false, false])
        #expect(rows.map(\.["Note"]) == ["", "main", ""])
        #expect(rows.map(\.["App Name"]) == Array(repeating: "Budget, Pro", count: 3))
        #expect(rows[2]["Store Domain"] == "de")
        #expect(rows[2]["Store"]?.contains("Germany") == true)
        #expect(rows.map { $0["Last Update"]?.isEmpty } == [true, false, false])
        #expect(export.contents == "3 keywords")
        #expect(!export.isEmpty)
    }

    @Test
    func theColumnsKeepTheirOrderAndStatusIsTheLast() throws {
        try insertRanks([1], of: insertKeyword("budget", of: app, in: modelContext))
        #expect(CSVTable.parse(try export().keywords(in: modelContext).csv).first == [
            "App Name", "App Id", "Platform", "Keyword", "Store Domain", "Store", "Note", "Last Update", "Ranking",
            "Change", "Popularity", "Difficulty", "Apps in Ranking", "Tags", "Status"
        ])
        #expect(CSVTable.parse(try export().rankingHistory(in: modelContext).csv).first == [
            "App Name", "App Id", "Platform", "Keyword", "Store Domain", "Store", "Observed At", "Ranking", "Change",
            "Period Change", "Popularity", "Difficulty", "Apps in Ranking", "Source", "Error", "Status"
        ])
    }

    @Test
    func theChangeIsEmptyWhenTheChecksComeFromDifferentLists() throws {
        try insertRanks(
            [18, 11], of: insertKeyword("budget", of: app, in: modelContext), sources: [.iTunesFallback, .appStoreWebFirst(12)]
        )
        #expect(rows(of: try export().keywords(in: modelContext)).map(\.["Change"]) == [""])
        let history = rows(of: try export().rankingHistory(in: modelContext))
        #expect(history.map(\.["Change"]) == ["", ""])
        #expect(history.map(\.["Source"]) == ["iTunesFallback", "appStoreWeb"])
    }

    @Test
    func historyHasEveryCheckOfThePeriodOldestFirst() throws {
        try insertRanks([30, 20, nil, 25], of: insertKeyword("budget", of: app, in: modelContext))
        try insertRanks([3], of: insertKeyword("new", of: app, in: modelContext))
        try insertKeyword("waiting", of: app, in: modelContext)

        let export = try export().rankingHistory(in: modelContext)
        let rows = rows(of: export)
        #expect(rows.map(\.["Keyword"]) == ["budget", "budget", "budget", "budget", "new"])
        #expect(rows.map(\.["Ranking"]) == ["30", "20", "", "25", "3"])
        #expect(rows.map(\.["Change"]) == ["", "+10", "", "", ""])
        #expect(rows.map(\.["Period Change"]) == ["", "+10", "", "+5", ""])
        #expect(rows.map(\.["Status"]) == ["Ranked", "Ranked", "Not ranked", "Ranked", "Ranked"])
        #expect(export.contents == "2 of 3 keywords, 5 checks")
    }

    @Test
    func theFirstCheckOfThePeriodKnowsTheCheckBeforeIt() throws {
        try insertRanks(Array(1...10).reversed(), of: insertKeyword("budget", of: app, in: modelContext))
        let rows = rows(of: try export().rankingHistory(in: modelContext))
        #expect(rows.count < 10)
        #expect(rows.map(\.["Change"]) == Array(repeating: "+1", count: rows.count))
        #expect(rows.first?["Period Change"] == "")
    }

    @Test
    func bothFilesFollowTheFiltersOfThePage() throws {
        let budget = try insertKeyword("budget", of: app, in: modelContext)
        try insertRanks([30, 20], of: budget)
        try insertMetrics(of: budget, popularity: 60, difficulty: 30)
        try insertRanks([8, 8], of: insertKeyword("savings", of: app, in: modelContext))
        try insertRanks([40, 50], of: insertKeyword("budget", storefront: "de", of: app, in: modelContext))
        try insertRanks([12, nil], of: insertKeyword("lost", of: app, in: modelContext))
        try insertRanks([nil, 30], of: insertKeyword("found", of: app, in: modelContext))
        let old = try insertKeyword("old", of: app, in: modelContext)
        try insertRanks([4, 2], of: old, latest: now.addingTimeInterval(-60 * 86_400))

        func exported(
            _ storefront: StorefrontFilter = .all, search: String = "", inHistory: Bool,
            _ change: (inout KeywordWorkspaceState) -> Void = { _ in }
        ) throws -> [String] {
            var state = KeywordWorkspaceState()
            state.period = .last30Days
            change(&state)
            let export = export(storefront: storefront, search: search, state: state)
            let file = try inHistory ? export.rankingHistory(in: modelContext) : export.keywords(in: modelContext)
            let names = rows(of: file).map { "\($0["Keyword"] ?? "") \($0["Store Domain"] ?? "")" }
            return names.reduce(into: []) { if $0.last != $1 { $0.append($1) } }
        }
        #expect(try exported(inHistory: true) == ["budget de", "budget us", "found us", "lost us", "savings us"])
        #expect(try exported(inHistory: false) == ["budget de", "budget us", "found us", "lost us", "old us", "savings us"])
        #expect(try exported(inHistory: true) { $0.period = .allTime }.contains("old us"))
        for inHistory in [true, false] {
            func keywords(
                _ storefront: StorefrontFilter = .all, search: String = "",
                _ change: (inout KeywordWorkspaceState) -> Void = { _ in }
            ) throws -> [String] { try exported(storefront, search: search, inHistory: inHistory, change) }

            #expect(try keywords(.storefront(code: "de", title: "Germany")) == ["budget de"])
            #expect(try keywords(search: " SAV ") == ["savings us"])
            #expect(try keywords { $0.change = KeywordChangeFilter(change: .up, since: .period) } == ["budget us"])
            #expect(try keywords { $0.change = KeywordChangeFilter(change: .droppedOut, since: .lastCheck) } == ["lost us"])
            #expect(try keywords { $0.popularity = NumberRange(50...100) } == ["budget us"])
            #expect(try keywords { $0.rank = .range(NumberRange(5...10)) } == ["savings us"])
            #expect(try keywords { $0.rank = .notRanked } == ["lost us"])
            #expect(try keywords { $0.selectedPlatformFilter = .platform(.mac) }.isEmpty)
        }
        #expect(try export(search: "budget").keywords(in: modelContext).contents == "2 of 6 keywords")
    }

    @Test
    func aFileWithoutRowsSaysWhy() throws {
        #expect(try export().keywords(in: modelContext).isEmpty)
        #expect(try export().keywords(in: modelContext).emptyText == "This app has no keywords yet.")

        try insertKeyword("budget", of: app, in: modelContext)
        let search = try export(search: "x").keywords(in: modelContext)
        #expect(search.isEmpty)
        #expect(search.emptyText == "No keyword matches the country, search and filters of the page.")
        let history = try export().rankingHistory(in: modelContext)
        #expect(history.isEmpty)
        #expect(history.emptyText == "These keywords were not checked in the chosen period.")
    }

    @Test
    func theNameSaysWhatThePageWasLimitedTo() {
        func name(
            _ file: AppDetailTransfer.File, _ app: String = "Granola - AI Meeting Notes", country: String? = nil,
            device: PlatformFilter = .all
        ) -> String { file.name(appName: app, country: country, device: device, period: .last30Days) }

        #expect(name(.keywords) == "granola-keywords.csv")
        #expect(name(.keywords, country: "de") == "granola-keywords-germany.csv")
        #expect(name(.keywords, country: "us", device: .platform(.ipad)) == "granola-keywords-united-states-ipad.csv")
        #expect(name(.rankingHistory) == "granola-ranking-history-last-30-days.csv")
        #expect(name(.keywords, "手帳/2027") == "手帳-2027-keywords.csv")
        #expect(name(.keywords, "") == "keywords.csv")
    }

    // MARK: - Helpers

    private func export(
        storefront: StorefrontFilter = .all, search: String = "", state: KeywordWorkspaceState = .init()
    ) -> KeywordCSVExport {
        KeywordCSVExport(
            appStoreID: 1, appName: "Budget, Pro", storefront: storefront, searchText: search, state: state
        )
    }

    /// One check a day, the last one at `latest`.
    private func insertRanks(
        _ ranks: [Int?], of track: TrackedAppKeyword, sources: [RankingSource] = [], latest: Date? = nil
    ) throws {
        for (index, rank) in ranks.enumerated() {
            let otherApps = (0..<(rank ?? 21) - 1).map { Int64(1_000 + $0) }
            try insertSearch(
                for: track,
                at: (latest ?? now).addingTimeInterval(TimeInterval(index + 1 - ranks.count) * 86_400),
                apps: rank == nil ? otherApps : otherApps + [1],
                source: sources.isEmpty ? .appStoreWeb : sources[index],
                in: modelContext
            )
        }
    }

    private func insertMetrics(of track: TrackedAppKeyword, popularity: Int?, difficulty: Int?) throws {
        modelContext.insert(KeywordDailyMetric(
            queryKey: track.queryKey, keyword: track.term, storefront: track.storefront, platform: track.platform,
            popularityScore: popularity, difficultyScore: difficulty, source: .appleAdsPopularity
        ))
    }

    private func rows(of export: CSVExport) -> [[String: String]] {
        let table = CSVTable.parse(export.csv)
        guard let headers = table.first else { return [] }
        return table.dropFirst().map { Dictionary(zip(headers, $0)) { first, _ in first } }
    }
}
