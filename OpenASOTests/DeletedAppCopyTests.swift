import Foundation
import SwiftData
import Testing
@testable import OpenASO

/// Deleting an app and bringing it back.
@MainActor
struct DeletedAppCopyTests {
    private let container: ModelContainer
    private let modelStore: BackgroundModelStore
    private let folderID = UUID()

    init() throws {
        container = try ModelContainerFactory.makeModelContainer(isStoredInMemoryOnly: true)
        modelStore = BackgroundModelStore(modelContainer: container)
    }

    private struct Summary: Equatable {
        var apps: [String] = []
        var keywords: [String] = []
        var ranks: [String] = []
        var links: [String] = []
        var statuses: [String] = []
        var attempts: [String] = []
    }

    private func summary() async throws -> Summary {
        try await modelStore.read { modelContext in
            Summary(
                apps: try modelContext.fetch(FetchDescriptor<TrackedApp>()).map {
                    "\($0.appStoreID) \($0.name) \($0.isPinned) \($0.sidebarSortOrder) \($0.folder?.name ?? "-") \($0.createdAt)"
                }.sorted(),
                keywords: try modelContext.fetch(FetchDescriptor<TrackedAppKeyword>()).map {
                    "\($0.identityKey) \($0.notes) \($0.createdAt) \(String(describing: $0.lastRefreshAt)) \($0.rankingAppCount ?? 0) \($0.trackedApp.appStoreID)"
                }.sorted(),
                ranks: try modelContext.fetch(FetchDescriptor<TrackedKeywordDailyRanking>()).map {
                    "\($0.snapshotKey) \($0.rank ?? 0) \($0.searchedAt) \($0.sourceRaw) \($0.resultCount) \($0.keywordTrack.identityKey)"
                }.sorted(),
                links: try modelContext.fetch(FetchDescriptor<TrackedRankingCrawlLink>()).map {
                    "\($0.snapshotKey) \($0.crawl.observationKey)"
                }.sorted(),
                statuses: try modelContext.fetch(FetchDescriptor<TrackedKeywordRefreshStatus>()).map {
                    "\($0.trackIdentityKey) \($0.domainRaw) \($0.message ?? "") \($0.updatedAt) \($0.trackCreatedAt)"
                }.sorted(),
                attempts: try modelContext.fetch(FetchDescriptor<TrackedAppKeywordRefreshAttempt>()).map {
                    "\($0.trackIdentityKey) \($0.appStoreID) \($0.lastRankingRefreshAttemptAt)"
                }.sorted()
            )
        }
    }

    /// Two apps with the same keywords, so that only the ones of the first may go.
    private func insertApps() async throws {
        let folderID = folderID
        try await modelStore.write { modelContext in
            let folder = AppFolder(id: folderID, name: "Competitors", sortOrder: 0)
            modelContext.insert(folder)
            for id in Int64(1)...2 {
                let app = makeTrackedApp(id, sidebarSortOrder: 3)
                modelContext.insert(app)
                app.folder = folder
                app.isPinned = id == 1
                for number in 0..<2 {
                    let track = try insertKeyword("budget \(number)", of: app, in: modelContext)
                    track.notes = "Note \(number)"
                    track.createdAt = Date(timeIntervalSince1970: 1_700_000_000)
                    track.lastRefreshAt = Date(timeIntervalSince1970: 1_800_000_000)
                    track.rankingAppCount = 180
                    try TrackedKeywordRefreshStatusStore.set(
                        "Ranking failed to refresh.", domain: .ranking, for: track,
                        updatedAt: Date(timeIntervalSince1970: 1_800_000_001), in: modelContext
                    )
                    modelContext.insert(TrackedAppKeywordRefreshAttempt(
                        trackIdentityKey: track.identityKey, appStoreID: id,
                        lastRankingRefreshAttemptAt: Date(timeIntervalSince1970: 1_800_000_002)
                    ))
                    for day in 0..<2 {
                        let date = Date(timeIntervalSince1970: 1_800_000_000 - Double(day) * 86_400)
                        let rank = TrackedKeywordDailyRanking(
                            rank: day + 1, searchedAt: date, source: .appStoreWebFirst(12), resultCount: 180,
                            keywordTrack: track
                        )
                        modelContext.insert(rank)
                        if id == 1 {
                            let search = try insertSearch(for: track, at: date, apps: [1, 2], in: modelContext)
                            modelContext.insert(TrackedRankingCrawlLink(snapshotKey: rank.snapshotKey, crawl: search))
                        }
                    }
                }
            }
        }
    }

