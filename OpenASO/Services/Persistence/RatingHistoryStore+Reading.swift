import Foundation
import SwiftData

extension RatingHistoryStore {
    struct Cursor: Sendable {
        let observedAt: Date
        let identityKey: String
    }

    struct Page: Sendable {
        let records: [RatingHistoryRecord]
        let total: Int
    }

    enum RecentOrder: Sendable {
        case observationDate
        case ratingDate

        func precedes(_ lhs: RatingHistoryRecord, _ rhs: RatingHistoryRecord) -> Bool {
            if self == .ratingDate, lhs.ratingDate != rhs.ratingDate { return lhs.ratingDate > rhs.ratingDate }
            return lhs.observedAt == rhs.observedAt
                ? lhs.exactKey < rhs.exactKey : lhs.observedAt > rhs.observedAt
        }
    }

    /// Counts complete chunks from metadata and only decodes payloads that can
    /// contribute to this page. Date ranges cutting through chunks require
    /// decoding those boundary chunks to retain exact totals.
    static func page(appStoreID: Int64, storefronts: [String] = [],
                     from: Date = .distantPast, to: Date = .distantFuture,
                     after cursor: Cursor? = nil, limit: Int, in context: ModelContext) throws -> Page {
        try ModelContainerFactory.withReadTransaction(in: context) { context in
            precondition(limit > 0)
            var selection = Selection(limit: limit, order: .observationDate, cursor: cursor, from: from, to: to)
            var total = 0
            var complete: [RatingHistoryChunk] = []
            for chunk in try archives(appStoreIDs: [appStoreID], storefronts: storefronts, from: from, to: to, in: context) {
                let count: Int
                if chunk.firstObservedAt >= from && chunk.lastObservedAt <= to {
                    count = chunk.recordCount
                    complete.append(chunk)
                } else {
                    let values = try records(in: chunk)
                    count = values.count { $0.observedAt >= from && $0.observedAt <= to }
                    selection.add(values)
                }
                let (sum, overflows) = total.addingReportingOverflow(count)
                guard !overflows else { throw RatingHistoryError.invalidArchive(chunk.identityKey) }
                total = sum
            }
            try selection.read(complete)
            return Page(records: selection.values, total: total)
        }
    }

    /// Returns at most limitPerApp records for each app, retaining the requested
    /// logical-date or observation-time ordering without hydrating lifetime history.
    static func recent(appStoreIDs: [Int64], storefronts: [String] = [], limitPerApp: Int,
                       order: RecentOrder = .observationDate, requiresRatingCount: Bool = false,
                       in context: ModelContext) throws -> [RatingHistoryRecord] {
        try ModelContainerFactory.withReadTransaction(in: context) { context in
            guard !appStoreIDs.isEmpty, limitPerApp > 0 else { return [] }
            let chunks = try archives(appStoreIDs: appStoreIDs, storefronts: storefronts, in: context)
            return try Dictionary(grouping: chunks, by: \.appStoreID).values.flatMap { chunks in
                var selection = Selection(limit: limitPerApp, order: order, requiresRatingCount: requiresRatingCount)
                try selection.read(chunks)
                return selection.values
            }.sorted(by: order.precedes)
        }
    }

    private static func isAfter(_ value: RatingHistoryRecord, cursor: Cursor?) -> Bool {
        guard let cursor else { return true }
        return value.observedAt < cursor.observedAt
            || (value.observedAt == cursor.observedAt && value.exactKey > ExactText(cursor.identityKey))
    }

    /// The archives with records in this period, without their payloads.
    /// Expanding one later reads its payload alone.
    private static func archives(appStoreIDs: [Int64], storefronts: [String], from: Date = .distantPast,
                                 to: Date = .distantFuture, in context: ModelContext) throws -> [RatingHistoryChunk] {
        let filtersStorefront = !storefronts.isEmpty
        var descriptor = FetchDescriptor<RatingHistoryChunk>(predicate: #Predicate {
            appStoreIDs.contains($0.appStoreID) && (!filtersStorefront || storefronts.contains($0.storefront))
                && $0.firstObservedAt <= to && $0.lastObservedAt >= from
        })
        descriptor.propertiesToFetch = [\.identityKey, \.appStoreID, \.storefront, \.year,
            \.firstObservedAt, \.lastObservedAt, \.recordCount, \.formatVersion, \.uncompressedByteCount]
        let chunks = try context.fetch(descriptor)
        for chunk in chunks where !PackedRatingHistory.hasValidMetadata(
            recordCount: chunk.recordCount, formatVersion: chunk.formatVersion, byteCount: chunk.uncompressedByteCount
        ) {
            throw RatingHistoryError.invalidArchive(chunk.identityKey)
        }
        return chunks
    }

    private struct Selection {
        let limit: Int
        let order: RecentOrder
        var requiresRatingCount = false
        var cursor: Cursor? = nil
        var from: Date = .distantPast
        var to: Date = .distantFuture
        private(set) var values: [RatingHistoryRecord] = []

        /// Every record is in one archive only, so nothing is added twice.
        mutating func add(_ records: [RatingHistoryRecord]) {
            let last = values.count == limit ? values.last : nil
            let added = records.filter { record in
                record.observedAt >= from && record.observedAt <= to
                    && (!requiresRatingCount || record.ratingCount != nil) && isAfter(record, cursor: cursor)
                    && last.map { order.precedes(record, $0) } != false
            }.map(\.withExactAverage)
            guard !added.isEmpty else { return }
            values = Array((values + added).sorted(by: order.precedes).prefix(limit))
        }

        mutating func read(_ chunks: [RatingHistoryChunk]) throws {
            let ordered = chunks.sorted {
                if order == .ratingDate, $0.year != $1.year { return $0.year > $1.year }
                return $0.lastObservedAt > $1.lastObservedAt
            }
            for chunk in ordered {
                try Task.checkCancellation()
                if let cursor, chunk.firstObservedAt > cursor.observedAt { continue }
                if values.count == limit, let cutoff = values.last {
                    if order == .ratingDate {
                        if chunk.year < String(cutoff.ratingDate.prefix(4)) { continue }
                    } else if chunk.lastObservedAt < cutoff.observedAt { continue }
                }
                add(try records(in: chunk))
            }
        }
    }
}
