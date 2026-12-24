import Foundation
import SwiftData

/// What came in with a file, so that it can be taken back.
struct KeywordImportRecord: Sendable {
    /// The new keywords of one app.
    struct AddedKeywords: Sendable {
        let app: AppDetailRefreshAppSnapshot
        var identityKeys: [String]
    }

    struct AddedApp: Sendable {
        let id: Int64
        let platform: AppPlatform
    }

    fileprivate(set) var keywords: [AddedKeywords] = []
    fileprivate(set) var apps: [AddedApp] = []
    fileprivate(set) var notes: [KeywordImportPlan.ChangedNotes] = []
    /// The searches whose popularity is from the file.
    fileprivate(set) var metricKeys: [String] = []
    /// When the last keywords were saved.
    fileprivate(set) var savedAt = Date.distantPast

    var keywordCount: Int { keywords.reduce(0) { $0 + $1.identityKeys.count } }
    var isEmpty: Bool { keywordCount == 0 && notes.isEmpty && apps.isEmpty }

    /// "33 keywords imported. Ranks are being checked."
    var message: String {
        let notesText = "\(DisplayText.count(notes.count, "note")) updated"
        guard keywordCount > 0 else { return notesText }
        let text = "\(DisplayText.count(keywordCount, "keyword")) imported"
        let rankText = keywordCount == 1 ? "Its rank is being checked." : "Ranks are being checked."
        return "\(text)\(notes.isEmpty ? "" : ", \(notesText)"). \(rankText)"
    }

    fileprivate mutating func add(_ record: KeywordImportRecord) {
        for added in record.keywords {
            if let index = keywords.firstIndex(where: { $0.app.appStoreID == added.app.appStoreID }) {
                keywords[index].identityKeys += added.identityKeys
            } else {
                keywords.append(added)
            }
        }
        apps += record.apps
        notes += record.notes
        metricKeys += record.metricKeys
        savedAt = max(savedAt, record.savedAt)
    }
}

/// Saves the keywords of a file in small steps, so that other changes don't
/// wait for a long file.
struct KeywordImporter: Sendable {
    let modelStore: BackgroundModelStore

    private static let batchSize = 500
    private static let importedMetricNote = "From an imported file."

    /// Tracks the new keywords. Apps that are not tracked yet are added. When it
    /// fails or is cancelled, everything is as before.
    /// - Parameter progress: Gets the number of saved keywords.
    func run(
        _ plan: KeywordImportPlan, updatesNotes: Bool, progress: @MainActor (Int) -> Void = { _ in }
    ) async throws -> KeywordImportRecord {
        var record = KeywordImportRecord()
        do {
            for app in plan.apps {
                for keywords in app.newKeywords.batches(of: Self.batchSize) {
                    try Task.checkCancellation()
                    record.add(try await modelStore.write { try Self.add(keywords, to: app, in: $0) })
                    await progress(record.keywordCount)
                }
            }
            if updatesNotes {
                for notes in plan.changedNotes.batches(of: Self.batchSize) {
                    try Task.checkCancellation()
                    let updated = try await modelStore.write { modelContext in
                        try Self.setNotes(notes.map { ($0, from: $0.current, to: $0.new) }, in: modelContext)
                    }
                    record.notes += updated
                }
            }
            try Task.checkCancellation()
            return record
        } catch {
            // This task may be cancelled, and taking back must not be.
            let saved = record
            _ = await Task { try await takeBack(saved, deletesApps: true) }.result
            throw error
        }
    }

