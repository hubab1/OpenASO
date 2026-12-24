import Foundation
import Observation
import SwiftData

/// Keeps the keywords of the tracked apps in memory, so that every app opens
/// at once, and saves the changes a person makes to them.
@Observable
@MainActor
final class KeywordWorkspaceStore {
    /// How many keywords each app tracks, for the sidebar.
    private(set) var keywordCounts: [Int64: Int] = [:]
    /// What the last check of each app found, for the sidebar. Nil until it was
    /// read. An app without keywords is missing.
    private(set) var checkSummaries: [Int64: AppCheckSummary]?
    /// Grows after every read of all apps, so that pages over all apps follow.
    private(set) var readCount = 0

    @ObservationIgnored private let modelStore: BackgroundModelStore?
    @ObservationIgnored private let searchLimit: Int
    @ObservationIgnored private var workspaces: [Int64: KeywordWorkspaceModel] = [:]
    /// The app in each window.
    @ObservationIgnored private var openApps: [UUID: Int64] = [:]
    /// The apps that were on screen, the last one at the end.
    @ObservationIgnored private var shownApps: [Int64] = []
    /// Counts how often the database changed.
    @ObservationIgnored private var change = 0
    /// The change after which each app was last read.
    @ObservationIgnored private var readChanges: [Int64: Int] = [:]
    @ObservationIgnored private var changesTask: Task<Void, Never>?
    @ObservationIgnored private var readTask: Task<Void, Never>?

    /// - Parameter searchLimit: How many searches stay in memory. The default
    ///   takes about 60 MB, enough for 1,000 keywords with a year of daily searches.
    init(modelStore: BackgroundModelStore?, searchLimit: Int = 400_000) {
        self.modelStore = modelStore
        self.searchLimit = searchLimit
    }

    func workspace(for appStoreID: Int64) -> KeywordWorkspaceModel {
        if let workspace = workspaces[appStoreID] { return workspace }
        let workspace = KeywordWorkspaceModel(appStoreID: appStoreID) { [modelStore] previous in
            guard let modelStore else { throw Self.unavailable }
            return try await modelStore.read {
                try KeywordWorkspaceLoader.load(appStoreID: appStoreID, previous: previous, in: $0)
            }
        }
        workspaces[appStoreID] = workspace
        return workspace
    }

    // MARK: - Reading

    /// Reads the keywords of all apps, beginning with the first one in the
    /// sidebar, and again whenever this or another OpenASO process saves.
    func start() {
        guard changesTask == nil, let changes = modelStore?.changes() else { return }
        changesTask = Task { [weak self] in
            for await _ in changes {
                guard let self else { return }
                change += 1
                readChangedApps()
            }
        }
        readChangedApps()
    }

    /// Reads an app that a window shows now without waiting for the others.
    func show(_ appStoreID: Int64, in windowID: UUID) {
        openApps[windowID] = appStoreID
        shownApps.removeAll { $0 == appStoreID }
        shownApps.append(appStoreID)
        Task {
            await read(appStoreID)
            freeMemory()
        }
    }

    func close(_ windowID: UUID) {
        openApps[windowID] = nil
    }

    private func isOpen(_ appStoreID: Int64) -> Bool {
        openApps.values.contains(appStoreID)
    }

    /// A refresh saves many times in a row. Meanwhile only the apps on screen
    /// follow, at most once a second, and the others wait until it is done.
    private func readChangedApps() {
        guard readTask == nil else { return }
        readTask = Task {
            var round: Int
            repeat {
                round = change
                for appStoreID in shownApps.reversed() where isOpen(appStoreID) { await read(appStoreID) }
                let apps = await readApps()
                let summaryDuration = await ContinuousClock().measure { await readSummaries() }
                for appStoreID in apps where round == change && canKeep(appStoreID) {
                    await read(appStoreID)
                }
                // With thousands of keywords the pause is longer, so that a refresh keeps most of the Mac's power.
                if round != change { try? await Task.sleep(for: max(.seconds(1), summaryDuration * 4)) }
            } while round != change
            readTask = nil
        }
    }

    private func read(_ appStoreID: Int64) async {
        guard readChanges[appStoreID] != change else { return }
        readChanges[appStoreID] = change
        let didRead = await workspace(for: appStoreID).reload()
        if !didRead { readChanges[appStoreID] = nil }
    }

