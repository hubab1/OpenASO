import Foundation

/// One app exactly as a search result listed it.
struct RankedApp: Equatable, Sendable {
    let position: Int
    let appStoreID: Int64
    let bundleID: String?
    let name: String
    let subtitle: String?
    let sellerName: String?
}

extension RankedApp {
    init(_ item: SearchRankingItem) {
        self.init(
            position: item.position, appStoreID: item.appStoreID, bundleID: item.bundleID, name: item.name,
            subtitle: item.subtitle, sellerName: item.sellerName
        )
    }
}

// The lists of one query repeat almost the same apps every day. A chunk
// stores each distinct app record once, and every list as numbers into that
// table. An app gets a new record whenever its name, subtitle, seller or
// bundle identifier changes, so older lists keep the text they were seen with.
//
// `RankingResultLists` holds the crawls, the table's app identifiers and the
// positions. `RankingResultTexts` holds the matching names. Rank history only
// needs the first, which is why the two are stored apart.

/// Expanded crawls of one chunk. Positions stay packed until they are asked
/// for, because most callers only want the rank of one app.
struct RankingResultLists: Sendable {
    struct Crawl: Equatable, Sendable {
        let observationKey: String
        let observedAt: Date
        let sourceRaw: String
        let resultCount: Int
        let appCount: Int

        var source: RankingSource { RankingSource(rawValue: sourceRaw) ?? .iTunesFallback }

        var isTrackedRecovery: Bool {
            observationKey.hasPrefix(RankingCrawlRecord.trackedRecoveryObservationKeyPrefix)
        }
    }

    struct Entry: Equatable, Sendable {
        let position: Int
        /// Index into `appStoreIDs` and into `RankingResultTexts`.
        let record: Int
    }

    /// Sorted by observation date.
    let crawls: [Crawl]
    let appStoreIDs: [Int64]
    /// Nil where a list holds positions 1, 2, 3 and so on without a gap.
    private let positions: [[Int]?]
    private let recordOffsets: [Int]
    private let usesWideRecords: Bool
    private let bytes: [UInt8]

    init(_ bytes: [UInt8]) throws {
        var reader = PackedReader(bytes)
        let crawlCount = try reader.readElementCount()
        var crawls: [Crawl] = []
        var positions: [[Int]?] = []
        crawls.reserveCapacity(crawlCount)
        positions.reserveCapacity(crawlCount)
        for _ in 0..<crawlCount {
            let crawl = Crawl(
                observationKey: try reader.readString(),
                observedAt: try reader.readDate(),
                sourceRaw: try reader.readString(),
                resultCount: Int(try reader.readNumber()),
                appCount: try reader.readElementCount()
            )
            crawls.append(crawl)
            switch try reader.readByte() {
            case 0: positions.append(nil)
            case 1: positions.append(try (0..<crawl.appCount).map { _ in Int(try reader.readNumber()) })
            default: throw PackedPayloadError.damaged
            }
        }
        let recordCount = try reader.readElementCount()
        var appStoreIDs: [Int64] = []
        appStoreIDs.reserveCapacity(recordCount)
        for _ in 0..<recordCount { appStoreIDs.append(try reader.readNumber()) }
        usesWideRecords = recordCount > Int(UInt16.max) + 1
        let recordWidth = usesWideRecords ? 4 : 2
        recordOffsets = try crawls.map { try reader.skip($0.appCount * recordWidth) }
        guard reader.isAtEnd else { throw PackedPayloadError.damaged }
        self.crawls = crawls
        self.appStoreIDs = appStoreIDs
        self.positions = positions
        self.bytes = bytes
    }

    /// The app's position in every crawl, nil where it was not listed.
    func positions(of appStoreID: Int64) -> [Int?] {
        let records = appStoreIDs.indices.filter { appStoreIDs[$0] == appStoreID }
        guard !records.isEmpty else { return Array(repeating: nil, count: crawls.count) }
        return bytes.withUnsafeBytes { bytes in
            crawls.indices.map { crawl in
                let slot = usesWideRecords
                    ? firstSlot(in: crawl, holding: records, as: UInt32.self, bytes)
                    : firstSlot(in: crawl, holding: records, as: UInt16.self, bytes)
                return slot.map { position(inCrawl: crawl, slot: $0) }
            }
        }
    }

