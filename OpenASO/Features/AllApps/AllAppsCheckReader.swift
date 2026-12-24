import Foundation
import SwiftData

/// The checks of one tracked keyword with the ranks of its app, oldest first.
struct TrackedKeywordChecks: Equatable, Sendable {
    let keywordID: String
    let appStoreID: Int64
    let queryKey: String
    let checks: [KeywordRankingCrawlSummary]
}

/// Reads the checks of all tracked keywords of all apps at once. It works on
/// several threads, because there can be more than ten thousand of them.
struct AllAppsCheckReader {
    enum Span: Equatable, Sendable {
        /// The last check and the one before.
        case lastTwoChecks
        /// All checks since a date, or every check without one.
        case since(Date?)
    }

    private struct Keyword: Sendable {
        let id: String
        let appStoreID: Int64
        let queryKey: String
    }

    /// Keywords of several apps can share their checks.
    private struct Rank: Hashable, Sendable {
        let queryKey: ExactText
        let appStoreID: Int64
    }

    private let keywords: [Keyword]
    private let appStoreIDs: [ExactText: Set<Int64>]
    private let context: ModelContext
    private var found: [Rank: [KeywordRankingCrawlSummary]] = [:]

    static func read(_ span: Span, now: Date = .now, in context: ModelContext) throws -> [TrackedKeywordChecks] {
        var reader = try AllAppsCheckReader(context)
        switch span {
        case .lastTwoChecks: try reader.readLastTwoChecks(now: now)
        case .since(let start): try reader.readChecks(since: start, now: now)
        }
        return reader.keywords.map { keyword in
            let rank = Rank(queryKey: ExactText(keyword.queryKey), appStoreID: keyword.appStoreID)
            let checks = reader.found[rank] ?? []
            return TrackedKeywordChecks(
                keywordID: keyword.id, appStoreID: keyword.appStoreID, queryKey: keyword.queryKey,
                checks: span == .lastTwoChecks ? checks.suffix(2) : checks
            )
        }
    }

    private init(_ context: ModelContext) throws {
        let container = context.container
        let apps = try context.fetch(FetchDescriptor<TrackedApp>()).map(\.appStoreID)
        keywords = try apps.batches(of: 10).concurrentMap(batchSize: 1) { apps in
            var descriptor = FetchDescriptor<TrackedAppKeyword>(predicate: #Predicate { apps.contains($0.appStoreID) })
            descriptor.propertiesToFetch = [\.identityKey, \.appStoreID]
            return try ModelContext(container).fetch(descriptor).map {
                Keyword(id: $0.identityKey, appStoreID: $0.appStoreID, queryKey: $0.queryKey)
            }
        }.flatMap { $0 }
        appStoreIDs = keywords.reduce(into: [:]) { $0[ExactText($1.queryKey), default: []].insert($1.appStoreID) }
        self.context = context
    }

    /// The database packs the checks of about a month together. The newest
    /// month usually has both, so the older ones stay on disk.
    private mutating func readLastTwoChecks(now: Date) throws {
        let period = RankingResultStore.period(of: now)
        for period in [period, period - 1] {
            try add(incompleteQueries.map { RankingResultChunk.key(queryKey: $0.value, period: period) })
        }

        // Keywords that nobody checked for a while.
        let known = Set([period, period - 1])
        var older = Dictionary(
            grouping: try RankingResultStore.versions(queryKeys: incompleteQueries.map(\.value), in: context)
        ) { ExactText($0.queryKey) }.mapValues { versions in
            let knownKeys = known.map { RankingResultChunk.key(queryKey: versions[0].queryKey, period: $0) }
            return versions.map(\.chunkKey).filter { !knownKeys.contains($0) }
        }
        while true {
            let next = incompleteQueries.compactMap { older[$0]?.popLast() }
            guard !next.isEmpty else { return }
            try add(next)
        }
    }

    private mutating func readChecks(since start: Date?, now: Date) throws {
        let queryKeys = appStoreIDs.keys.map(\.value)
        guard let start else {
            try add(RankingResultStore.versions(queryKeys: queryKeys, in: context).map(\.chunkKey))
            return
        }
        let periods = RankingResultStore.period(of: start)...RankingResultStore.period(of: now)
        try add(queryKeys.flatMap { queryKey in
            periods.map { RankingResultChunk.key(queryKey: queryKey, period: $0) }
        })
        found = found.mapValues { checks in checks.filter { $0.searchedAt >= start } }
    }

    /// The queries with fewer than two checks so far.
    private var incompleteQueries: [ExactText] {
        appStoreIDs.compactMap { queryKey, appStoreIDs in
            guard let appStoreID = appStoreIDs.first else { return nil }
            let count = found[Rank(queryKey: queryKey, appStoreID: appStoreID)]?.count ?? 0
            return count < 2 ? queryKey : nil
        }
    }

    private mutating func add(_ chunkKeys: [String]) throws {
        try Task.checkCancellation()
        let (container, appStoreIDs) = (context.container, appStoreIDs)
        let ranks = try chunkKeys.batches(of: 250).concurrentMap(batchSize: 1) { chunkKeys in
            let packedLists = try RankingResultStore.packedLists(chunkKeys: chunkKeys, in: ModelContext(container))
            return packedLists.flatMap { packed -> [(Rank, [KeywordRankingCrawlSummary])] in
                let queryKey = ExactText(packed.version.queryKey)
                // One damaged list must not hide all other apps.
                guard let lists = try? packed.expanded() else { return [] }
                return (appStoreIDs[queryKey] ?? []).map { appStoreID in
                    (Rank(queryKey: queryKey, appStoreID: appStoreID), lists.searches(rankingApp: appStoreID))
                }
            }
        }
        for (rank, months) in Dictionary(grouping: ranks.joined(), by: \.0) {
            found[rank] = Self.joined(months.map(\.1) + [found[rank] ?? []])
        }
    }

    /// The checks of several months, oldest first. The months come in any order, but they never overlap.
    static func joined(_ months: [[KeywordRankingCrawlSummary]]) -> [KeywordRankingCrawlSummary] {
        let months = months.filter { !$0.isEmpty }
        guard months.count > 1 else { return months.first ?? [] }
        return months.sorted { $0[0].searchedAt < $1[0].searchedAt }.flatMap(\.self)
    }
}
