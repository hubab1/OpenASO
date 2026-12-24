import Foundation
import SwiftData
import Testing
@testable import OpenASO

/// What the page "All Apps" reads and lists.
@MainActor
struct AllAppsContentTests {
    private let modelStore: BackgroundModelStore
    private let now = Date.now

    init() throws {
        modelStore = BackgroundModelStore(
            modelContainer: try ModelContainerFactory.makeModelContainer(isStoredInMemoryOnly: true)
        )
    }

    // MARK: - Reading

    @Test func theLastTwoChecksAreFoundHoweverOldTheyAre() async throws {
        try await save([
            "both this month": [(0, 3), (1, 5), (2, 90)],
            "months apart": [(3, 7), (120, 9)],
            "long ago": [(200, 4), (300, 2), (301, 60)],
            "once": [(80, 4)],
            "never": []
        ])
        let checks = try await modelStore.read { try AllAppsCheckReader.read(.lastTwoChecks, in: $0) }
        let ranks = Set(checks.map { $0.checks.map(\.rank) })
        #expect(ranks == [[5, 3], [9, 7], [2, 4], [4], []])
    }

    /// The database promises no order.
    @Test func theMonthsOfAKeywordAreJoinedOldestFirst() {
        func month(_ ages: Int...) -> [KeywordRankingCrawlSummary] {
            ages.map { .sample("\($0) days", checkedAt: now.addingTimeInterval(TimeInterval(-$0) * 86_400)) }
        }
        let checks = AllAppsCheckReader.joined([month(40, 39), month(100), [], month(70, 69), month(3)])
        #expect(checks.map(\.id) == ["100 days", "70 days", "69 days", "40 days", "39 days", "3 days"])
        #expect(AllAppsCheckReader.joined([[], []]).isEmpty)
    }

    /// The sidebar, this page and the page of the app must tell the same.
    @Test func theNumbersAreThoseOfTheAppsPage() async throws {
        try await save([
            "a": [(0, 3), (1, 5), (6, 1), (40, 90)], "b": [(0, nil), (1, 5), (5, 8)], "c": [(0, 9), (3, nil), (50, 9)],
            "d": [(0, 4), (1, 4), (20, 9)], "e": [(9, 4), (10, 7)], "f": [(0, 5)]
        ])
        let appStoreID = Self.appStoreID
        let rows = try await modelStore.read { try KeywordWorkspaceLoader.load(appStoreID: appStoreID, in: $0).rows }
        let summary = try await modelStore.read {
            AppCheckSummary.summaries(of: try AllAppsCheckReader.read(.lastTwoChecks, in: $0))[appStoreID]
        }
        let lastChanges = rows.filter { $0.trendSnapshots.count > 1 }.map { KeywordChange($0.trendSnapshots.suffix(2)) }
        for change in KeywordChange.allCases {
            #expect(summary?.changes[change, default: 0] == lastChanges.count { $0 == change })
        }

        for period in [nil] + Period.allCases.map(Optional.some) {
            let content = try await load(period)
            let expected = rows.compactMap { row -> String? in
                let movement = period == nil
                    ? row.lastMovement : row.limitingTrend(to: period?.start(endingAt: .now)).movement
                return movement.flatMap { $0 == .same ? nil : "\(row.id) \($0)" }
            }
            #expect(Set(content.rows.map { "\($0.id) \($0.keyword.movement!)" }) == Set(expected))
        }
    }

    @Test func aKeywordOfTwoAppsIsListedForBoth() async throws {
        let now = now
        try await modelStore.write { context in
            for id in Int64(1)...2 {
                let app = makeTrackedApp(id, name: "App \(id)", sidebarSortOrder: Int(id))
                context.insert(app)
                try insertKeyword("budget", of: app, in: context)
            }
            let track = try #require(try context.fetch(FetchDescriptor<TrackedAppKeyword>()).first)
            try insertSearch(for: track, at: now.addingTimeInterval(-86_400), apps: [1, 2], in: context)
            try insertSearch(for: track, at: now, apps: [2, 1], in: context)
        }
        let content = try await load(nil)
        #expect(content.apps.map(\.name) == ["App 1", "App 2"])
        #expect(Dictionary(uniqueKeysWithValues: content.rows.map { ($0.app.id, $0.changeText.text) }) == [1: "−1", 2: "+1"])
        #expect(content.keywordCount == 2)
        #expect(content.comparedCount == 2)
    }