    /// The first results of one crawl, best position first. Apps can share a
    /// position, so there can be more of them than `maximumPosition`.
    func entries(inCrawl crawl: Int, limit: Int = .max, maximumPosition: Int = .max) throws -> [Entry] {
        let count = positions[crawl]?.prefix { $0 <= maximumPosition }.count
            ?? min(maximumPosition, crawls[crawl].appCount)
        return try bytes.withUnsafeBytes { bytes in
            try (0..<min(limit, count)).map { slot in
                let record = record(inCrawl: crawl, slot: slot, bytes)
                guard record < appStoreIDs.count else { throw PackedPayloadError.damaged }
                return Entry(position: position(inCrawl: crawl, slot: slot), record: record)
            }
        }
    }

    private func position(inCrawl crawl: Int, slot: Int) -> Int {
        positions[crawl]?[slot] ?? slot + 1
    }

    private func record(inCrawl crawl: Int, slot: Int, _ bytes: UnsafeRawBufferPointer) -> Int {
        let start = recordOffsets[crawl]
        return usesWideRecords
            ? Int(UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: start + slot * 4, as: UInt32.self)))
            : Int(UInt16(littleEndian: bytes.loadUnaligned(fromByteOffset: start + slot * 2, as: UInt16.self)))
    }

    private func firstSlot<Number: FixedWidthInteger & BitwiseCopyable>(
        in crawl: Int, holding records: [Int], as type: Number.Type, _ bytes: UnsafeRawBufferPointer
    ) -> Int? {
        let start = recordOffsets[crawl]
        let count = crawls[crawl].appCount
        // Most apps keep one record for the whole period.
        if records.count == 1 {
            let wanted = Number(truncatingIfNeeded: records[0]).littleEndian
            for slot in 0..<count
            where bytes.loadUnaligned(fromByteOffset: start + slot * MemoryLayout<Number>.size, as: Number.self) == wanted {
                return slot
            }
            return nil
        }
        return (0..<count).first { slot in
            let value = bytes.loadUnaligned(fromByteOffset: start + slot * MemoryLayout<Number>.size, as: Number.self)
            return records.contains(Int(Number(littleEndian: value)))
        }
    }
}

/// Expanded app names of one chunk, in the order of
/// `RankingResultLists.appStoreIDs`. Strings are only built when asked for.
struct RankingResultTexts: Sendable {
    private let bytes: [UInt8]
    private let offsets: [Int]

    var recordCount: Int { offsets.count - 1 }

    init(_ bytes: [UInt8]) throws {
        var reader = PackedReader(bytes)
        // A record is four fields of at least one byte each.
        let count = try reader.readElementCount(minimumByteCount: 4)
        var offsets = [reader.offset]
        offsets.reserveCapacity(count + 1)
        for _ in 0..<count {
            for _ in 0..<4 { try reader.skipOptionalString() }
            offsets.append(reader.offset)
        }
        guard reader.isAtEnd else { throw PackedPayloadError.damaged }
        self.bytes = bytes
        self.offsets = offsets
    }

    func app(record: Int, position: Int, appStoreID: Int64) throws -> RankedApp {
        guard record < recordCount else { throw PackedPayloadError.damaged }
        var reader = PackedReader(bytes, offset: offsets[record])
        let bundleID = try reader.readOptionalString()
        guard let name = try reader.readOptionalString() else { throw PackedPayloadError.damaged }
        return RankedApp(
            position: position, appStoreID: appStoreID, bundleID: bundleID, name: name,
            subtitle: try reader.readOptionalString(), sellerName: try reader.readOptionalString()
        )
    }

    fileprivate func packedText(record: Int) -> [UInt8] {
        Array(bytes[offsets[record]..<offsets[record + 1]])
    }
}

/// Plain form of one chunk, used to build it or to change one of its lists.
struct RankingResultContent: Equatable, Sendable {
    struct Crawl: Equatable, Sendable {
        let observationKey: String
        let observedAt: Date
        let sourceRaw: String
        let resultCount: Int
        fileprivate(set) var entries: [RankingResultLists.Entry]
    }

    /// Text is compared by its bytes. Swift treats differently composed
    /// characters as equal, which would silently replace one with the other.
    struct Record: Hashable, Sendable {
        let appStoreID: Int64
        fileprivate let text: [UInt8]

        init(_ app: RankedApp) {
            var writer = PackedWriter()
            writer.append(optionalString: app.bundleID)
            writer.append(optionalString: app.name)
            writer.append(optionalString: app.subtitle)
            writer.append(optionalString: app.sellerName)
            appStoreID = app.appStoreID
            text = writer.bytes
        }

