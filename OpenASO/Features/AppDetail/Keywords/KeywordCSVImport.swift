import Foundation
import SwiftData

/// Tracks the keywords of a CSV file. Apps that are not tracked yet are added.
struct KeywordCSVImport: Sendable {
    /// The new keywords of one app.
    struct AddedKeywords: Sendable {
        let app: AppDetailRefreshAppSnapshot
        let identityKeys: [String]
    }

    struct Result: Sendable {
        var summary = TrackedKeywordCSVImportSummary()
        var addedKeywords: [AddedKeywords] = []
        /// One for each app that was added.
        var createdAppPlatforms: [AppPlatform] = []
    }

    private struct Entry {
        let appStoreID: Int64
        let keyword: AddKeywordsQueryResolver.Candidate
        let row: TrackedKeywordCSVRow

        var identityKey: String { keyword.trackIdentityKey(appStoreID: appStoreID) }
        var popularity: Int? { count(row.popularity) }
        var difficulty: Int? { count(row.difficulty) }
        var resultCount: Int? { count(row.appsInRanking) }
        /// Files write 1000 for an app that was not found.
        var rank: Int? { count(row.ranking).flatMap { 1..<1000 ~= $0 ? $0 : nil } }
        var hasMetrics: Bool { popularity != nil || difficulty != nil }

        private func count(_ text: String) -> Int? { Int(text).flatMap { $0 >= 0 ? $0 : nil } }
    }

    /// Rows without an app ID belong to this app.
    let appStoreID: Int64
    /// The device for rows without one.
    let platform: AppPlatform
    let appCatalogService: AppCatalogService

    @concurrent
    static func readRows(ofFileAt url: URL) async throws -> [TrackedKeywordCSVRow] {
        let didAccess = url.startAccessingSecurityScopedResource()
        defer {
            if didAccess { url.stopAccessingSecurityScopedResource() }
        }
        let data = try Data(contentsOf: url)
        let csv = String(decoding: data, as: UTF8.self)
        #if DEBUG
        print(TrackedKeywordCSVFormat.debugImportSummary(
            csv: csv,
            fileName: url.lastPathComponent,
            filePath: url.path,
            byteCount: data.count,
            didAccessSecurityScopedResource: didAccess
        ))
        #endif
        return try TrackedKeywordCSVFormat.decode(csv)
    }

    /// The caller owns the transaction.
    func add(_ rows: [TrackedKeywordCSVRow], in modelContext: ModelContext) throws -> Result {
        var result = Result()
        var entries: [Entry] = []
        var seenKeys: Set<String> = []
        for row in rows {
            guard let entry = parse(row) else {
                result.summary.skippedInvalidCount += 1
                continue
            }
            guard seenKeys.insert(entry.identityKey).inserted else {
                result.summary.skippedDuplicateCount += 1
                continue
            }
            entries.append(entry)
        }

        let trackedKeys = try Set(Dictionary(grouping: entries, by: \.appStoreID).flatMap { appStoreID, entries in
            try AddKeywordsQueryResolver.existingTrackIdentityKeys(
                for: entries.map(\.keyword), appStoreID: appStoreID, in: modelContext
            )
        })
        let newEntries = entries.filter { !trackedKeys.contains($0.identityKey) }
        result.summary.skippedExistingCount = entries.count - newEntries.count

        // Apps can share a search. The first row of the file decides how it is
        // written, and the last one which metrics it has.
        _ = try AddKeywordsQueryResolver.resolveQueries(for: newEntries.map(\.keyword), in: modelContext)
        let entriesByApp = Dictionary(grouping: newEntries, by: \.appStoreID)
        for entry in newEntries where !result.summary.importedAppIDs.contains(entry.appStoreID) {
            try add(entriesByApp[entry.appStoreID] ?? [], toApp: entry.appStoreID, result: &result, in: modelContext)
        }
        try saveMetrics(of: newEntries, in: modelContext)
        return result
    }

