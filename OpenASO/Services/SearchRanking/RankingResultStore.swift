import Foundation
import SwiftData

/// Everything one `RankingResultChunk` row holds, independent of its model.
struct PackedRankingChunk: Equatable, Sendable {
    let queryKey: String
    let period: Int
    let firstObservedAt: Date
    let lastObservedAt: Date
    let crawlCount: Int
    let rankedAppCount: Int
    let formatVersion: Int
    let lists: PackedPayload
    let texts: PackedPayload
}

extension PackedRankingChunk {
    init(queryKey: String, period: Int, content: RankingResultContent) throws {
        let content = content.normalized()
        guard let first = content.crawls.first, let last = content.crawls.last else { throw PackedPayloadError.damaged }
        self.queryKey = queryKey
        self.period = period
        firstObservedAt = first.observedAt
        lastObservedAt = last.observedAt
        crawlCount = content.crawls.count
        rankedAppCount = content.crawls.reduce(0) { $0 + $1.entries.count }
        formatVersion = RankingResultStore.formatVersion
        lists = try PackedPayload(packing: content.encodedLists())
        texts = try PackedPayload(packing: content.encodedTexts())
        // Apple does not serve old result lists again, so read back what is
        // about to be stored before it replaces anything.
        guard try self.content() == content else { throw PackedPayloadError.damaged }
    }

    init(_ chunk: RankingResultChunk) {
        queryKey = chunk.queryKey
        period = chunk.period
        firstObservedAt = chunk.firstObservedAt
        lastObservedAt = chunk.lastObservedAt
        crawlCount = chunk.crawlCount
        rankedAppCount = chunk.rankedAppCount
        formatVersion = chunk.formatVersion
        lists = chunk.packedLists
        texts = chunk.packedTexts
    }

    var version: RankingChunkVersion { RankingChunkVersion(self) }

    func expandedLists() throws -> RankingResultLists {
        try RankingResultStore.requireSupported(formatVersion)
        return try RankingResultLists(lists.unpacked())
    }

    func expandedTexts() throws -> RankingResultTexts {
        try RankingResultStore.requireSupported(formatVersion)
        return try RankingResultTexts(texts.unpacked())
    }

    func content() throws -> RankingResultContent {
        try RankingResultContent(lists: expandedLists(), texts: expandedTexts())
    }

    func apply(to chunk: RankingResultChunk) {
        chunk.firstObservedAt = firstObservedAt
        chunk.lastObservedAt = lastObservedAt
        chunk.crawlCount = crawlCount
        chunk.rankedAppCount = rankedAppCount
        chunk.formatVersion = formatVersion
        chunk.lists = lists.data
        chunk.listsByteCount = lists.byteCount
        chunk.listsChecksum = lists.checksum
        chunk.texts = texts.data
        chunk.textsByteCount = texts.byteCount
        chunk.textsChecksum = texts.checksum
    }
}

private extension RankingResultChunk {
    var packedLists: PackedPayload {
        PackedPayload(data: lists, byteCount: listsByteCount, checksum: listsChecksum)
    }

    var packedTexts: PackedPayload {
        PackedPayload(data: texts, byteCount: textsByteCount, checksum: textsChecksum)
    }
}

/// Tells whether a chunk still holds what was read.
struct RankingChunkVersion: Equatable, Sendable {
    let chunkKey: String
    let queryKey: String
    fileprivate let formatVersion: Int
    private let listsChecksum: Int64
    private let textsChecksum: Int64

    fileprivate init(_ chunk: RankingResultChunk) {
        chunkKey = chunk.identityKey
        queryKey = chunk.queryKey
        formatVersion = chunk.formatVersion
        listsChecksum = chunk.listsChecksum
        textsChecksum = chunk.textsChecksum
    }

    fileprivate init(_ chunk: PackedRankingChunk) {
        chunkKey = RankingResultChunk.key(queryKey: chunk.queryKey, period: chunk.period)
        queryKey = chunk.queryKey
        formatVersion = chunk.formatVersion
        listsChecksum = chunk.lists.checksum
        textsChecksum = chunk.texts.checksum
    }

    fileprivate static var fetchedProperties: [PartialKeyPath<RankingResultChunk>] {
        [\.identityKey, \.queryKey, \.formatVersion, \.listsChecksum, \.textsChecksum]
    }
}

/// The packed lists of one chunk, copied out of its model so that they can be
/// expanded on any thread.
struct PackedRankingLists: Sendable {
    let version: RankingChunkVersion
    private let payload: PackedPayload

    fileprivate init(_ chunk: RankingResultChunk) {
        version = RankingChunkVersion(chunk)
        payload = chunk.packedLists
    }

