import Foundation

/// Column form of the daily rating records of one app, storefront and year.
///
/// Neighbouring days hold almost the same numbers, so each field is stored as
/// a column of differences. The app, storefront and year come from the chunk.
/// Text that does not follow from them is written out, so nothing is lost for
/// imported or unusual records.
enum RatingHistoryFormat {
    private static let hasExplicitDates: UInt8 = 1
    private static let hasExplicitKeys: UInt8 = 2

    private static let countFields: [WritableKeyPath<RatingHistoryRecord, Int?> & Sendable] = [
        \.ratingCount, \.oneStarRatingCount, \.twoStarRatingCount, \.threeStarRatingCount,
        \.fourStarRatingCount, \.fiveStarRatingCount
    ]

    /// Values that are the same for nearly every day of a chunk.
    private struct Origin: Equatable {
        let submissionCount: Int
        let winningCount: Int
        let confidenceRaw: ExactText?
        let sourceRaw: ExactText
        let storeAppID: Int64?

        init(_ record: RatingHistoryRecord) {
            submissionCount = record.submissionCount
            winningCount = record.winningCount
            confidenceRaw = record.confidenceRaw.map(ExactText.init)
            sourceRaw = ExactText(record.sourceRaw)
            storeAppID = record.storeAppID
        }

        init(from reader: inout PackedReader) throws {
            submissionCount = Int(try reader.readNumber())
            winningCount = Int(try reader.readNumber())
            confidenceRaw = try reader.readOptionalString().map(ExactText.init)
            sourceRaw = ExactText(try reader.readString())
            storeAppID = try reader.readOptionalNumber()
        }

        func write(to writer: inout PackedWriter) {
            writer.append(number: Int64(submissionCount))
            writer.append(number: Int64(winningCount))
            writer.append(optionalString: confidenceRaw?.value)
            writer.append(string: sourceRaw.value)
            writer.append(optionalNumber: storeAppID)
        }
    }

    static func encode(
        _ records: [RatingHistoryRecord], appStoreID: Int64, storefront: String, year: String
    ) -> [UInt8] {
        let days = records.map { dayNumber(of: $0.ratingDate, year: year) }
        let usesExplicitDates = days.contains(nil)
        let keyStart = identityKeyStart(appStoreID: appStoreID, storefront: storefront)
        let usesExplicitKeys = records.contains { ExactText($0.identityKey) != ExactText(keyStart + $0.ratingDate) }
        var writer = PackedWriter()
        writer.append(count: records.count)
        writer.append(byte: (usesExplicitDates ? hasExplicitDates : 0) | (usesExplicitKeys ? hasExplicitKeys : 0))
        if usesExplicitDates {
            for record in records { writer.append(string: record.ratingDate) }
        } else {
            writer.append(differences: days.compactMap { $0 })
        }
        if usesExplicitKeys {
            for record in records { writer.append(string: record.identityKey) }
        }
        for field in countFields { writer.append(column: records.map { $0[keyPath: field] }) }
        writer.append(column: records.map(\.averageRating))
        writer.append(doubles: records.map(\.observedAt.timeIntervalSinceReferenceDate))

        var distinct: [Origin] = []
        let numbers = records.map { record in
            let origin = Origin(record)
            if let known = distinct.lastIndex(of: origin) { return known }
            distinct.append(origin)
            return distinct.count - 1
        }
        writer.append(count: distinct.count)
        for origin in distinct { origin.write(to: &writer) }
        if distinct.count > 1 {
            for number in numbers { writer.append(count: number) }
        }
        return writer.bytes
    }

    static func decode(
        _ bytes: [UInt8], appStoreID: Int64, storefront: String, year: String
    ) throws -> [RatingHistoryRecord] {
        var reader = PackedReader(bytes)
        let count = try reader.readElementCount()
        let flags = try reader.readByte()
        let dates = flags & hasExplicitDates != 0
            ? try (0..<count).map { _ in try reader.readString() }
            : try reader.readDifferences(count: count).map { try dateText(of: $0, year: year) }
        let keys = flags & hasExplicitKeys != 0 ? try (0..<count).map { _ in try reader.readString() } : nil
        let counts = try countFields.map { _ in try reader.readIntegerColumn(count: count) }
        let averages = try reader.readDoubleColumn(count: count)
        let observedAt = try reader.readDoubles(count: count)
        let origins = try (0..<(try reader.readElementCount())).map { _ in try Origin(from: &reader) }
        let keyStart = identityKeyStart(appStoreID: appStoreID, storefront: storefront)
        var records: [RatingHistoryRecord] = []
        records.reserveCapacity(count)
        for index in 0..<count {
            let number = origins.count > 1 ? try reader.readCount() : 0
            guard origins.indices.contains(number) else { throw PackedPayloadError.damaged }
            let origin = origins[number]
            records.append(RatingHistoryRecord(
                identityKey: keys?[index] ?? keyStart + dates[index],
                appStoreID: appStoreID, storefront: storefront, ratingDate: dates[index],
                ratingCount: counts[0][index], averageRating: averages[index],
                oneStarRatingCount: counts[1][index], twoStarRatingCount: counts[2][index],
                threeStarRatingCount: counts[3][index], fourStarRatingCount: counts[4][index],
                fiveStarRatingCount: counts[5][index],
                observedAt: Date(timeIntervalSinceReferenceDate: observedAt[index]),
                submissionCount: origin.submissionCount, winningCount: origin.winningCount,
                confidenceRaw: origin.confidenceRaw?.value, sourceRaw: origin.sourceRaw.value,
                storeAppID: origin.storeAppID
            ))
        }
        guard reader.isAtEnd else { throw PackedPayloadError.damaged }
        return records
    }