    private func parse(_ row: TrackedKeywordCSVRow) -> Entry? {
        let term = row.keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        let storefront = row.storeDomain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let appID = row.appID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty, !storefront.isEmpty, let appStoreID = appID.isEmpty ? appStoreID : Int64(appID) else {
            return nil
        }
        let platform = AppPlatform(rawValue: row.platform.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        return Entry(
            appStoreID: appStoreID,
            keyword: .init(term: term, storefront: storefront, platform: platform ?? self.platform, notes: row.note),
            row: row
        )
    }

    private func add(
        _ entries: [Entry], toApp appStoreID: Int64, result: inout Result, in modelContext: ModelContext
    ) throws {
        guard let firstEntry = entries.first else { return }
        let app: TrackedApp
        if let trackedApp = try fetchApp(appStoreID, in: modelContext) {
            app = trackedApp
        } else {
            app = try createApp(appStoreID, for: firstEntry, in: modelContext)
            result.summary.createdAppCount += 1
            result.createdAppPlatforms.append(firstEntry.keyword.platform)
        }
        let names = entries.map { $0.row.appName.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let name = names.last(where: { !$0.isEmpty }), name != app.name { app.name = name }

        let tracks = try TrackedKeywordWriter.add(entries.map(\.keyword), toApp: appStoreID, in: modelContext)
        let entriesByKey = Dictionary(entries.map { ($0.identityKey, $0) }) { $1 }
        for track in tracks {
            if let entry = entriesByKey[track.identityKey] { apply(entry, to: track, in: modelContext) }
        }
        result.summary.insertedCount += tracks.count
        result.summary.importedAppIDs.insert(appStoreID)
        result.addedKeywords.append(AddedKeywords(
            app: AppDetailRefreshAppSnapshot(app), identityKeys: tracks.map(\.identityKey)
        ))
    }

    // MARK: - Apps

    private func fetchApp(_ appStoreID: Int64, in modelContext: ModelContext) throws -> TrackedApp? {
        var descriptor = FetchDescriptor<TrackedApp>(predicate: #Predicate { $0.appStoreID == appStoreID })
        descriptor.fetchLimit = 1
        return try modelContext.fetch(descriptor).first
    }

    private func createApp(_ appStoreID: Int64, for entry: Entry, in modelContext: ModelContext) throws -> TrackedApp {
        let name = entry.row.appName.trimmingCharacters(in: .whitespacesAndNewlines)
        let storeApp = try appCatalogService.upsertStoreApp(
            from: ResolvedApp(
                appStoreID: appStoreID,
                bundleID: nil,
                name: name.isEmpty ? "App ID \(appStoreID)" : name,
                sellerName: nil,
                defaultPlatform: entry.keyword.platform
            ),
            in: modelContext
        )
        let lastPosition = try modelContext.fetch(FetchDescriptor<TrackedApp>())
            .filter { $0.folder == nil }
            .map(\.sidebarSortOrder)
            .max()
        let app = TrackedApp(
            appStoreID: appStoreID, storeApp: storeApp, sidebarSortOrder: lastPosition.map { $0 + 1 } ?? 0
        )
        modelContext.insert(app)
        return app
    }

    // MARK: - Values

    /// Takes over the rank from the file until the first refresh.
    private func apply(_ entry: Entry, to track: TrackedAppKeyword, in modelContext: ModelContext) {
        track.rankingAppCount = entry.resultCount
        guard let updatedAt = TrackedKeywordCSVFormat.date(from: entry.row.lastUpdate) else { return }

        track.lastRefreshAt = updatedAt
        modelContext.insert(TrackedKeywordDailyRanking(
            rank: entry.rank,
            searchedAt: updatedAt,
            source: .iTunesFallback,
            resultCount: entry.resultCount ?? entry.rank ?? 0,
            keywordTrack: track
        ))
    }

    private func saveMetrics(of entries: [Entry], in modelContext: ModelContext) throws {
        // The last row of each search that has any.
        let entries = Dictionary(entries.filter(\.hasMetrics).map { ($0.keyword.queryKey, $0) }) { $1 }
        let storedMetrics = try KeywordDailyMetric.byQueryKey(entries.keys, in: modelContext)

        for (queryKey, entry) in entries {
            let keyword = entry.keyword
            let metrics = storedMetrics[queryKey] ?? KeywordDailyMetric(
                queryKey: queryKey,
                keyword: keyword.term,
                storefront: keyword.storefront,
                platform: keyword.platform,
                popularityScore: nil,
                difficultyScore: nil,
                source: .appleAdsPopularity
            )
            metrics.keyword = keyword.term
            metrics.storefront = keyword.storefront
            metrics.platform = keyword.platform
            metrics.popularityScore = entry.popularity
            metrics.difficultyScore = entry.difficulty
            metrics.updatedAt = .distantPast
            metrics.notes = "Imported from CSV. Refresh to replace with current Apple Ads popularity."
            if storedMetrics[queryKey] == nil { modelContext.insert(metrics) }
        }
    }
}

struct TrackedKeywordCSVImportSummary: Equatable {
    var insertedCount = 0
    var skippedDuplicateCount = 0
    var skippedExistingCount = 0
    var skippedInvalidCount = 0
    var failedRowCount = 0
    var createdAppCount = 0
    var importedAppIDs: Set<Int64> = []

    var skippedRowsMessage: String {
        "Skipped \(skippedExistingCount) already tracked, \(skippedDuplicateCount) duplicate CSV, \(skippedInvalidCount) invalid row\(skippedInvalidCount == 1 ? "" : "s"), and \(failedRowCount) failed row\(failedRowCount == 1 ? "" : "s")."
    }

    var nothingImportedMessage: String {
        if skippedExistingCount == 0, skippedDuplicateCount == 0, skippedInvalidCount == 0, failedRowCount == 0 {
            return "No keyword rows were found in the CSV."
        }
        return "No new keyword tracks were imported. \(skippedRowsMessage)"
    }
}
