import CryptoKit
import Foundation
import SwiftData

/// The logical daily record is unchanged by archival. Keep the logical date
/// separate from observedAt, including imported dates and source evidence.
struct RatingHistoryRecord: Codable, Equatable, Sendable {
    var identityKey: String
    var appStoreID: Int64
    var storefront: String
    var ratingDate: String
    var ratingCount: Int?
    var averageRating: Double?
    var oneStarRatingCount: Int?
    var twoStarRatingCount: Int?
    var threeStarRatingCount: Int?
    var fourStarRatingCount: Int?
    var fiveStarRatingCount: Int?
    var observedAt: Date
    var submissionCount: Int
    var winningCount: Int
    var confidenceRaw: String?
    var sourceRaw: String
    var storeAppID: Int64?

    var source: AppStorefrontSource { AppStorefrontSource(rawValue: sourceRaw) ?? .appStorePage }
    var chunkKey: String {
        RatingHistoryChunk.key(appStoreID: appStoreID, storefront: storefront, year: String(ratingDate.prefix(4)))
    }
}

/// A day of the history or the latest rating of a country.
protocol StoredRating {
    var ratingCount: Int? { get }
    var averageRating: Double? { get }
    var oneStarRatingCount: Int? { get }
    var twoStarRatingCount: Int? { get }
    var threeStarRatingCount: Int? { get }
    var fourStarRatingCount: Int? { get }
    var fiveStarRatingCount: Int? { get }
    var source: AppStorefrontSource { get }
}

extension StoredRating {
    /// Older versions stored the average of the App Store page, which has one
    /// decimal only, and 0 for an app without ratings. A day then looked as if
    /// the average had changed.
    var exactAverageRating: Double? {
        guard ratingCount != 0 else { return nil }
        guard source == .appStorePage else { return averageRating }
        return AppStoreRatingCounts(
            oneStar: oneStarRatingCount, twoStar: twoStarRatingCount, threeStar: threeStarRatingCount,
            fourStar: fourStarRatingCount, fiveStar: fiveStarRatingCount
        ).average ?? averageRating
    }
}

extension RatingHistoryRecord: StoredRating {}
extension LatestAppRating: StoredRating {}

extension RatingHistoryRecord: ExactlyPacked {
    var texts: [String?] { [identityKey, storefront, ratingDate, confidenceRaw, sourceRaw] }

    /// Two days of one archive can differ in nothing but the bytes of a key.
    var exactKey: ExactText { ExactText(identityKey) }
}

extension RatingHistoryRecord {
    init(_ value: AppDailyRating) {
        identityKey = value.identityKey
        appStoreID = value.appStoreID
        storefront = value.storefront
        ratingDate = value.ratingDate
        ratingCount = value.ratingCount
        averageRating = value.averageRating
        oneStarRatingCount = value.oneStarRatingCount
        twoStarRatingCount = value.twoStarRatingCount
        threeStarRatingCount = value.threeStarRatingCount
        fourStarRatingCount = value.fourStarRatingCount
        fiveStarRatingCount = value.fiveStarRatingCount
        observedAt = value.observedAt
        submissionCount = value.submissionCount
        winningCount = value.winningCount
        confidenceRaw = value.confidenceRaw
        sourceRaw = value.sourceRaw
        storeAppID = value.storeApp?.appStoreID
    }

    init(_ result: AppStorefrontRatingResult, ratingDate: String?, submissionCount: Int,
         winningCount: Int, confidence: String?) {
        appStoreID = result.appStoreID
        storefront = result.storefront.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.ratingDate = ratingDate ?? LatestAppRating.ratingDateString(for: result.observedAt)
        identityKey = AppDailyRating.makeIdentityKey(appStoreID: appStoreID, storefront: storefront, ratingDate: self.ratingDate)
        ratingCount = result.ratingCount
        // Apple's lookup says 0 for an app without ratings.
        averageRating = result.ratingCount == 0 ? nil : result.averageRating
        oneStarRatingCount = result.ratingCounts?.oneStar
        twoStarRatingCount = result.ratingCounts?.twoStar
        threeStarRatingCount = result.ratingCounts?.threeStar
        fourStarRatingCount = result.ratingCounts?.fourStar
        fiveStarRatingCount = result.ratingCounts?.fiveStar
        observedAt = result.observedAt
        self.submissionCount = submissionCount
        self.winningCount = winningCount
        confidenceRaw = confidence
        sourceRaw = result.source.rawValue
        storeAppID = result.appStoreID
    }