        fileprivate init(appStoreID: Int64, text: [UInt8]) {
            self.appStoreID = appStoreID
            self.text = text
        }
    }

    private(set) var crawls: [Crawl] = []
    private(set) var records: [Record] = []
    private var recordNumbers: [Record: Int] = [:]

    init() {}

    init(lists: RankingResultLists, texts: RankingResultTexts) throws {
        guard lists.appStoreIDs.count == texts.recordCount else { throw PackedPayloadError.damaged }
        records = lists.appStoreIDs.indices.map {
            Record(appStoreID: lists.appStoreIDs[$0], text: texts.packedText(record: $0))
        }
        for (number, record) in records.enumerated() { recordNumbers[record] = number }
        crawls = try lists.crawls.enumerated().map { index, crawl in
            Crawl(observationKey: crawl.observationKey, observedAt: crawl.observedAt, sourceRaw: crawl.sourceRaw,
                  resultCount: crawl.resultCount, entries: try lists.entries(inCrawl: index))
        }
    }

    mutating func number(of record: Record) -> Int {
        if let number = recordNumbers[record] { return number }
        records.append(record)
        recordNumbers[record] = records.count - 1
        return records.count - 1
    }

    mutating func append(
        observationKey: String, observedAt: Date, sourceRaw: String, resultCount: Int,
        entries: [RankingResultLists.Entry]
    ) {
        crawls.append(Crawl(
            observationKey: observationKey, observedAt: observedAt, sourceRaw: sourceRaw, resultCount: resultCount,
            entries: entries.sorted {
                ($0.position, records[$0.record].appStoreID) < ($1.position, records[$1.record].appStoreID)
            }
        ))
    }

    mutating func removeCrawls(where matches: (Crawl) -> Bool) {
        crawls.removeAll(where: matches)
    }

    /// Crawls by date and records by first use, without records no list uses.
    func normalized() -> RankingResultContent {
        var result = RankingResultContent()
        result.crawls = crawls.sorted {
            ($0.observedAt, $0.observationKey) < ($1.observedAt, $1.observationKey)
        }
        var numbers = [Int?](repeating: nil, count: records.count)
        for index in result.crawls.indices {
            result.crawls[index].entries = result.crawls[index].entries.map { entry in
                let number = numbers[entry.record] ?? result.records.count
                if numbers[entry.record] == nil {
                    numbers[entry.record] = number
                    result.records.append(records[entry.record])
                    result.recordNumbers[records[entry.record]] = number
                }
                return .init(position: entry.position, record: number)
            }
        }
        return result
    }

    /// Call on normalized content.
    func encodedLists() -> [UInt8] {
        var writer = PackedWriter()
        writer.reserve(crawls.reduce(records.count * 6) { $0 + 80 + $1.entries.count * 4 })
        writer.append(count: crawls.count)
        for crawl in crawls {
            writer.append(string: crawl.observationKey)
            writer.append(date: crawl.observedAt)
            writer.append(string: crawl.sourceRaw)
            writer.append(number: Int64(crawl.resultCount))
            writer.append(count: crawl.entries.count)
            let isSequential = crawl.entries.enumerated().allSatisfy { $1.position == $0 + 1 }
            writer.append(byte: isSequential ? 0 : 1)
            if !isSequential {
                for entry in crawl.entries { writer.append(number: Int64(entry.position)) }
            }
        }
        writer.append(count: records.count)
        for record in records { writer.append(number: record.appStoreID) }
        let usesWideRecords = records.count > Int(UInt16.max) + 1
        for crawl in crawls {
            for entry in crawl.entries {
                writer.append(byte: UInt8(truncatingIfNeeded: entry.record))
                writer.append(byte: UInt8(truncatingIfNeeded: entry.record >> 8))
                if usesWideRecords {
                    writer.append(byte: UInt8(truncatingIfNeeded: entry.record >> 16))
                    writer.append(byte: UInt8(truncatingIfNeeded: entry.record >> 24))
                }
            }
        }
        return writer.bytes
    }

    /// Call on normalized content.
    func encodedTexts() -> [UInt8] {
        var writer = PackedWriter()
        writer.reserve(records.reduce(8) { $0 + $1.text.count })
        writer.append(count: records.count)
        for record in records { writer.append(bytes: record.text) }
        return writer.bytes
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.crawls == rhs.crawls && lhs.records == rhs.records
    }
}