    func expanded() throws -> RankingResultLists {
        try RankingResultStore.requireSupported(version.formatVersion)
        return try RankingResultLists(payload.unpacked())
    }
}

/// The stored result list of one crawl.
struct RankedAppList: Equatable, Sendable {
    /// Best position first, up to the requested limit.
    let apps: [RankedApp]
    /// How many apps the crawl holds, including those beyond the limit.
    let appCount: Int

    static let empty = RankedAppList(apps: [], appCount: 0)

    /// Whether this complete list has exactly these apps, positions and texts.
    func holds(_ other: [RankedApp]) -> Bool {
        appCount == other.count && apps.count == other.count && zip(apps, other).allSatisfy {
            $0.position == $1.position && RankingResultContent.Record($0) == RankingResultContent.Record($1)
        }
    }
}

/// Reads and writes the packed result lists of `RankingResultChunk`.
///
/// `RankingCrawlRecord` says that a search was run. The list it returned
/// lives in the chunk for the crawl's query and date.
enum RankingResultStore {
    static let formatVersion = 1
    /// Long enough for daily lists to share their app records, short enough
    /// that a refresh rewrites one small row.
    static let daysPerPeriod = 32
    private static let fetchBatchSize = 500

    static func period(of date: Date) -> Int {
        let day = RankingCrawlRecord.utcDayBucket(for: date)
        return Int((Double(day) / Double(daysPerPeriod)).rounded(.down))
    }

    static func chunkKey(of crawl: RankingCrawlRecord) -> String {
        RankingResultChunk.key(queryKey: crawl.queryKey, period: period(of: crawl.observedAt))
    }

    fileprivate static func requireSupported(_ version: Int) throws {
        guard version == formatVersion else { throw PackedPayloadError.unsupportedVersion(version) }
    }

    // MARK: - Writing