    /// Removes exactly what came in. Notes that were changed since stay, and so do keywords that were removed and
    /// added again.
    /// - Parameter deletesApps: The sidebar shows added apps soon, and has to
    ///   delete them itself then.
    /// - Returns: The added apps that have no keywords any more.
    @discardableResult
    func takeBack(_ record: KeywordImportRecord, deletesApps: Bool = false) async throws -> [Int64] {
        for keys in record.keywords.flatMap(\.identityKeys).batches(of: Self.batchSize) {
            try await modelStore.write {
                try TrackedKeywordWriter.delete(identityKeys: Set(keys), addedUntil: record.savedAt, in: $0)
            }
        }
        return try await modelStore.write { modelContext in
            _ = try Self.setNotes(record.notes.map { ($0, from: $0.new, to: $0.current) }, in: modelContext)
            for keys in record.metricKeys.batches(of: Self.batchSize) {
                // A refresh since then has replaced the values and the text.
                let importedNote = Self.importedMetricNote
                for metric in try modelContext.fetch(FetchDescriptor<KeywordDailyMetric>(
                    predicate: #Predicate { keys.contains($0.queryKey) && $0.notes == importedNote }
                )) {
                    modelContext.delete(metric)
                }
            }
            return try record.apps.map(\.id).filter { appStoreID in
                let keywords = FetchDescriptor<TrackedAppKeyword>(predicate: #Predicate { $0.appStoreID == appStoreID })
                guard try modelContext.fetchCount(keywords) == 0 else { return false }
                if deletesApps, let app = try Self.trackedApp(appStoreID, in: modelContext) { modelContext.delete(app) }
                return true
            }
        }
    }

    // MARK: - Keywords

    private static func add(
        _ keywords: [KeywordImportPlan.Keyword], to app: KeywordImportPlan.App, in modelContext: ModelContext
    ) throws -> KeywordImportRecord {
        var record = KeywordImportRecord()
        guard let first = keywords.first else { return record }

        let trackedApp: TrackedApp
        if let app = try Self.trackedApp(app.id, in: modelContext) {
            trackedApp = app
        } else {
            trackedApp = try add(app, platform: first.candidate.platform, in: modelContext)
            record.apps.append(.init(id: app.id, platform: first.candidate.platform))
        }

        let tracks = try TrackedKeywordWriter.add(keywords.map(\.candidate), toApp: app.id, in: modelContext)
        let rows = Dictionary(keywords.map { ($0.candidate.trackIdentityKey(appStoreID: app.id), $0.row) }) { first, _ in first }
        for track in tracks {
            if let check = rows[track.identityKey]?.check { insert(check, of: track, in: modelContext) }
        }
        record.metricKeys = try insertMetrics(of: tracks, from: rows, in: modelContext)
        record.keywords = [.init(app: AppDetailRefreshAppSnapshot(trackedApp), identityKeys: tracks.map(\.identityKey))]
        record.savedAt = .now
        return record
    }

    /// The rank of the file shows until the first check. `lastRefreshAt` stays
    /// empty, so that the daily refresh doesn't take it for a check of this Mac.
    private static func insert(
        _ check: TrackedKeywordCSVRow.Check, of track: TrackedAppKeyword, in modelContext: ModelContext
    ) {
        track.rankingAppCount = check.appCount
        modelContext.insert(TrackedKeywordDailyRanking(
            rank: check.rank,
            searchedAt: check.date,
            source: .importedFile,
            resultCount: check.appCount ?? check.rank ?? 0,
            keywordTrack: track
        ))
    }

    /// Takes over popularity and difficulty where OpenASO has none. They are
    /// shared by all apps and research projects with the same keyword.
    private static func insertMetrics(
        of tracks: [TrackedAppKeyword], from rows: [String: TrackedKeywordCSVRow], in modelContext: ModelContext
    ) throws -> [String] {
        var knownKeys = Set(try KeywordDailyMetric.byQueryKey(tracks.map(\.queryKey), in: modelContext).keys)

        return tracks.compactMap { track in
            guard !knownKeys.contains(track.queryKey), let row = rows[track.identityKey] else { return nil }
            let (popularity, difficulty) = (row.score(row.popularity), row.score(row.difficulty))
            guard popularity != nil || difficulty != nil else { return nil }
            knownKeys.insert(track.queryKey)
            let metric = KeywordDailyMetric(
                queryKey: track.queryKey,
                keyword: track.term,
                storefront: track.storefront,
                platform: track.platform,
                popularityScore: popularity,
                difficultyScore: difficulty,
                source: .appleAdsPopularity,
                updatedAt: row.check?.date ?? .distantPast
            )
            metric.notes = importedMetricNote
            modelContext.insert(metric)
            return track.queryKey
        }
    }

    // MARK: - Notes

    /// Leaves notes alone that are no longer `from`, and returns the others.
    private static func setNotes(
        _ changes: [(notes: KeywordImportPlan.ChangedNotes, from: String, to: String)], in modelContext: ModelContext
    ) throws -> [KeywordImportPlan.ChangedNotes] {
        try changes.batches(of: batchSize).flatMap { changes -> [KeywordImportPlan.ChangedNotes] in
            let keys = changes.map(\.notes.keywordID)
            let tracks = try modelContext.fetch(FetchDescriptor<TrackedAppKeyword>(
                predicate: #Predicate { keys.contains($0.identityKey) }
            ))
            let tracksByKey = Dictionary(tracks.map { ($0.identityKey, $0) }) { first, _ in first }
            return changes.compactMap { change in
                guard let track = tracksByKey[change.notes.keywordID], track.notes == change.from else { return nil }
                track.notes = change.to
                return change.notes
            }
        }
    }

    // MARK: - Apps

    private static func trackedApp(_ appStoreID: Int64, in modelContext: ModelContext) throws -> TrackedApp? {
        var descriptor = FetchDescriptor<TrackedApp>(predicate: #Predicate { $0.appStoreID == appStoreID })
        descriptor.fetchLimit = 1
        return try modelContext.fetch(descriptor).first
    }

    /// Adds an app at the end of the sidebar.
    private static func add(
        _ app: KeywordImportPlan.App, platform: AppPlatform, in modelContext: ModelContext
    ) throws -> TrackedApp {
        let appStoreID = app.id
        var knownApps = FetchDescriptor<StoreApp>(predicate: #Predicate { $0.appStoreID == appStoreID })
        knownApps.fetchLimit = 1
        let storeApp: StoreApp
        if let knownApp = try modelContext.fetch(knownApps).first {
            storeApp = knownApp
        } else {
            storeApp = StoreApp(
                appStoreID: appStoreID, bundleID: nil, name: app.name, sellerName: nil, iconURLString: nil,
                defaultPlatform: platform, lastMetadataRefreshAt: .distantPast
            )
            modelContext.insert(storeApp)
        }
        let lastPosition = try modelContext.fetch(FetchDescriptor<TrackedApp>())
            .filter { $0.folder == nil }
            .map(\.sidebarSortOrder)
            .max()
        let trackedApp = TrackedApp(
            appStoreID: appStoreID, storeApp: storeApp, sidebarSortOrder: lastPosition.map { $0 + 1 } ?? 0
        )
        modelContext.insert(trackedApp)
        return trackedApp
    }
}

extension TrackedKeywordCSVRow {
    struct Check: Equatable, Sendable {
        /// Nil when the app was not ranked.
        let rank: Int?
        let date: Date
        let appCount: Int?
    }

    /// The last check that the file knows. Files of older versions have the
    /// rank 1000 when the app was not ranked.
    var check: Check? {
        guard status != KeywordCheckStatus.notChecked.rawValue,
              let date = CSVTable.date(from: lastUpdate), date <= .now
        else { return nil }
        let number = Self.number(ranking)
        guard ranking.isEmpty || number != nil else { return nil }
        let rank = number.flatMap { (1..<1000).contains($0) ? $0 : nil }
        let appCount = Self.number(appsInRanking).flatMap { $0 >= 0 ? $0 : nil }
        return Check(rank: rank, date: date, appCount: appCount)
    }

    /// A popularity or difficulty, which are from 0 to 100.
    fileprivate func score(_ text: String) -> Int? {
        Self.number(text).flatMap { (0...100).contains($0) ? $0 : nil }
    }

    /// Some spreadsheets write whole numbers as "7.0".
    private static func number(_ text: String) -> Int? {
        Int(text) ?? Double(text).flatMap { Int(exactly: $0) }
    }
}