    var scopeKey: String { LatestAppRating.makeIdentityKey(appStoreID: appStoreID, storefront: storefront) }

    var withExactAverage: RatingHistoryRecord {
        var record = self
        record.averageRating = exactAverageRating
        return record
    }

    mutating func retainStarCounts(from previous: RatingHistoryRecord) {
        oneStarRatingCount = previous.oneStarRatingCount
        twoStarRatingCount = previous.twoStarRatingCount
        threeStarRatingCount = previous.threeStarRatingCount
        fourStarRatingCount = previous.fourStarRatingCount
        fiveStarRatingCount = previous.fiveStarRatingCount
    }

    func apply(to model: LatestAppRating, storeApp: StoreApp?) {
        if model.ratingCount != ratingCount { model.ratingCount = ratingCount }
        if model.averageRating != averageRating { model.averageRating = averageRating }
        if model.oneStarRatingCount != oneStarRatingCount { model.oneStarRatingCount = oneStarRatingCount }
        if model.twoStarRatingCount != twoStarRatingCount { model.twoStarRatingCount = twoStarRatingCount }
        if model.threeStarRatingCount != threeStarRatingCount { model.threeStarRatingCount = threeStarRatingCount }
        if model.fourStarRatingCount != fourStarRatingCount { model.fourStarRatingCount = fourStarRatingCount }
        if model.fiveStarRatingCount != fiveStarRatingCount { model.fiveStarRatingCount = fiveStarRatingCount }
        if model.ratingDate != ratingDate { model.ratingDate = ratingDate }
        if model.observedAt != observedAt { model.observedAt = observedAt }
        if model.submissionCount != submissionCount { model.submissionCount = submissionCount }
        if model.winningCount != winningCount { model.winningCount = winningCount }
        if model.confidenceRaw != confidenceRaw { model.confidenceRaw = confidenceRaw }
        if model.sourceRaw != sourceRaw { model.sourceRaw = sourceRaw }
        if model.storeApp !== storeApp { model.storeApp = storeApp }
    }

    // Archives before schema V8 are positional JSON. Nulls keep their slots.
    init(from decoder: any Decoder) throws {
        var fields = try decoder.unkeyedContainer()
        identityKey = try fields.decode(String.self)
        appStoreID = try fields.decode(Int64.self)
        storefront = try fields.decode(String.self)
        ratingDate = try fields.decode(String.self)
        ratingCount = try fields.decode(Int?.self)
        averageRating = try fields.decode(Double?.self)
        oneStarRatingCount = try fields.decode(Int?.self)
        twoStarRatingCount = try fields.decode(Int?.self)
        threeStarRatingCount = try fields.decode(Int?.self)
        fourStarRatingCount = try fields.decode(Int?.self)
        fiveStarRatingCount = try fields.decode(Int?.self)
        observedAt = try fields.decode(Date.self)
        submissionCount = try fields.decode(Int.self)
        winningCount = try fields.decode(Int.self)
        confidenceRaw = try fields.decode(String?.self)
        sourceRaw = try fields.decode(String.self)
        storeAppID = try fields.decode(Int64?.self)
        guard fields.isAtEnd else {
            throw DecodingError.dataCorruptedError(in: fields, debugDescription: "Unknown rating history fields")
        }
    }

    func encode(to encoder: any Encoder) throws {
        var fields = encoder.unkeyedContainer()
        try fields.encode(identityKey)
        try fields.encode(appStoreID)
        try fields.encode(storefront)
        try fields.encode(ratingDate)
        try fields.encode(ratingCount)
        try fields.encode(averageRating)
        try fields.encode(oneStarRatingCount)
        try fields.encode(twoStarRatingCount)
        try fields.encode(threeStarRatingCount)
        try fields.encode(fourStarRatingCount)
        try fields.encode(fiveStarRatingCount)
        try fields.encode(observedAt)
        try fields.encode(submissionCount)
        try fields.encode(winningCount)
        try fields.encode(confidenceRaw)
        try fields.encode(sourceRaw)
        try fields.encode(storeAppID)
    }
}

enum RatingHistoryError: LocalizedError {
    case invalidArchive(String)
    case schemaUpgradeRequired

    var errorDescription: String? {
        switch self {
        case .schemaUpgradeRequired: "Upgrade this database before writing compressed rating history."
        case .invalidArchive(let key): "Rating history failed validation: \(key). No unvalidated source rows were removed."
        }
    }
}