    /// Updates the keyword counts and returns the apps in sidebar order.
    private func readApps() async -> [Int64] {
        let apps = try? await modelStore?.read { modelContext in
            let sidebarOrder = [SortDescriptor(\TrackedApp.sidebarSortOrder), SortDescriptor(\TrackedApp.appStoreID)]
            return try modelContext.fetch(FetchDescriptor(sortBy: sidebarOrder)).map(\.appStoreID).map { appStoreID in
                let keywords = FetchDescriptor<TrackedAppKeyword>(predicate: #Predicate { $0.appStoreID == appStoreID })
                return (id: appStoreID, keywordCount: try modelContext.fetchCount(keywords))
            }
        }
        guard let apps else { return [] }
        let counts = Dictionary(apps.map { ($0.id, $0.keywordCount) }) { first, _ in first }
        if counts != keywordCounts { keywordCounts = counts }
        workspaces = workspaces.filter { counts[$0.key] != nil || isOpen($0.key) }
        return apps.map(\.id)
    }

    /// Reads the last two checks of every keyword at once.
    private func readSummaries() async {
        let summaries = try? await modelStore?.read {
            AppCheckSummary.summaries(of: try AllAppsCheckReader.read(.lastTwoChecks, in: $0))
        }
        // Without them the sidebar shows the number of keywords.
        let newSummaries = summaries ?? checkSummaries ?? [:]
        if newSummaries != checkSummaries { checkSummaries = newSummaries }
        readCount += 1
    }

    // MARK: - Memory

    private var searchCount: Int {
        workspaces.values.reduce(0) { $0 + $1.searchCount }
    }

    private func canKeep(_ appStoreID: Int64) -> Bool {
        workspaces[appStoreID]?.rows != nil || searchCount < searchLimit
    }

    /// Forgets the apps that were not on screen for the longest time.
    private func freeMemory() {
        var excess = searchCount - searchLimit
        let hiddenApps = workspaces.keys.filter { !shownApps.contains($0) } + shownApps.filter { !isOpen($0) }
        for appStoreID in hiddenApps where excess > 0 {
            guard let workspace = workspaces[appStoreID] else { continue }
            excess -= workspace.searchCount
            workspace.unload()
            readChanges[appStoreID] = nil
        }
    }

    // MARK: - Editing

    /// Tracks those keywords that the app does not have yet, and returns them.
    @discardableResult
    func add(
        _ keywords: [AddKeywordsQueryResolver.Candidate], toApp appStoreID: Int64
    ) async throws -> [KeywordTrackSnapshot] {
        let added = try await write {
            try TrackedKeywordWriter.add(keywords, toApp: appStoreID, in: $0).map(KeywordTrackSnapshot.init)
        }
        if !added.isEmpty { await workspace(for: appStoreID).reload() }
        return added
    }

    func delete(_ keywordIDs: Set<String>, ofApp appStoreID: Int64) async throws {
        try await workspace(for: appStoreID).save(.deletion(keywordIDs)) {
            try await write { try TrackedKeywordWriter.delete(identityKeys: keywordIDs, in: $0) }
        }
    }

    /// Brings deleted keywords back the way they were. Their ranks and their
    /// popularity never left the database.
    func restore(_ rows: [KeywordWorkspaceRow], ofApp appStoreID: Int64) async throws {
        let rowsByID = Dictionary(rows.map { ($0.id, $0) }) { first, _ in first }
        try await write { modelContext in
            let keywords = rows.map { $0.track.copy(in: $0.track.storefront) }
            for track in try TrackedKeywordWriter.add(keywords, toApp: appStoreID, in: modelContext) {
                guard let row = rowsByID[track.identityKey] else { continue }
                track.createdAt = row.track.createdAt
                track.lastRefreshAt = row.track.lastRefreshAt
                track.rankingAppCount = row.track.rankingAppCount

                let status = row.refreshStatus
                if let date = status.rankingUpdatedAt {
                    try TrackedKeywordRefreshStatusStore.set(
                        status.rankingMessage, domain: .ranking, for: track, updatedAt: date, in: modelContext
                    )
                }
                if let date = status.popularityUpdatedAt {
                    try TrackedKeywordRefreshStatusStore.set(
                        status.popularityMessage, domain: .popularity, for: track, updatedAt: date, in: modelContext
                    )
                }
            }
        }
        await workspace(for: appStoreID).reload()
    }

    /// Removes an app with its keywords. The copy brings both back.
    func deleteApp(_ appStoreID: Int64) async throws -> DeletedAppCopy {
        try await write { try TrackedAppWriter.delete(appStoreID: appStoreID, in: $0) }
    }

    func restoreApp(_ copy: DeletedAppCopy) async throws {
        try await write { try TrackedAppWriter.restore(copy, in: $0) }
    }

    func setNotes(_ notes: String, of keyword: KeywordTrackSnapshot) async throws {
        try await workspace(for: keyword.appStoreID).save(.notes(notes, keywordID: keyword.id)) {
            try await write { try TrackedKeywordWriter.setNotes(notes, of: keyword, in: $0) }
        }
    }

    private func write<Value: Sendable>(
        _ operation: @Sendable (ModelContext) throws -> Value
    ) async throws -> Value {
        guard let modelStore else { throw Self.unavailable }
        return try await modelStore.write(operation)
    }

    private nonisolated static var unavailable: OpenASOError {
        .providerUnavailable("The background model store is unavailable.")
    }
}
