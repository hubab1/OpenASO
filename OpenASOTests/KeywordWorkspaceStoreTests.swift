import Foundation
import SwiftData
import Testing
@testable import OpenASO

/// Reads keywords from a store and follows its changes.
@MainActor
struct KeywordWorkspaceStoreTests {
    private let container: ModelContainer
    private let modelStore: BackgroundModelStore
    private let store: KeywordWorkspaceStore

    init() throws {
        container = try ModelContainerFactory.makeModelContainer(isStoredInMemoryOnly: true)
        modelStore = BackgroundModelStore(modelContainer: container)
        store = KeywordWorkspaceStore(modelStore: modelStore)
    }

    // MARK: - Reading

    @Test
    func databaseReadsAndWritesStayOffTheMainThread() async throws {
        let readIsMain = try await modelStore.read { _ in Thread.isMainThread }
        let writeIsMain = try await modelStore.write { _ in Thread.isMainThread }
        #expect(!readIsMain)
        #expect(!writeIsMain)
    }

    @Test
    func keywordsComeWithMetricsRanksAndTopApps() async throws {
        let now = Date.now
        try await modelStore.write { modelContext in
            let app = makeTrackedApp(101)
            modelContext.insert(app)
            let track = try insertKeyword("focus timer", of: app, in: modelContext)
            try insertSearch(for: track, at: now.addingTimeInterval(-45 * 86_400), apps: [7, 101], in: modelContext)
            try insertSearch(for: track, at: now.addingTimeInterval(-86_400), apps: [202, 7, 101, 9, 10, 11], in: modelContext)
            modelContext.insert(KeywordDailyMetric(
                queryKey: track.queryKey, keyword: track.term, storefront: "us", platform: .iphone,
                popularityScore: 73, difficultyScore: 41, source: .appleAdsPopularity
            ))
            modelContext.insert(StoreApp(
                appStoreID: 202, bundleID: nil, name: "Competitor", sellerName: nil,
                iconURLString: "https://example.com/competitor.png", defaultPlatform: .iphone
            ))
        }

        await store.workspace(for: 101).reload()
        let row = try #require(store.workspace(for: 101).rows?.first)
        #expect(row.metrics?.popularityScore == 73)
        #expect(row.metrics?.difficultyScore == 41)
        #expect(row.storefront?.name == "United States")
        #expect(row.currentRank == 3)
        #expect(row.trendSnapshots.map(\.rank) == [2, 3])
        #expect(row.rankingApps.map(\.appStoreID) == [202, 7, 101, 9, 10])
        #expect(row.rankingApps.map(\.position) == [1, 2, 3, 4, 5])
        #expect(row.rankingApps[0].iconURLString == "https://example.com/competitor.png")
        #expect(row.rankingApps[1].iconURLString == nil)
    }

    @Test
    func theNewestRegularSearchStaysOutsideTheTrendPeriod() async throws {
        let oldDate = Date.now.addingTimeInterval(-30 * 86_400)
        try await modelStore.write { modelContext in
            let app = makeTrackedApp(303)
            modelContext.insert(app)
            let track = try insertKeyword("archived keyword", of: app, in: modelContext)
            try insertSearch(for: track, at: oldDate, apps: [1, 2, 303], in: modelContext)
            // Older versions stored recovered ranks as a search of their own.
            let recovery = RankingCrawlRecord(
                keyword: track.term, storefront: "us", platform: .iphone,
                observedAt: oldDate.addingTimeInterval(86_400), source: .appStoreWeb, resultCount: 1
            )
            recovery.observationKey = RankingCrawlRecord.makeTrackedRecoveryObservationKey(snapshotKey: "recovery")
            modelContext.insert(recovery)
            try RankingResultStore.replaceList(of: recovery, with: [
                RankedApp(position: 1, appStoreID: 303, bundleID: nil, name: "App", subtitle: nil, sellerName: nil)
            ], in: modelContext)
        }

        let workspace = store.workspace(for: 303)
        await workspace.reload()
        let row = try #require(workspace.page(for: .init()).rows.first?.row)
        #expect(row.currentRank == 3)
        #expect(row.latestSnapshot?.searchedAt == oldDate)
        #expect(row.trendSnapshots.isEmpty)
        #expect(row.rankingApps.map(\.position) == [1, 2, 3])
    }