    @Test func thePageKnowsWhyItIsEmpty() async throws {
        #expect(try await load(nil) == AllAppsContent())
        try await save(["same": [(0, 4), (1, 4)], "old": [(100, 4), (101, 5)]])
        let lastCheck = try await load(nil)
        #expect(lastCheck.rows.map(\.keyword.track.term) == ["old"])
        let week = try await load(.last7Days)
        #expect(week.rows.isEmpty)
        #expect(week.comparedCount == 1)
    }

    @Test func theTextNamesTheTimeSpan() async throws {
        try await save(["a": [(0, 3), (1, 5)]])
        let sinceLastCheck = try #require(try await load(nil).rows.first).changeText
        #expect(sinceLastCheck.text == "+2")
        #expect(sinceLastCheck.help == "Since the last check: #5 to #3")
        #expect(sinceLastCheck.spokenText == "Up 2 since the last check")
        let inPeriod = try #require(try await load(.last7Days).rows.first).changeText
        #expect(inPeriod.help == "Last 7 days: #5 to #3")
    }

    private func load(_ period: Period?) async throws -> AllAppsContent {
        try await modelStore.read { try AllAppsContent.load(period: period, in: $0) }
    }

    private nonisolated static let appStoreID: Int64 = 500

    /// Saves one app with checks at these ages in days.
    private func save(_ keywords: [String: [(age: Int, rank: Int?)]]) async throws {
        let now = now
        try await modelStore.write { context in
            let app = makeTrackedApp(Self.appStoreID)
            context.insert(app)
            for (term, checks) in keywords {
                let track = try insertKeyword(term, of: app, in: context)
                for check in checks {
                    var apps = (1...100).map(Int64.init)
                    if let rank = check.rank { apps.insert(Self.appStoreID, at: rank - 1) }
                    try insertSearch(
                        for: track, at: now.addingTimeInterval(TimeInterval(-check.age) * 86_400 - 60), apps: apps, in: context
                    )
                }
            }
        }
    }
}

