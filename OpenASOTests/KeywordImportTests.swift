import Foundation
import SwiftData
import Testing
@testable import OpenASO

struct KeywordImportTests {
    private let modelStore: BackgroundModelStore
    private let modelContext: ModelContext
    private let choices = KeywordImportPlan.Choices(appStoreID: 1, platform: .iphone)

    init() throws {
        let container = try ModelContainerFactory.makeModelContainer(isStoredInMemoryOnly: true)
        modelStore = BackgroundModelStore(modelContainer: container)
        modelContext = ModelContext(container)
        let app = makeTrackedApp(1, name: "Budget", sidebarSortOrder: 4)
        modelContext.insert(app)
        try insertKeyword("budget", of: app, in: modelContext).notes = "old"
        try insertKeyword("saving", of: app, in: modelContext)
        try modelContext.save()
    }

    // MARK: - Plan

    @Test
    func thePlanCountsWhatWillHappen() throws {
        let plan = try plan("""
        App Name,App Id,Device,Keyword,Country,Note
        ,,iPhone,budget,us,
        ,,,Money,US,first
        ,,iPhone,money,us,second
        New App,42,Mac,photo,Germany,
        New App,42,Mac,photos,fr,
        """)

        #expect(plan.title == "4 keywords for 2 apps in 3 countries")
        #expect(plan.details == ["1 is already tracked.", "1 row repeats a keyword and is left out."])
        #expect(plan.actionTitle == "Import 3 Keywords")
        #expect(plan.namedApps.map(\.name) == ["Budget", "New App"])
        #expect(plan.namedApps.map(\.isTracked) == [true, false])
        #expect(plan.apps.map(\.newKeywords.count) == [1, 2])
        #expect(plan.apps[0].newKeywords.first?.candidate.notes == "first")
    }

    @Test
    func aFileForTheOpenAppNamesNoApp() throws {
        #expect(try plan("Keyword,Country\nmoney,us\n").namedApps.isEmpty)
        #expect(try plan("Keyword,Country,App Id\nmoney,us,1\n").namedApps.isEmpty)
        #expect(try plan("Keyword,Country,App Id\nmoney,us,42\n").namedApps.map(\.name) == ["App ID 42"])
    }

    @Test
    func theChosenCountriesApplyToAFileWithoutAny() throws {
        var choices = choices
        choices.countries = ["us", "de"]
        choices.platform = .mac
        let plan = try plan("budget\nmoney\n", choices)
        #expect(plan.title == "4 keywords in 2 countries")
        #expect(plan.apps[0].newKeywords.map(\.candidate.platform) == Array(repeating: .mac, count: 4))
    }

    @Test
    func knownKeywordsLeaveNothingToImport() throws {
        let plan = try plan("Keyword,Country\nbudget,us\nsaving,us\n")
        #expect(plan.details == ["All of them are already tracked."])
        #expect(plan.actionTitle == nil)
        #expect(!plan.changesSomething(updatesNotes: true))
    }

    @Test
    func onlyNotesWithAnotherTextAreDifferent() throws {
        let plan = try plan("""
        Keyword,Country,Note
        budget,us,new
        saving,us,
        """)
        #expect(plan.changedNotes.map(\.new) == ["new"])
        #expect(plan.changedNotesText == "1 note in this file is different.")
        #expect(plan.actionTitle == "Update 1 Note")
        #expect(plan.changesSomething(updatesNotes: true))
        #expect(!plan.changesSomething(updatesNotes: false))
        #expect(try self.plan("Keyword,Country,Note\nbudget,us, old \n").changedNotes.isEmpty)
        #expect(try self.plan("Keyword,Country,Note\nbudget,us,\n").changedNotes.isEmpty)
    }

    @Test
    func moreKeywordsThanTheLimitAreRefusedBeforeTheyAreCounted() throws {
        var choices = choices
        choices.countries = Set(StorefrontCatalog.definitions.map(\.code))
        let text = (1...1_000).map { "keyword \($0)" }.joined(separator: "\n")
        #expect(throws: KeywordImportError.tooManyKeywords) { try plan(text, choices) }
    }