    @Test
    func aDeletedAppComesBackTheWayItWas() async throws {
        try await insertApps()
        let before = try await summary()
        #expect(before.links.count == 4)

        let copy = try await modelStore.write { try TrackedAppWriter.delete(appStoreID: 1, in: $0) }
        #expect(copy.keywordCount == 2)
        let deleted = try await summary()
        #expect(deleted.apps.count == 1)
        #expect(deleted.keywords.count == 2)
        #expect(deleted.ranks.count == 4)
        #expect(deleted.links.isEmpty)
        #expect(deleted.statuses.count == 2)
        #expect(deleted.attempts.count == 2)

        try await modelStore.write { try TrackedAppWriter.restore(copy, in: $0) }
        #expect(try await summary() == before)
    }

    @Test
    func anAppThatWasAddedAgainGetsItsKeywordsBack() async throws {
        try await insertApps()
        let copy = try await modelStore.write { try TrackedAppWriter.delete(appStoreID: 1, in: $0) }
        try await modelStore.write { modelContext in
            let storeApp = try #require(try modelContext.fetch(FetchDescriptor<StoreApp>()).first { $0.appStoreID == 1 })
            let app = TrackedApp(appStoreID: 1, storeApp: storeApp)
            modelContext.insert(app)
            try insertKeyword("budget 0", of: app, in: modelContext)
        }

        try await modelStore.write { try TrackedAppWriter.restore(copy, in: $0) }
        let after = try await summary()
        #expect(after.apps.count == 2)
        #expect(after.keywords.filter { $0.hasPrefix("1::") }.count == 2)
    }

    @Test
    func anAppComesBackWithoutItsFolderWhenThatIsGone() async throws {
        try await insertApps()
        let copy = try await modelStore.write { try TrackedAppWriter.delete(appStoreID: 1, in: $0) }
        try await modelStore.write { modelContext in
            for folder in try modelContext.fetch(FetchDescriptor<AppFolder>()) { modelContext.delete(folder) }
        }
        try await modelStore.write { try TrackedAppWriter.restore(copy, in: $0) }
        let hasFolder = try await modelStore.read { modelContext in
            try modelContext.fetch(FetchDescriptor<TrackedApp>()).contains { $0.folder != nil }
        }
        #expect(!hasFolder)
    }

    /// The sidebar holds the apps in the main context, while they are deleted in the background.
    @Test
    func theMainContextFollows() async throws {
        try await insertApps()
        let mainContext = container.mainContext
        let apps = try mainContext.fetch(FetchDescriptor<TrackedApp>())
        let app = try #require(apps.first { $0.appStoreID == 1 })
        #expect(app.keywordTracks.count == 2)

        let copy = try await modelStore.write { try TrackedAppWriter.delete(appStoreID: 1, in: $0) }
        #expect(try mainContext.fetch(FetchDescriptor<TrackedApp>()).map(\.appStoreID) == [2])
        // A view that is still on screen may read it once more.
        #expect(app.name == "App 1")
        #expect(app.isPinned)
        #expect(app.folder?.name == "Competitors")

        try await modelStore.write { try TrackedAppWriter.restore(copy, in: $0) }
        let restored = try #require(try mainContext.fetch(FetchDescriptor<TrackedApp>()).first { $0.appStoreID == 1 })
        #expect(restored.isPinned)
        #expect(restored.folder?.name == "Competitors")
        #expect(restored.name == "App 1")
        try mainContext.save()
    }
}