    /// Reloads take over what did not change. That must never show old ranks.
    @Test
    func aReloadFindsEveryChange() async throws {
        let start = Date.now.addingTimeInterval(-300 * 86_400)
        try await modelStore.write { modelContext in
            let app = makeTrackedApp(101)
            modelContext.insert(app)
            for term in ["one", "two", "three"] {
                let track = try insertKeyword(term, of: app, in: modelContext)
                for day in stride(from: 0, to: 290, by: 10) {
                    let date = start.addingTimeInterval(TimeInterval(day) * 86_400)
                    try insertSearch(for: track, at: date, apps: [5, 101, 6], in: modelContext)
                }
            }
        }
        var content = try await load()
        #expect(content.rows.map(\.trendSnapshots.count) == [29, 29, 29])

        let changes: [@Sendable (ModelContext) throws -> Void] = [
            // Nothing.
            { _ in },
            // A new search.
            { try insertSearch(for: track("one", in: $0), at: start.addingTimeInterval(299 * 86_400), apps: [101], in: $0) },
            // Another result for an old search.
            { modelContext in
                let queryKey = try track("two", in: modelContext).queryKey
                let crawls = try modelContext.fetch(FetchDescriptor<RankingCrawlRecord>(
                    predicate: #Predicate { $0.queryKey == queryKey }, sortBy: [SortDescriptor(\.observedAt)]
                ))
                try RankingResultStore.replaceList(of: crawls[2], with: [], in: modelContext)
            },
            // Another app on the first place of the newest search.
            { try replaceNewestList(of: "three", with: [(77, "New"), (101, "App")], in: $0) },
            // The same apps, but one of them has another name.
            { try replaceNewestList(of: "three", with: [(77, "Renamed"), (101, "App")], in: $0) },
            // A keyword less.
            { try TrackedKeywordWriter.delete(identityKeys: [track("one", in: $0).identityKey], in: $0) }
        ]
        for change in changes {
            try await modelStore.write(change)
            let reloaded = try await load(previous: content)
            let fresh = try await load()
            #expect(reloaded.rows == fresh.rows)
            content = reloaded
        }
        #expect(content.rows.map(\.track.term) == ["three", "two"])
        #expect(content.rows[0].rankingApps.map(\.appStoreID) == [77, 101])
        #expect(content.rows[0].rankingApps.map(\.name) == ["Renamed", "App"])
        #expect(content.rows[1].trendSnapshots[2].rank == nil)
    }

    @Test
    func ranksAndTopAppsComeFromTheSameSearch() async throws {
        let start = Date(timeIntervalSince1970: 1_780_000_000)
        @Sendable nonisolated func apps(_ search: Int) -> [Int64] { search.isMultiple(of: 2) ? [101, 7] : [7, 101] }
        try await modelStore.write { modelContext in
            let app = makeTrackedApp(101)
            modelContext.insert(app)
            try insertSearch(for: insertKeyword("budget", of: app, in: modelContext), at: start, apps: apps(0), in: modelContext)
        }

        async let refreshes: Void = {
            for search in 1...60 {
                try await modelStore.write { modelContext in
                    let track = try track("budget", in: modelContext)
                    try insertSearch(for: track, at: start.addingTimeInterval(Double(search)), apps: apps(search), in: modelContext)
                }
            }
        }()
        for _ in 0..<60 {
            let row = try #require(try await load().rows.first)
            #expect(row.currentRank == row.rankingApps.first { $0.appStoreID == 101 }?.position)
        }
        try await refreshes
    }