    // MARK: - Import

    @Test
    func ranksOfTheFileKeepTheirDayAndTheirStatus() async throws {
        let plan = try plan("""
        Keyword,Country,Last Update,Ranking,Apps in Ranking,Status
        ranked,us,2026-05-04 10:00:00 +0000,7,180,Ranked
        lost,us,2026-05-04 10:00:00 +0000,,180,Not ranked
        old lost,us,2026-05-04 10:00:00 +0000,1000,180,
        waiting,us,,,,Not checked yet
        undated,us,,7,,
        tomorrow,us,2999-05-04 10:00:00 +0000,7,,
        """)
        _ = try await importer.run(plan, updatesNotes: false)

        let rows = try KeywordWorkspaceLoader.load(appStoreID: 1, in: context()).rows
        func check(_ term: String) -> KeywordRankingCrawlSummary? { rows.first { $0.track.term == term }?.latestSnapshot }
        let day = try #require(CSVTable.date(from: "2026-05-04 10:00:00 +0000"))
        #expect(check("ranked")?.rank == 7)
        #expect(check("ranked")?.searchedAt == day)
        #expect(check("ranked")?.source == .importedFile)
        #expect(check("lost")?.searchedAt == day)
        #expect(check("lost")?.rank == nil)
        #expect(check("old lost")?.searchedAt == day)
        #expect(check("old lost")?.rank == nil)
        for term in ["waiting", "undated", "tomorrow"] { #expect(check(term) == nil) }
        // The daily refresh would skip keywords that seem to be fresh.
        #expect(try keywords().allSatisfy { $0.lastRefreshAt == nil })
    }

    @Test
    func numbersThatCannotBeRightAreLeftOut() async throws {
        _ = try await importer.run(try plan("""
        Keyword,Country,Last Update,Ranking,Popularity,Difficulty,Apps in Ranking
        negative,us,2026-05-04 10:00:00 +0000,\(Int.min),\(Int.min),-1,\(Int.min)
        zero,us,2026-05-04 10:00:00 +0000,0,0,0,0
        largest,us,2026-05-04 10:00:00 +0000,\(Int.max),101,,\(Int.max)
        decimal,us,2026-05-04 10:00:00 +0000,7.0,55.0,,180.0
        """), updatesNotes: false)

        let rows = try KeywordWorkspaceLoader.load(appStoreID: 1, in: context()).rows
        let imported = Dictionary(uniqueKeysWithValues: rows.map { ($0.track.term, $0) })
        #expect(["negative", "zero", "largest", "decimal"].map { imported[$0]?.currentRank } == [nil, nil, nil, 7])
        #expect(imported["decimal"]?.latestSnapshot?.resultCount == 180)
        #expect(imported["negative"]?.latestSnapshot?.resultCount == 0)
        #expect(imported["largest"]?.remainingRankingAppCount == .max)
        #expect(try popularities() == ["zero": 0, "decimal": 55])
    }

    @Test
    func anImportedRankIsNotComparedWithAnotherCheck() async throws {
        let file = "Keyword,Country,Last Update,Ranking\nmoney,us,2026-05-04 10:00:00 +0000,7\n"
        _ = try await importer.run(try plan(file), updatesNotes: false)
        let context = context()
        let money = try #require(try context.fetch(FetchDescriptor<TrackedAppKeyword>()).first { $0.term == "money" })
        try insertSearch(for: money, at: .now, apps: [2, 3, 1], in: context)
        try context.save()

        #expect(try KeywordWorkspaceLoader.load(appStoreID: 1, in: context).rows.first { $0.id == money.identityKey }?.currentRank == 3)
        var state = KeywordWorkspaceState()
        state.period = .allTime
        let history = try KeywordCSVExport(
            appStoreID: 1, appName: "Budget", storefront: .all, searchText: "money", state: state
        ).rankingHistory(in: context)
        let cells = CSVTable.parse(history.csv).dropFirst()
        #expect(cells.map { $0[7] } == ["7", "3"])
        #expect(cells.map { $0[8] } == ["", ""])
        #expect(cells.map { $0[13] } == ["importedFile", "appStoreWeb"])
    }

    @Test
    func newAppsGoToTheEndOfTheSidebarAndTrackedAppsKeepTheirName() async throws {
        let record = try await importer.run(try plan("""
        App Name,App Id,Keyword,Country
        First,42,photo,us
        Other Name,1,money,us
        ,43,video,us
        """), updatesNotes: false)

        let apps = try context().fetch(FetchDescriptor<TrackedApp>(sortBy: [SortDescriptor(\.sidebarSortOrder)]))
        #expect(apps.map(\.appStoreID) == [1, 42, 43])
        #expect(apps.map(\.sidebarSortOrder) == [4, 5, 6])
        #expect(apps.map(\.name) == ["Budget", "First", "App ID 43"])
        #expect(record.apps.map(\.id) == [42, 43])
        #expect(record.keywords.map(\.app.appStoreID) == [1, 42, 43])
        #expect(record.message == "3 keywords imported. Ranks are being checked.")
    }

    @Test
    func notesChangeOnlyWhenAskedFor() async throws {
        let plan = try plan("Keyword,Country,Note\nbudget,us,new\nsaving,us,\n")
        #expect(try await importer.run(plan, updatesNotes: false).isEmpty)
        #expect(try notes() == ["budget": "old", "saving": ""])

        let record = try await importer.run(plan, updatesNotes: true)
        #expect(record.message == "1 note updated")
        #expect(try notes() == ["budget": "new", "saving": ""])
        try await importer.takeBack(record)
        #expect(try notes() == ["budget": "old", "saving": ""])
    }

    @Test
    func takingBackRemovesExactlyWhatCameIn() async throws {
        let context = context()
        context.insert(KeywordDailyMetric(
            queryKey: KeywordQuery.makeQueryKey(term: "known", storefront: "us", platform: .iphone),
            keyword: "known", storefront: "us", platform: .iphone, popularityScore: 60, difficultyScore: 30,
            source: .appleAdsPopularity
        ))
        try context.save()
        let record = try await importer.run(try plan("""
        App Id,Keyword,Country,Note,Popularity,Last Update,Ranking
        ,budget,us,new,,,
        ,known,us,,5,2026-05-04 10:00:00 +0000,7
        ,money,us,,55,2026-05-04 10:00:00 +0000,7
        42,photo,us,,,,
        43,video,us,,,,
        """), updatesNotes: true)
        #expect(record.message == "4 keywords imported, 1 note updated. Ranks are being checked.")
        #expect(try popularities() == ["known": 60, "money": 55])
        let money = try self.context().fetch(FetchDescriptor<KeywordDailyMetric>()).first { $0.keyword == "money" }
        #expect(money?.updatedAt == CSVTable.date(from: "2026-05-04 10:00:00 +0000"))

        // A person added a keyword to one of the new apps in the meantime.
        _ = try await modelStore.write { modelContext in
            try TrackedKeywordWriter.add(
                [.init(term: "own", storefront: "us", platform: .iphone)], toApp: 43, in: modelContext
            ).count
        }
        #expect(try await importer.takeBack(record) == [42])
        #expect(try keywords().map(\.term) == ["budget", "own", "saving"])
        #expect(try notes()["budget"] == "old")
        #expect(try popularities() == ["known": 60])
        #expect(try self.context().fetchCount(FetchDescriptor<TrackedKeywordDailyRanking>()) == 0)
    }

    @Test
    func takingBackLeavesAKeywordThatWasRemovedAndAddedAgain() async throws {
        let record = try await importer.run(try plan("Keyword,Country\nmoney,us\nphoto,us\n"), updatesNotes: false)
        #expect(try keywords().map(\.term) == ["budget", "money", "photo", "saving"])

        let money = AddKeywordsQueryResolver.Candidate(term: "money", storefront: "us", platform: .iphone)
        try await modelStore.write { modelContext in
            try TrackedKeywordWriter.delete(identityKeys: [money.trackIdentityKey(appStoreID: 1)], in: modelContext)
        }
        #expect(try keywords().map(\.term) == ["budget", "photo", "saving"])
        _ = try await modelStore.write { try TrackedKeywordWriter.add([money], toApp: 1, in: $0).count }

        try await importer.takeBack(record)
        #expect(try keywords().map(\.term) == ["budget", "money", "saving"])
    }

    @Test
    func aCancelledImportLeavesNothingBehind() async throws {
        let rows = (1...1_200).map { ",money \($0),us" } + (1...1_200).map { "42,photo \($0),us" }
        let plan = try plan("App Id,Keyword,Country\n" + rows.joined(separator: "\n"))
        let importer = importer
        let task = Task { @MainActor in
            try await importer.run(plan, updatesNotes: false) { count in
                // The app of the last rows was added by now.
                if count > 1_200 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(try keywords().map(\.term) == ["budget", "saving"])
        #expect(try context().fetchCount(FetchDescriptor<TrackedApp>()) == 1)
    }

    @Test
    func anExportCanBeImportedAgain() async throws {
        let source = context()
        let budget = try #require(try source.fetch(FetchDescriptor<TrackedAppKeyword>()).first { $0.term == "budget" })
        budget.notes = "=a note, with a comma"
        try insertSearch(for: budget, at: .now.addingTimeInterval(-60), apps: [2, 1], in: source)
        try source.save()
        let csv = try KeywordCSVExport(
            appStoreID: 1, appName: "Budget", storefront: .all, searchText: "", state: .init()
        ).keywords(in: source).csv

        let otherStore = BackgroundModelStore(
            modelContainer: try ModelContainerFactory.makeModelContainer(isStoredInMemoryOnly: true)
        )
        let otherContext = ModelContext(otherStore.modelContainer)
        let plan = try KeywordImportPlan(KeywordFile(text: csv), choices: choices, in: otherContext)
        let record = try await KeywordImporter(modelStore: otherStore).run(plan, updatesNotes: false)
        #expect(record.keywordCount == 2)
        #expect(record.apps.map(\.id) == [1])
        let rows = try KeywordWorkspaceLoader.load(appStoreID: 1, in: ModelContext(otherStore.modelContainer)).rows
        #expect(rows.map(\.track.term) == ["budget", "saving"])
        #expect(rows.map(\.track.notes) == ["=a note, with a comma", ""])
        #expect(rows.map(\.currentRank) == [2, nil])
        #expect(rows[1].latestSnapshot == nil)
    }

    // MARK: - Helpers

    private var importer: KeywordImporter { KeywordImporter(modelStore: modelStore) }

    /// A new context, because an old one keeps the values it read first.
    private func context() -> ModelContext { ModelContext(modelStore.modelContainer) }

    private func plan(_ text: String, _ choices: KeywordImportPlan.Choices? = nil) throws -> KeywordImportPlan {
        try KeywordImportPlan(KeywordFile(text: text), choices: choices ?? self.choices, in: context())
    }

    private func keywords() throws -> [TrackedAppKeyword] {
        try context().fetch(FetchDescriptor<TrackedAppKeyword>(sortBy: [SortDescriptor(\.term)]))
    }

    private func notes() throws -> [String: String] {
        Dictionary(uniqueKeysWithValues: try keywords().map { ($0.term, $0.notes) })
    }

    private func popularities() throws -> [String: Int] {
        let metrics = try context().fetch(FetchDescriptor<KeywordDailyMetric>())
        return Dictionary(uniqueKeysWithValues: metrics.compactMap { metric in
            metric.popularityScore.map { (metric.keyword, $0) }
        })
    }
}