/// Everything one `RatingHistoryChunk` row holds, independent of its model.
struct PackedRatingHistory: Equatable, Sendable {
    /// Positional JSON, written before schema V8 and repacked by its upgrade.
    static let jsonFormat = 1
    static let columnFormat = 2

    let appStoreID: Int64
    let storefront: String
    let year: String
    let firstObservedAt: Date
    let lastObservedAt: Date
    let recordCount: Int
    let formatVersion: Int
    let uncompressedByteCount: Int
    let digest: Data
    let payload: Data

    var identityKey: String { RatingHistoryChunk.key(appStoreID: appStoreID, storefront: storefront, year: year) }

    /// Row metadata is enough to page through archives, so reject values that
    /// cannot be right before trusting a row's counts and dates. In both
    /// formats, the time of a record alone takes eight bytes.
    static func hasValidMetadata(recordCount: Int, formatVersion: Int, byteCount: Int) -> Bool {
        recordCount > 0 && recordCount <= byteCount / 8 && (formatVersion == jsonFormat || formatVersion == columnFormat)
    }
}

extension PackedRatingHistory {
    init(_ chunk: RatingHistoryChunk) {
        appStoreID = chunk.appStoreID
        storefront = chunk.storefront
        year = chunk.year
        firstObservedAt = chunk.firstObservedAt
        lastObservedAt = chunk.lastObservedAt
        recordCount = chunk.recordCount
        formatVersion = chunk.formatVersion
        uncompressedByteCount = chunk.uncompressedByteCount
        digest = chunk.digest
        payload = chunk.payload
    }

    init(records: [RatingHistoryRecord], appStoreID: Int64, storefront: String, year: String) throws {
        let key = RatingHistoryChunk.key(appStoreID: appStoreID, storefront: storefront, year: year)
        let sorted = records.sorted { $0.exactKey < $1.exactKey }
        guard !sorted.isEmpty, zip(sorted, sorted.dropFirst()).allSatisfy({ $0.exactKey < $1.exactKey }),
              sorted.allSatisfy({ ExactText($0.chunkKey) == ExactText(key) }) else {
            throw RatingHistoryError.invalidArchive(key)
        }
        let bytes = RatingHistoryFormat.encode(sorted, appStoreID: appStoreID, storefront: storefront, year: year)
        let decoded = try RatingHistoryFormat.decode(bytes, appStoreID: appStoreID, storefront: storefront, year: year)
        guard decoded.count == sorted.count, zip(decoded, sorted).allSatisfy({ $0.isIdentical(to: $1) }) else {
            throw RatingHistoryError.invalidArchive(key)
        }
        let packed = try PackedPayload(packing: bytes)
        let dates = sorted.map(\.observedAt)
        self.appStoreID = appStoreID
        self.storefront = storefront
        self.year = year
        firstObservedAt = dates.min()!
        lastObservedAt = dates.max()!
        recordCount = sorted.count
        formatVersion = Self.columnFormat
        uncompressedByteCount = packed.byteCount
        digest = withUnsafeBytes(of: packed.checksum.littleEndian) { Data($0) }
        payload = packed.data
    }

    /// The daily records, ascending by identity key.
    func records() throws -> [RatingHistoryRecord] {
        guard Self.hasValidMetadata(
            recordCount: recordCount, formatVersion: formatVersion, byteCount: uncompressedByteCount
        ) else { throw RatingHistoryError.invalidArchive(identityKey) }
        let values = formatVersion == Self.jsonFormat ? try jsonRecords() : try columnRecords()
        let dates = values.map(\.observedAt)
        guard dates.count == recordCount, dates.min() == firstObservedAt, dates.max() == lastObservedAt else {
            throw RatingHistoryError.invalidArchive(identityKey)
        }
        return values
    }

    private func columnRecords() throws -> [RatingHistoryRecord] {
        guard digest.count == MemoryLayout<Int64>.size else { throw RatingHistoryError.invalidArchive(identityKey) }
        let checksum = digest.withUnsafeBytes { Int64(littleEndian: $0.loadUnaligned(as: Int64.self)) }
        let packed = PackedPayload(data: payload, byteCount: uncompressedByteCount, checksum: checksum)
        return try RatingHistoryFormat.decode(packed.unpacked(), appStoreID: appStoreID, storefront: storefront, year: year)
    }