    /// The database can hold both from earlier versions.
    @Test
    func keywordsWithTheSameAccentsInOtherBytesKeepTheirOwnSearches() async throws {
        let spellings = ["Caf\u{E9}", "Cafe\u{301}"]
        try await modelStore.write { modelContext in
            let app = makeTrackedApp(1)
            modelContext.insert(app)
            for (index, spelling) in spellings.enumerated() {
                let query = KeywordQuery(term: spelling, storefront: "us", platform: .iphone)
                let track = TrackedAppKeyword(term: spelling, storefront: "us", platform: .iphone, trackedApp: app, query: query)
                modelContext.insert(query)
                modelContext.insert(track)
                try insertSearch(for: track, at: .now, apps: index == 0 ? [1, 5] : [6, 1], in: modelContext)
                modelContext.insert(TrackedKeywordDailyRanking(
                    rank: index + 1, searchedAt: .now, source: .appStoreWeb, resultCount: 2, keywordTrack: track
                ))
            }
        }

        let workspace = store.workspace(for: 1)
        await workspace.reload()
        #expect(workspace.rows?.map(\.currentRank) == [1, 2])
        #expect(workspace.rows?.map { $0.rankingApps.map(\.appStoreID) } == [[1, 5], [6, 1]])
        var options = KeywordWorkspaceOptions()
        options.state.rank = .range(NumberRange(1...1))
        #expect(workspace.page(for: options).rows.map(\.row.currentRank) == [1])
        let lists = try await modelStore.read { modelContext in
            let crawls = try modelContext.fetch(FetchDescriptor<RankingCrawlRecord>())
            return try RankingResultStore.lists(of: crawls, in: modelContext).values.map { $0.apps.map(\.appStoreID) }
        }
        #expect(Set(lists) == [[1, 5], [6, 1]])
        // The app has this keyword already.
        #expect(try await store.add([.init(term: "caf\u{E9}", storefront: "us", platform: .iphone)], toApp: 1).isEmpty)

        #expect(try await store.deleteApp(1).keywordCount == 2)
        #expect(try await countRanks() == 0)
        #expect(try await modelStore.read { try $0.fetchCount(FetchDescriptor<TrackedAppKeyword>()) } == 0)
    }

    private func load(previous: KeywordWorkspaceContent? = nil) async throws -> KeywordWorkspaceContent {
        try await modelStore.read {
            try KeywordWorkspaceLoader.load(appStoreID: 101, previous: previous, in: $0)
        }
    }

    // MARK: - Following changes

    @Test
    func everyAppIsReadAtTheStartAndAgainAfterAnyChange() async throws {
        try await modelStore.write { modelContext in
            for id in Int64(1)...3 {
                let app = makeTrackedApp(id, sidebarSortOrder: Int(id))
                modelContext.insert(app)
                try insertKeyword("budget", of: app, in: modelContext)
            }
        }
        store.start()
        try await eventually { store.keywordCounts == [1: 1, 2: 1, 3: 1] }
        try await eventually { (1...3).allSatisfy { store.workspace(for: $0).rows?.count == 1 } }

        // The main context saves without the background store, like other processes.
        let app = try #require(try container.mainContext.fetch(FetchDescriptor<TrackedApp>()).first { $0.appStoreID == 2 })
        try insertKeyword("savings", of: app, in: container.mainContext)
        try container.mainContext.save()
        try await eventually { store.keywordCounts[2] == 2 }
        try await eventually { store.workspace(for: 2).rows?.count == 2 }
        #expect(store.workspace(for: 1).rows?.count == 1)
    }

    @Test
    func changesOfOtherDatabasesAreNotReported() async throws {
        // All databases in memory have the same address, so messages of other tests would count too.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let modelStore = BackgroundModelStore(
            modelContainer: try ModelContainerFactory.makePersistentModelContainer(at: folder.appendingPathComponent("own.store"))
        )
        var changeCount = 0
        let changes = modelStore.changes()
        let observation = Task { for await _ in changes { changeCount += 1 } }
        defer { observation.cancel() }
        let file = folder.appendingPathComponent("other.store")
        let other = try ModelContainer(for: TrackedApp.self, configurations: ModelConfiguration(url: file))
        other.mainContext.insert(makeTrackedApp(1))
        try other.mainContext.save()
        try await Task.sleep(for: .milliseconds(200))
        #expect(changeCount == 0)