    /// Stores the complete list of one crawl in place of any earlier list for
    /// it. Call this after the crawl's own fields are final, because its query
    /// and date select the chunk. The caller owns the transaction.
    ///
    /// Pass the crawl's earlier observation key when this refresh changed it.
    static func replaceList(
        of crawl: RankingCrawlRecord, with apps: [RankedApp],
        previousObservationKey: String? = nil, in context: ModelContext
    ) throws {
        let period = period(of: crawl.observedAt)
        let key = RankingResultChunk.key(queryKey: crawl.queryKey, period: period)
        let existing = try context.fetch(FetchDescriptor<RankingResultChunk>(predicate: #Predicate { $0.identityKey == key }))
            .first(where: \.identityKey, isExactly: key)
        var content = try existing.map { try PackedRankingChunk($0).content() } ?? RankingResultContent()
        let observationKey = crawl.observationKey
        content.removeCrawls { $0.observationKey == observationKey || $0.observationKey == previousObservationKey }
        let entries = apps.map { app in
            RankingResultLists.Entry(position: app.position, record: content.number(of: .init(app)))
        }
        content.append(
            observationKey: observationKey, observedAt: crawl.observedAt, sourceRaw: crawl.sourceRaw,
            resultCount: crawl.resultCount, entries: entries
        )
        let packed = try PackedRankingChunk(queryKey: crawl.queryKey, period: period, content: content)
        let chunk = existing ?? RankingResultChunk(queryKey: crawl.queryKey, period: period)
        packed.apply(to: chunk)
        if existing == nil { context.insert(chunk) }
    }

    // MARK: - Reading

    /// Refreshes rewrite a chunk in place, also from other processes, and a
    /// context keeps the values it read first. Read from a new context unless
    /// the caller's own transaction has changes that are not saved yet.
    private static func reader(for context: ModelContext) -> ModelContext {
        context.hasChanges ? context : ModelContext(context.container)
    }

    /// The lists of several crawls by observation key. A crawl without a
    /// stored list is missing from the result.
    static func lists(
        of crawls: [RankingCrawlRecord], limit: Int = .max, in context: ModelContext
    ) throws -> [ExactText: RankedAppList] {
        let observationKeysByChunk = Dictionary(grouping: crawls) { ExactText(chunkKey(of: $0)) }
            .mapValues { Set($0.map(\.observationKey)) }
        let context = reader(for: context)
        var result: [ExactText: RankedAppList] = [:]
        for keys in observationKeysByChunk.keys.map(\.value).batches(of: fetchBatchSize) {
            let chunks = try context.fetch(FetchDescriptor<RankingResultChunk>(
                predicate: #Predicate { keys.contains($0.identityKey) }
            )).map { (observationKeysByChunk[$0.identityKey] ?? [], PackedRankingChunk($0)) }
            let found = try chunks.concurrentMap(batchSize: 4) { wanted, chunk in
                let lists = try chunk.expandedLists()
                let texts = try chunk.expandedTexts()
                return try lists.crawls.enumerated().filter { wanted.contains($0.element.observationKey) }.map { index, crawl in
                    let apps = try lists.entries(inCrawl: index, limit: limit).map {
                        try texts.app(record: $0.record, position: $0.position, appStoreID: lists.appStoreIDs[$0.record])
                    }
                    return (ExactText(crawl.observationKey), RankedAppList(apps: apps, appCount: crawl.appCount))
                }
            }
            for (key, list) in found.joined() { result[key] = list }
        }
        return result
    }

    static func list(
        of crawl: RankingCrawlRecord, limit: Int = .max, in context: ModelContext
    ) throws -> RankedAppList {
        try lists(of: [crawl], limit: limit, in: context)[crawl.observationKey] ?? .empty
    }

    /// The versions of all stored periods, oldest first for each query.
    static func versions(queryKeys: [String], in context: ModelContext) throws -> [RankingChunkVersion] {
        let context = reader(for: context)
        return try queryKeys.batches(of: fetchBatchSize).flatMap { keys in
            var descriptor = FetchDescriptor<RankingResultChunk>(
                predicate: #Predicate { keys.contains($0.queryKey) },
                sortBy: [SortDescriptor(\.queryKey), SortDescriptor(\.period)]
            )
            descriptor.propertiesToFetch = RankingChunkVersion.fetchedProperties
            return try context.fetch(descriptor).map(RankingChunkVersion.init)
        }
    }

    /// The keys of all periods with searches since `cutoff`.
    /// - Parameter queryKeys: Nil for all queries.
    static func chunkKeys(
        queryKeys: [String]? = nil, since cutoff: Date, in context: ModelContext
    ) throws -> [String] {
        let context = reader(for: context)
        func keys(where isIncluded: Predicate<RankingResultChunk>) throws -> [String] {
            var descriptor = FetchDescriptor(predicate: isIncluded)
            descriptor.propertiesToFetch = [\.identityKey]
            return try context.fetch(descriptor).map(\.identityKey)
        }
        guard let queryKeys else { return try keys(where: #Predicate { $0.lastObservedAt >= cutoff }) }
        return try queryKeys.batches(of: fetchBatchSize).flatMap { batch in
            try keys(where: #Predicate { batch.contains($0.queryKey) && $0.lastObservedAt >= cutoff })
        }
    }

    /// Packed lists of whole periods. Leaves the app names on disk.
    static func packedLists(chunkKeys: [String], in context: ModelContext) throws -> [PackedRankingLists] {
        let context = reader(for: context)
        return try chunkKeys.batches(of: fetchBatchSize).flatMap { keys in
            var descriptor = FetchDescriptor<RankingResultChunk>(predicate: #Predicate { keys.contains($0.identityKey) })
            descriptor.propertiesToFetch = packedListProperties
            return try context.fetch(descriptor).map(PackedRankingLists.init)
        }
    }

    /// Packed lists of all periods of one query, oldest first.
    static func packedLists(queryKey: String, in context: ModelContext) throws -> [PackedRankingLists] {
        var descriptor = FetchDescriptor<RankingResultChunk>(
            predicate: #Predicate { $0.queryKey == queryKey }, sortBy: [SortDescriptor(\.period)]
        )
        descriptor.propertiesToFetch = packedListProperties
        return try reader(for: context).fetch(descriptor).map(PackedRankingLists.init)
    }

    private static var packedListProperties: [PartialKeyPath<RankingResultChunk>] {
        RankingChunkVersion.fetchedProperties + [\.lists, \.listsByteCount]
    }

    /// Lists with their app names for whole periods.
    static func chunks(chunkKeys: [String], in context: ModelContext) throws -> [PackedRankingChunk] {
        let context = reader(for: context)
        return try chunkKeys.batches(of: fetchBatchSize).flatMap { keys in
            try context.fetch(FetchDescriptor<RankingResultChunk>(predicate: #Predicate { keys.contains($0.identityKey) }))
                .map(PackedRankingChunk.init)
        }
    }

    /// Lists with their app names for whole periods, oldest first for each
    /// query. The first period can start before `cutoff`.
    static func chunks(
        queryKeys: [String], since cutoff: Date, in context: ModelContext
    ) throws -> [PackedRankingChunk] {
        let context = reader(for: context)
        return try queryKeys.batches(of: fetchBatchSize).flatMap { keys in
            try context.fetch(FetchDescriptor<RankingResultChunk>(
                predicate: #Predicate { keys.contains($0.queryKey) && $0.lastObservedAt >= cutoff },
                sortBy: [SortDescriptor(\.queryKey), SortDescriptor(\.period)]
            )).map(PackedRankingChunk.init)
        }
    }
}