/// Filters, numbers and order of the page.
@MainActor
struct AllAppsPageTests {
    @Test func refreshProblemsOfAllAppsAreOneMessage() throws {
        let offline = OpenASOError.offline
        let reason = ErrorText(offline).message
        let one = try #require(RefreshProblemCard(problems: [1: AppRefreshProblem(offline, appName: "Otter - Notes")]))
        let two = try #require(RefreshProblemCard(problems: [
            1: AppRefreshProblem(offline, appName: "Otter - Notes"),
            2: AppRefreshProblem(offline, appName: "Otter - Voice")
        ]))

        #expect(AllAppsProblemRow.message(for: one).message == "Otter: could not be updated. \(reason)")
        // Names that would look the same are not shortened.
        #expect(AllAppsProblemRow.message(for: two).message
            == "2 apps could not be updated. Otter - Notes and Otter - Voice: \(reason)")
    }

    @Test func lostKeywordsComeFirstThenTheBiggestMoves() {
        let content = content([
            ("up 2", 1, "us", [5, 3]), ("down 30", 1, "us", [10, 40]), ("lost 80", 1, "us", [80, nil]),
            ("new", 1, "us", [nil, 70]), ("lost 4", 1, "us", [4, nil]), ("same", 1, "us", [4, 4]), ("up 9", 2, "us", [12, 3])
        ])
        #expect(page(content).rows.map(\.keyword.track.term) == ["lost 4", "lost 80", "new", "down 30", "up 9", "up 2"])
    }

    @Test func aNumberListsExactlyWhatItCounts() {
        let content = content([
            ("a", 1, "us", [5, 3]), ("b", 1, "de", [5, 3]), ("c", 2, "us", [3, 5]), ("d", 2, "us", [3, nil]), ("e", 2, "de", [nil, 3])
        ])
        let page = page(content)
        #expect(page.figures.map(\.change) == [.up, .down, .droppedOut, .new])
        #expect(page.figures.map(\.count) == [2, 1, 1, 1])
        for figure in page.figures {
            let filtered = self.page(content, .init(change: figure.change))
            #expect(filtered.rows.count == figure.count)
            #expect(filtered.rows.allSatisfy { $0.change == figure.change })
            // The other numbers stay, so that one click changes to them.
            #expect(filtered.figures == page.figures)
        }
    }

    @Test func searchCountryAndAppLimitTheListAndItsNumbers() {
        let content = content([
            ("meeting notes", 1, "us", [5, 3]), ("meeting notes", 1, "de", [5, 9]), ("voice memo", 2, "us", [3, nil])
        ])
        #expect(page(content, .init(searchText: " Notes")).rows.count == 2)
        #expect(page(content, .init(storefrontCode: "us")).rows.count == 2)
        #expect(page(content, .init(appStoreID: 2)).figures.map(\.count) == [0, 0, 1, 0])
        #expect(page(content, .init(appStoreID: 2)).figures.map(\.total) == [1, 1, 1, 0])
        #expect(page(content).countryCounts == ["us": 2, "de": 1])
        #expect(page(content).apps.map(\.id) == [1, 2])
    }

    @Test func missingValuesStayLast() {
        let content = content([("a", 1, "us", [5, nil]), ("b", 1, "us", [5, 9]), ("c", 1, "us", [5, 2])])
        var comparator = AllAppsColumn.rank.comparator
        #expect(page(content, sortOrder: [comparator]).rows.map(\.keyword.track.term) == ["c", "b", "a"])
        comparator.order = .reverse
        #expect(page(content, sortOrder: [comparator]).rows.map(\.keyword.track.term) == ["b", "c", "a"])
    }

    @Test func anAppThatIsGoneIsNoFilterAnyMore() {
        let model = AllAppsModel()
        model.show(content([("a", 1, "us", [5, 3]), ("b", 2, "us", [5, 3])]), of: nil)
        model.options.appStoreID = 2
        #expect(model.page.rows.count == 1)
        model.show(content([("a", 1, "us", [5, 3])]), of: nil)
        #expect(model.options.appStoreID == nil)
        #expect(model.page.rows.count == 1)
    }

    @Test func aSecondClickOnANumberListsAllAgain() {
        let model = AllAppsModel()
        model.toggle(.up)
        #expect(model.options.change == .up)
        model.toggle(.down)
        #expect(model.options.change == .down)
        model.toggle(.down)
        #expect(model.options.change == nil)
    }

    private func page(
        _ content: AllAppsContent, _ options: AllAppsOptions = .init(),
        sortOrder: [KeyPathComparator<AllAppsRow>] = [AllAppsColumn.change.comparator]
    ) -> AllAppsPage {
        AllAppsPage(content, options: options, sortOrder: sortOrder)
    }

    private func content(_ keywords: [(term: String, app: Int64, storefront: String, ranks: [Int?])]) -> AllAppsContent {
        let ids = Set(keywords.map(\.app)).sorted()
        let apps = ids.map { AllAppsApp(id: $0, name: "App \($0)", iconURLString: nil) }
        return AllAppsContent(
            apps: apps,
            rows: keywords.compactMap { keyword in
                AllAppsRow(
                    makeKeywordRow(keyword.term, appStoreID: keyword.app, storefront: keyword.storefront, ranks: keyword.ranks),
                    of: apps.first { $0.id == keyword.app }!, period: nil
                )
            },
            keywordCount: keywords.count, comparedCount: keywords.count
        )
    }
}