        try await modelStore.write { $0.insert(makeTrackedApp(1)) }
        try await eventually { changeCount > 0 }
    }

    @Test
    func anAppOnScreenIsReadWithoutTheOthers() async throws {
        try await modelStore.write { modelContext in
            let app = makeTrackedApp(1)
            modelContext.insert(app)
            try insertKeyword("budget", of: app, in: modelContext)
        }
        store.show(1, in: UUID())
        try await eventually { store.workspace(for: 1).rows?.count == 1 }
        #expect(store.keywordCounts.isEmpty)
    }

    @Test
    func onlyAppsInNoWindowLeaveTheMemory() async throws {
        try await modelStore.write { modelContext in
            for id in Int64(1)...4 {
                let app = makeTrackedApp(id)
                modelContext.insert(app)
                let track = try insertKeyword("budget", of: app, in: modelContext)
                guard id == 1 else { continue }
                for day in 0..<2 {
                    try insertSearch(for: track, at: .now.addingTimeInterval(Double(day) * -86_400), apps: [1], in: modelContext)
                }
            }
        }
        // All of them have the same two searches, so there is room for one app.
        let store = KeywordWorkspaceStore(modelStore: modelStore, searchLimit: 3)
        func appsInMemory() -> [Int64] { (1...4).filter { store.workspace(for: $0).rows != nil } }
        let windows = [UUID(), UUID()]
        store.show(1, in: windows[0])
        store.show(2, in: windows[1])
        try await eventually { appsInMemory() == [1, 2] }

        store.show(3, in: windows[1])
        try await eventually { appsInMemory() == [1, 3] }
        store.close(windows[0])
        store.show(4, in: windows[1])
        try await eventually { appsInMemory() == [4] }
    }

    @Test
    func keywordsOfAnAppThatIsGoneAreForgotten() async throws {
        try await modelStore.write { modelContext in
            for id in Int64(1)...2 { modelContext.insert(makeTrackedApp(id)) }
        }
        store.start()
        try await eventually { store.keywordCounts == [1: 0, 2: 0] }
        let workspace = store.workspace(for: 1)

        try await modelStore.write { try $0.delete(model: TrackedApp.self, where: #Predicate { $0.appStoreID == 1 }) }
        try await eventually { store.keywordCounts == [2: 0] }
        #expect(store.workspace(for: 1) !== workspace)
    }

    @Test
    func aMissingDatabaseIsReported() async throws {
        let store = KeywordWorkspaceStore(modelStore: nil)
        store.start()
        await store.workspace(for: 1).reload()
        #expect(store.workspace(for: 1).loadError != nil)
        await #expect(throws: OpenASOError.self) { try await store.setNotes("", of: makeKeywordRow("budget").track) }
    }

    // MARK: - Editing

    @Test
    func addingReturnsOnlyKeywordsTheAppDoesNotHave() async throws {
        try await modelStore.write { modelContext in
            let app = makeTrackedApp(1)
            modelContext.insert(app)
            try insertKeyword("budget", platform: .ipad, of: app, in: modelContext).notes = "keep"
        }
        let added = try await store.add([
            .init(term: "Budget ", storefront: "US", platform: .ipad),
            .init(term: "budget", storefront: "us", platform: .iphone),
            .init(term: "BUDGET", storefront: "us", platform: .iphone),
            .init(term: "budget", storefront: "de", platform: .ipad, notes: "copied")
        ], toApp: 1)
        #expect(added.map { "\($0.storefront) \($0.platform.rawValue) \($0.notes)" } == ["us iphone ", "de ipad copied"])

        let rows = try #require(store.workspace(for: 1).rows)
        #expect(rows.count == 3)
        #expect(rows.first { $0.track.platform == .ipad && $0.track.storefront == "us" }?.track.notes == "keep")
        #expect(try await store.add([.init(term: "budget", storefront: "de", platform: .ipad)], toApp: 1).isEmpty)
        await #expect(throws: OpenASOError.self) {
            try await store.add([.init(term: "budget", storefront: "de", platform: .ipad)], toApp: 99)
        }
    }

    @Test
    func deletedKeywordsLeaveNothingBehindButTheSharedSearches() async throws {
        try await modelStore.write { modelContext in
            for id in Int64(1)...2 {
                let app = makeTrackedApp(id)
                modelContext.insert(app)
                for term in ["budget", "budget app"] {
                    let track = try insertKeyword(term, of: app, in: modelContext)
                    try insertSearch(for: track, at: .now, apps: [id], in: modelContext)
                    modelContext.insert(TrackedKeywordDailyRanking(
                        rank: 1, searchedAt: .now, source: .appStoreWeb, resultCount: 1, keywordTrack: track
                    ))
                }
            }
        }
        await store.workspace(for: 1).reload()
        let budget = try #require(store.workspace(for: 1).rows?.first { $0.track.term == "budget" })

        try await store.delete([budget.id], ofApp: 1)
        #expect(store.workspace(for: 1).rows?.map(\.track.term) == ["budget app"])
        #expect(try await countRanks() == 3)

        #expect(try await store.deleteApp(1).keywordCount == 1)
        #expect(try await countRanks() == 2)
        await store.workspace(for: 2).reload()
        #expect(store.workspace(for: 2).rows?.map(\.currentRank) == [1, 1])
    }

    @Test
    func restoredKeywordsAreTheWayTheyWere() async throws {
        let checkedAt = Date(timeIntervalSince1970: 1_900_000_000)
        try await modelStore.write { modelContext in
            let app = makeTrackedApp(1)
            modelContext.insert(app)
            for term in ["budget", "savings"] {
                let track = try insertKeyword(term, of: app, in: modelContext)
                track.createdAt = checkedAt.addingTimeInterval(-86_400)
                track.lastRefreshAt = checkedAt
                track.rankingAppCount = 180
                track.notes = "In the title"
                try insertSearch(for: track, at: checkedAt, apps: [7, 1], in: modelContext)
                try TrackedKeywordRefreshStatusStore.set(
                    "Ranking failed to refresh. No answer.", domain: .ranking, for: track,
                    updatedAt: checkedAt.addingTimeInterval(60), in: modelContext
                )
                try TrackedKeywordRefreshStatusStore.set(
                    "Popularity unavailable. No row.", domain: .popularity, for: track, updatedAt: checkedAt, in: modelContext
                )
            }
        }
        let workspace = store.workspace(for: 1)
        await workspace.reload()
        let rows = try #require(workspace.rows)
        #expect(rows.map(\.currentRank) == [2, 2])
        let ids = Set(rows.map(\.id))

        try await store.delete(ids, ofApp: 1)
        #expect(workspace.rows == [])
        try await store.restore(rows, ofApp: 1)
        #expect(workspace.rows == rows)

        // One of them was added again before the other one comes back.
        try await store.delete(ids, ofApp: 1)
        try await store.add([.init(term: "savings", storefront: "us", platform: .iphone, notes: "newer")], toApp: 1)
        try await store.restore(rows, ofApp: 1)
        #expect(workspace.rows?.map(\.track.notes) == ["In the title", "newer"])
        #expect(workspace.rows?.first == rows.first)
    }

    private func countRanks() async throws -> Int {
        try await modelStore.read { try $0.fetchCount(FetchDescriptor<TrackedKeywordDailyRanking>()) }
    }

    /// A keyword can contain the characters between the parts of a key.
    @Test
    func aDeletedKeywordLeavesTheHistoryOfOthersWhoseKeysBeginTheSame() async throws {
        try await modelStore.write { modelContext in
            let app = makeTrackedApp(1)
            modelContext.insert(app)
            for term in ["budget", "budget::us::iphone::planner"] {
                let track = try insertKeyword(term, of: app, in: modelContext)
                let crawl = try insertSearch(for: track, at: .now, apps: [1], in: modelContext)
                let rank = TrackedKeywordDailyRanking(
                    rank: 1, searchedAt: .now, source: .appStoreWeb, resultCount: 1, keywordTrack: track
                )
                modelContext.insert(rank)
                modelContext.insert(TrackedRankingCrawlLink(snapshotKey: rank.snapshotKey, crawl: crawl))
            }
        }
        await store.workspace(for: 1).reload()
        let rows = try #require(store.workspace(for: 1).rows)
        let budget = try #require(rows.first { $0.track.term == "budget" })
        let planner = try #require(rows.first { $0.track.term != "budget" })
        try await store.delete([budget.id], ofApp: 1)

        let (rankKeys, linkKeys) = try await modelStore.read { modelContext in
            (
                try modelContext.fetch(FetchDescriptor<TrackedKeywordDailyRanking>()).map(\.snapshotKey),
                try modelContext.fetch(FetchDescriptor<TrackedRankingCrawlLink>()).map(\.snapshotKey)
            )
        }
        #expect(rankKeys.count == 1)
        #expect(rankKeys.first?.hasPrefix(planner.id) == true)
        #expect(linkKeys == rankKeys)
    }

    @Test
    func aDeletedAppTakesItsKeywordsAlong() async throws {
        let mainContext = container.mainContext
        for id in Int64(1)...2 { mainContext.insert(makeTrackedApp(id)) }
        try mainContext.save()
        try await modelStore.write { modelContext in
            let app = try #require(try modelContext.fetch(FetchDescriptor<TrackedApp>()).first { $0.appStoreID == 1 })
            for term in ["budget", "savings"] {
                let track = try insertKeyword(term, of: app, in: modelContext)
                modelContext.insert(TrackedKeywordDailyRanking(
                    rank: 1, searchedAt: .now, source: .appStoreWeb, resultCount: 1, keywordTrack: track
                ))
            }
        }
        // The sidebar can know the keywords already.
        #expect(try mainContext.fetch(FetchDescriptor<TrackedAppKeyword>()).count == 2)

        #expect(try await store.deleteApp(1).keywordCount == 2)
        #expect(try mainContext.fetch(FetchDescriptor<TrackedApp>()).map(\.appStoreID) == [2])
        #expect(try mainContext.fetchCount(FetchDescriptor<TrackedAppKeyword>()) == 0)
        #expect(try await countRanks() == 0)
    }

    @Test
    func notesAreSavedAndShownAtOnce() async throws {
        try await modelStore.write { modelContext in
            let app = makeTrackedApp(1)
            modelContext.insert(app)
            try insertKeyword("budget", of: app, in: modelContext)
        }
        let workspace = store.workspace(for: 1)
        await workspace.reload()
        let keyword = try #require(workspace.rows?.first?.track)

        try await store.setNotes("important", of: keyword)
        #expect(workspace.rows?.first?.track.notes == "important")
        let stored = try await modelStore.read { try $0.fetch(FetchDescriptor<TrackedAppKeyword>()).map(\.notes) }
        #expect(stored == ["important"])

        try await store.delete([keyword.identityKey], ofApp: 1)
        await #expect(throws: OpenASOError.self) { try await store.setNotes("lost", of: keyword) }

        // The same keyword added again is a new one. Its notes stay.
        try await modelStore.write { modelContext in
            let app = try #require(try modelContext.fetch(FetchDescriptor<TrackedApp>()).first)
            try insertKeyword("budget", of: app, in: modelContext).notes = "new"
        }
        await #expect(throws: OpenASOError.self) { try await store.setNotes("lost", of: keyword) }
        #expect(try await modelStore.read { try $0.fetch(FetchDescriptor<TrackedAppKeyword>()).map(\.notes) } == ["new"])
    }
}

private func track(_ term: String, in modelContext: ModelContext) throws -> TrackedAppKeyword {
    try #require(try modelContext.fetch(FetchDescriptor<TrackedAppKeyword>(
        predicate: #Predicate { $0.term == term }
    )).first)
}

private func replaceNewestList(
    of term: String, with apps: [(id: Int64, name: String)], in modelContext: ModelContext
) throws {
    let queryKey = try track(term, in: modelContext).queryKey
    let crawl = try #require(try modelContext.fetch(FetchDescriptor<RankingCrawlRecord>(
        predicate: #Predicate { $0.queryKey == queryKey }, sortBy: [SortDescriptor(\.observedAt, order: .reverse)]
    )).first)
    try RankingResultStore.replaceList(of: crawl, with: apps.enumerated().map { index, app in
        RankedApp(position: index + 1, appStoreID: app.id, bundleID: nil, name: app.name, subtitle: nil, sellerName: nil)
    }, in: modelContext)
}