    private func jsonRecords() throws -> [RatingHistoryRecord] {
        let data = try (payload as NSData).decompressed(using: .zlib) as Data
        guard data.count == uncompressedByteCount, Data(SHA256.hash(data: data)) == digest else {
            throw RatingHistoryError.invalidArchive(identityKey)
        }
        let values = try JSONDecoder().decode([RatingHistoryRecord].self, from: data)
        let key = identityKey
        guard Set(values.map(\.exactKey)).count == values.count,
              values.allSatisfy({ $0.chunkKey == key }) else {
            throw RatingHistoryError.invalidArchive(key)
        }
        return values.sorted { $0.exactKey < $1.exactKey }
    }
}

extension RatingHistoryChunk {
    fileprivate func hold(_ history: PackedRatingHistory) {
        payload = history.payload
        digest = history.digest
        uncompressedByteCount = history.uncompressedByteCount
        formatVersion = history.formatVersion
        recordCount = history.recordCount
        firstObservedAt = history.firstObservedAt
        lastObservedAt = history.lastObservedAt
    }
}

enum RatingHistoryStore {
    static func records(in chunk: RatingHistoryChunk) throws -> [RatingHistoryRecord] {
        let packed = PackedRatingHistory(chunk)
        guard packed.identityKey == chunk.identityKey else { throw RatingHistoryError.invalidArchive(chunk.identityKey) }
        return try packed.records()
    }

    static func replace(_ records: [RatingHistoryRecord], in chunk: RatingHistoryChunk) throws {
        chunk.hold(try PackedRatingHistory(
            records: records, appStoreID: chunk.appStoreID, storefront: chunk.storefront, year: chunk.year
        ))
    }

