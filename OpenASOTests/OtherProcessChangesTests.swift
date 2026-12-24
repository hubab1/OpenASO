import AppKit
import Foundation
import SwiftData
import Testing
@testable import OpenASO

/// The nightly check and the MCP server of an AI assistant save into the same
/// file from their own process. Two containers on one file stand for that.
@MainActor
struct OtherProcessChangesTests {
    private let file: TemporaryStore
    private let window: ModelContainer
    private let otherProcess: BackgroundModelStore

    init() throws {
        file = TemporaryStore()
        window = try ModelContainerFactory.makePersistentModelContainer(at: file.url)
        otherProcess = BackgroundModelStore(
            modelContainer: try ModelContainerFactory.makePersistentModelContainer(at: file.url)
        )
    }

    @Test func newRanksReachTheKeywordsTheSidebarAndAllApps() async throws {
        let yesterday = Date.now.addingTimeInterval(-86_400)
        try await otherProcess.write { context in
            let app = makeTrackedApp(1)
            context.insert(app)
            let track = try insertKeyword("meeting notes", of: app, in: context)
            try insertSearch(for: track, at: yesterday, apps: [7, 8, 1], in: context)
        }
        let store = KeywordWorkspaceStore(modelStore: BackgroundModelStore(modelContainer: window))
        store.start()
        store.show(1, in: UUID())
        try await eventually { store.workspace(for: 1).rows?.first?.currentRank == 3 }
        try await eventually { store.checkSummaries?[1]?.text == "1 keyword" }
        let readCount = store.readCount

        let now = Date.now
        try await otherProcess.write { context in
            let track = try #require(try context.fetch(FetchDescriptor<TrackedAppKeyword>()).first)
            try insertSearch(for: track, at: now, apps: [1, 7, 8], in: context)
        }
        try await eventually { store.workspace(for: 1).rows?.first?.currentRank == 1 }
        try await eventually { store.checkSummaries?[1]?.text == "1 up" }
        #expect(store.readCount > readCount)
        #expect(abs(try #require(store.lastCheckedAt).timeIntervalSince(now)) < 1)
    }

    /// The system can lose a message while the Mac sleeps.
    @Test func everythingIsReadAgainWhenTheAppBecomesActive() async throws {
        var count = 0
        let changes = BackgroundModelStore(modelContainer: window).changes()
        let observation = Task { for await _ in changes { count += 1 } }
        defer { observation.cancel() }
        // The task has to listen first.
        try await Task.sleep(for: .milliseconds(100))
        let before = count
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        try await eventually { count > before }
    }
}

/// A database file that goes away with the test.
private final class TemporaryStore {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
        .appendingPathComponent("OpenASO.store")

    init() {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }
}