    /// The part that the identity keys of a chunk share. The date follows.
    private static func identityKeyStart(appStoreID: Int64, storefront: String) -> String {
        AppDailyRating.makeIdentityKey(appStoreID: appStoreID, storefront: storefront, ratingDate: "")
    }

    /// `month * 32 + day`, or nil unless the text is exactly `<year>-MM-dd`.
    private static func dayNumber(of date: String, year: String) -> Int? {
        var date = date
        return date.withUTF8 { bytes in
            let dash = UInt8(ascii: "-")
            guard bytes.count == 10, year.utf8.count == 4, bytes.starts(with: year.utf8),
                  bytes[4] == dash, bytes[7] == dash,
                  let month = twoDigits(bytes[5], bytes[6]), let day = twoDigits(bytes[8], bytes[9]), day < 32 else { return nil }
            return month * 32 + day
        }
    }

    private static func twoDigits(_ tens: UInt8, _ ones: UInt8) -> Int? {
        let digits = UInt8(ascii: "0")...UInt8(ascii: "9")
        guard digits.contains(tens), digits.contains(ones) else { return nil }
        return Int(tens - digits.lowerBound) * 10 + Int(ones - digits.lowerBound)
    }

    private static func dateText(of number: Int, year: String) throws -> String {
        guard number >= 0, number < 100 * 32 else { throw PackedPayloadError.damaged }
        let (month, day) = (UInt8(number / 32), UInt8(number % 32))
        let zero = UInt8(ascii: "0"), dash = UInt8(ascii: "-")
        let end = [dash, zero + month / 10, zero + month % 10, dash, zero + day / 10, zero + day % 10]
        return year + String(decoding: end, as: UTF8.self)
    }
}

// MARK: - Columns

private extension PackedWriter {
    mutating func append(differences values: [Int]) {
        var previous = 0
        for value in values {
            append(number: Int64(value &- previous))
            previous = value
        }
    }

    /// Marks which values are present, then writes only those.
    private mutating func append<Value>(presence values: [Value?]) {
        let present = values.count { $0 != nil }
        guard present != 0, present != values.count else {
            return append(byte: present == 0 ? 0 : 1)
        }
        append(byte: 2)
        for start in stride(from: 0, to: values.count, by: 8) {
            var bits: UInt8 = 0
            for index in start..<min(start + 8, values.count) where values[index] != nil { bits |= 1 << UInt8(index - start) }
            append(byte: bits)
        }
    }

    mutating func append(column values: [Int?]) {
        append(presence: values)
        append(differences: values.compactMap { $0 })
    }

    mutating func append(column values: [Double?]) {
        append(presence: values)
        append(doubles: values.compactMap { $0 })
    }

    /// Exact bit patterns, all first bytes together, then all second bytes and
    /// so on. Similar numbers share their high bytes, which then compress well.
    mutating func append(doubles values: [Double]) {
        for shift in stride(from: UInt64(0), to: 64, by: 8) {
            append(bytes: values.lazy.map { UInt8(truncatingIfNeeded: $0.bitPattern >> shift) })
        }
    }
}

private extension PackedReader {
    mutating func readDifferences(count: Int) throws -> [Int] {
        var previous = 0
        return try (0..<count).map { _ in
            previous = previous &+ Int(try readNumber())
            return previous
        }
    }

    private mutating func readPresence(count: Int) throws -> [Bool] {
        switch try readByte() {
        case 0: return Array(repeating: false, count: count)
        case 1: return Array(repeating: true, count: count)
        case 2:
            let start = try skip((count + 7) / 8)
            return (0..<count).map { bytes[start + $0 / 8] & (1 << UInt8($0 % 8)) != 0 }
        default: throw PackedPayloadError.damaged
        }
    }

    mutating func readIntegerColumn(count: Int) throws -> [Int?] {
        let presence = try readPresence(count: count)
        var values = try readDifferences(count: presence.count { $0 }).makeIterator()
        return presence.map { $0 ? values.next() : nil }
    }

    mutating func readDoubleColumn(count: Int) throws -> [Double?] {
        let presence = try readPresence(count: count)
        var values = try readDoubles(count: presence.count { $0 }).makeIterator()
        return presence.map { $0 ? values.next() : nil }
    }

    mutating func readDoubles(count: Int) throws -> [Double] {
        let start = try skip(count * 8)
        return (0..<count).map { index in
            Double(bitPattern: (0..<8).reduce(UInt64(0)) { $0 | UInt64(bytes[start + $1 * count + index]) << UInt64($1 * 8) })
        }
    }
}