    static func fetch(
        appStoreIDs: [Int64], storefronts: [String] = [],
        from: Date = .distantPast, to: Date = .distantFuture,
        in context: ModelContext
    ) throws -> [RatingHistoryRecord] {
        guard !appStoreIDs.isEmpty else { return [] }
        let filtersStorefront = !storefronts.isEmpty
        let chunks = try context.fetch(FetchDescriptor<RatingHistoryChunk>(predicate: #Predicate {
            appStoreIDs.contains($0.appStoreID)
                && (!filtersStorefront || storefronts.contains($0.storefront))
                && $0.firstObservedAt <= to && $0.lastObservedAt >= from
        }))
        return try chunks.flatMap(records)
            .filter { $0.observedAt >= from && $0.observedAt <= to }
            .map(\.withExactAverage)
            .sorted(by: RecentOrder.observationDate.precedes)
    }

    struct Observation: Sendable {
        let record: RatingHistoryRecord
        let replacesStarCounts: Bool

        init(_ result: AppStorefrontRatingResult, ratingDate: String? = nil,
             submissionCount: Int = 1, winningCount: Int = 1, confidence: String? = "single_source") {
            record = RatingHistoryRecord(result, ratingDate: ratingDate, submissionCount: submissionCount,
                                         winningCount: winningCount, confidence: confidence)
            replacesStarCounts = result.ratingCounts != nil
        }
    }

    /// Mutates only the caller's transaction, which commits or rolls back these
    /// changes with its other work. Each observation goes straight into the
    /// archive of its app, storefront and year, which holds one record per
    /// logical day. No other archive is read or rewritten.
    /// Shared stores use BackgroundModelStore.write for transaction-wide access.
    static func ingest(
        _ observations: [Observation], storeApps: [Int64: StoreApp],
        acceptsEqualTimestamps: Bool = true, in context: ModelContext
    ) throws {
        guard !observations.isEmpty else { return }
        guard context.container.schema.entities.contains(where: { $0.name == "RatingHistoryChunk" }) else {
            throw RatingHistoryError.schemaUpgradeRequired
        }
        func isOutdated(_ date: Date, by record: RatingHistoryRecord) -> Bool {
            date < record.observedAt || (acceptsEqualTimestamps && date == record.observedAt)
        }
        let scopes = observations.map(\.record.scopeKey)
        let archiveKeys = observations.map(\.record.chunkKey)
        let requestedScopes = Array(Set(scopes)), requestedKeys = Array(Set(archiveKeys))
        let latestByScope = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<LatestAppRating>(
            predicate: #Predicate { requestedScopes.contains($0.identityKey) }
        )).map { ($0.identityKey, $0) })
        var archives = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<RatingHistoryChunk>(
            predicate: #Predicate { requestedKeys.contains($0.identityKey) }
        )).map { ($0.identityKey, try OpenArchive($0)) })
        var latestUpdates: [String: RatingHistoryRecord] = [:]

        for ((observation, scope), archiveKey) in zip(zip(observations, scopes), archiveKeys) {
            var record = observation.record
            let previous = archives[archiveKey]?.record(for: record.exactKey)
            let knownCount = previous?.ratingCount ?? latestUpdates[scope]?.ratingCount ?? latestByScope[scope]?.ratingCount
            // A value without a rating count would hide the count that is known.
            if record.ratingCount == nil, knownCount != nil { continue }
            if let previous {
                guard isOutdated(previous.observedAt, by: record) else { continue }
                if !observation.replacesStarCounts { record.retainStarCounts(from: previous) }
            }
            archives[archiveKey, default: OpenArchive()].set(record)

            let latest = latestByScope[scope]
            if let date = latestUpdates[scope]?.observedAt ?? latest?.observedAt, !isOutdated(date, by: record) { continue }
            var latestRecord = observation.record
            if !observation.replacesStarCounts {
                if let previous = latestUpdates[scope] { latestRecord.retainStarCounts(from: previous) }
                else if let latest {
                    latestRecord.oneStarRatingCount = latest.oneStarRatingCount
                    latestRecord.twoStarRatingCount = latest.twoStarRatingCount
                    latestRecord.threeStarRatingCount = latest.threeStarRatingCount
                    latestRecord.fourStarRatingCount = latest.fourStarRatingCount
                    latestRecord.fiveStarRatingCount = latest.fiveStarRatingCount
                }
            }
            latestUpdates[scope] = latestRecord
        }

        // Pack and check every changed archive before the first row changes.
        let changes = try archives.filter(\.value.isChanged).sorted { $0.key < $1.key }
            .map { ($0.value.row, try $0.value.packed()) }
        for (row, history) in changes {
            let row = row ?? RatingHistoryChunk(
                appStoreID: history.appStoreID, storefront: history.storefront, year: history.year
            )
            row.hold(history)
            if row.modelContext == nil { context.insert(row) }
        }
        for (scope, record) in latestUpdates {
            let app = record.storeAppID.flatMap { storeApps[$0] }
            let latest = latestByScope[scope] ?? LatestAppRating(
                appStoreID: record.appStoreID, storefront: record.storefront,
                ratingCount: record.ratingCount, averageRating: record.averageRating, storeApp: app
            )
            if latest.modelContext == nil { context.insert(latest) }
            record.apply(to: latest, storeApp: app)
        }
    }

    /// An archive whose records an ingestion reads and changes.
    private struct OpenArchive {
        private(set) var row: RatingHistoryChunk?
        /// Ascending by key, so a new day nearly always comes last.
        private var records: [RatingHistoryRecord] = []
        private(set) var isChanged = false

        init() {}

        init(_ row: RatingHistoryChunk) throws {
            self.row = row
            records = try RatingHistoryStore.records(in: row)
        }

        /// The last record that does not come behind this key.
        private func position(of key: ExactText) -> Int? { records.lastIndex { $0.exactKey <= key } }

        func record(for key: ExactText) -> RatingHistoryRecord? {
            guard let position = position(of: key), records[position].exactKey == key else { return nil }
            return records[position]
        }

        mutating func set(_ record: RatingHistoryRecord) {
            let position = position(of: record.exactKey)
            if let position, records[position].exactKey == record.exactKey {
                guard !records[position].isIdentical(to: record) else { return }
                records[position] = record
            } else {
                records.insert(record, at: position.map { $0 + 1 } ?? 0)
            }
            isChanged = true
        }

        func packed() throws -> PackedRatingHistory {
            let first = records[0]
            return try PackedRatingHistory(
                records: records, appStoreID: first.appStoreID, storefront: first.storefront,
                year: String(first.ratingDate.prefix(4))
            )
        }
    }

    /// Explicit scope clearing only; provider unavailability must preserve history.
    static func remove(appStoreID: Int64, storefront: String, in context: ModelContext) throws {
        let chunks = try context.fetch(FetchDescriptor<RatingHistoryChunk>(predicate: #Predicate {
            $0.appStoreID == appStoreID && $0.storefront == storefront
        }))
        let live = try context.fetch(FetchDescriptor<AppDailyRating>(predicate: #Predicate {
            $0.appStoreID == appStoreID && $0.storefront == storefront
        }))
        let latest = try context.fetch(FetchDescriptor<LatestAppRating>(predicate: #Predicate {
            $0.appStoreID == appStoreID && $0.storefront == storefront
        }))
        // Fetch every representation before staging changes. The caller owns
        // the save/rollback, just as with ingestion.
        for chunk in chunks { context.delete(chunk) }
        for value in live { context.delete(value) }
        for value in latest { context.delete(value) }
    }
}
