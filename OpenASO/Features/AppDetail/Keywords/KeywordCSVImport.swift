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
        let keyword: AddKeywordsQueryResolver.Candidate
        let row: TrackedKeywordCSVRow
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
        var entriesByApp: [Int64: [Entry]] = [:]
        var appStoreIDs: [Int64] = []
        var seenKeys: Set<String> = []
        for row in rows {
            guard let (appStoreID, entry) = parse(row) else {
                result.summary.skippedInvalidCount += 1
                continue
            }
            guard seenKeys.insert(entry.keyword.trackIdentityKey(appStoreID: appStoreID)).inserted else {
                result.summary.skippedDuplicateCount += 1
                continue
            }
            if entriesByApp[appStoreID] == nil { appStoreIDs.append(appStoreID) }
            entriesByApp[appStoreID, default: []].append(entry)
        }

        for appStoreID in appStoreIDs {
            try add(entriesByApp[appStoreID] ?? [], toApp: appStoreID, result: &result, in: modelContext)
        }
        return result
    }

    private func parse(_ row: TrackedKeywordCSVRow) -> (Int64, Entry)? {
        let term = row.keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        let storefront = row.storeDomain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let appID = row.appID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty, !storefront.isEmpty, let appStoreID = appID.isEmpty ? appStoreID : Int64(appID) else {
            return nil
        }
        let platform = AppPlatform(rawValue: row.platform.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        return (appStoreID, Entry(
            keyword: .init(term: term, storefront: storefront, platform: platform ?? self.platform, notes: row.note),
            row: row
        ))
    }

    private func add(
        _ entries: [Entry], toApp appStoreID: Int64, result: inout Result, in modelContext: ModelContext
    ) throws {
        let trackedKeys = try AddKeywordsQueryResolver.existingTrackIdentityKeys(
            for: entries.map(\.keyword), appStoreID: appStoreID, in: modelContext
        )
        let newEntries = entries.filter { !trackedKeys.contains($0.keyword.trackIdentityKey(appStoreID: appStoreID)) }
        result.summary.skippedExistingCount += entries.count - newEntries.count
        guard let firstEntry = newEntries.first else { return }

        let app: TrackedApp
        if let trackedApp = try fetchApp(appStoreID, in: modelContext) {
            app = trackedApp
        } else {
            app = try createApp(appStoreID, for: firstEntry, in: modelContext)
            result.summary.createdAppCount += 1
            result.createdAppPlatforms.append(firstEntry.keyword.platform)
        }
        let names = newEntries.map { $0.row.appName.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let name = names.last(where: { !$0.isEmpty }), name != app.name { app.name = name }

        let tracks = try TrackedKeywordWriter.add(newEntries.map(\.keyword), toApp: appStoreID, in: modelContext)
        let rows = Dictionary(newEntries.map { ($0.keyword.trackIdentityKey(appStoreID: appStoreID), $0.row) }) { $1 }
        for track in tracks {
            guard let row = rows[track.identityKey] else { continue }
            apply(row, to: track, in: modelContext)
            try saveMetrics(of: row, for: track, in: modelContext)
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
    private func apply(_ row: TrackedKeywordCSVRow, to track: TrackedAppKeyword, in modelContext: ModelContext) {
        let resultCount = Int(row.appsInRanking)
        track.rankingAppCount = resultCount
        guard let updatedAt = TrackedKeywordCSVFormat.date(from: row.lastUpdate) else { return }

        track.lastRefreshAt = updatedAt
        let rank = Int(row.ranking).flatMap { $0 >= 1000 ? nil : $0 }
        modelContext.insert(TrackedKeywordDailyRanking(
            rank: rank,
            searchedAt: updatedAt,
            source: .iTunesFallback,
            resultCount: resultCount ?? rank ?? 0,
            keywordTrack: track
        ))
    }

    private func saveMetrics(
        of row: TrackedKeywordCSVRow, for track: TrackedAppKeyword, in modelContext: ModelContext
    ) throws {
        let (popularity, difficulty) = (Int(row.popularity), Int(row.difficulty))
        guard popularity != nil || difficulty != nil else { return }

        let queryKey = track.queryKey
        var descriptor = FetchDescriptor<KeywordDailyMetric>(predicate: #Predicate { $0.queryKey == queryKey })
        descriptor.fetchLimit = 1
        let metrics: KeywordDailyMetric
        if let stored = try modelContext.fetch(descriptor).first {
            metrics = stored
            metrics.keyword = track.term
            metrics.storefront = track.storefront
            metrics.platform = track.platform
            metrics.popularityScore = popularity
            metrics.difficultyScore = difficulty
            metrics.updatedAt = .distantPast
        } else {
            metrics = KeywordDailyMetric(
                queryKey: queryKey,
                keyword: track.term,
                storefront: track.storefront,
                platform: track.platform,
                popularityScore: popularity,
                difficultyScore: difficulty,
                source: .appleAdsPopularity,
                updatedAt: .distantPast
            )
            modelContext.insert(metrics)
        }
        metrics.notes = "Imported from CSV. Refresh to replace with current Apple Ads popularity."
    }
}
