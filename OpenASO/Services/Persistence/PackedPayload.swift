import Compression
import CryptoKit
import Foundation

/// Compressed bytes with the size and checksum that prove they expand to
/// exactly what was stored.
struct PackedPayload: Equatable, Sendable {
    /// Deflate makes nothing smaller than this part of its size.
    private static let largestExpansion = 1_032

    let data: Data
    let byteCount: Int
    let checksum: Int64

    init(data: Data, byteCount: Int, checksum: Int64) {
        self.data = data
        self.byteCount = byteCount
        self.checksum = checksum
    }

    /// Packs the bytes, then expands them again. Bytes that do not survive the
    /// round trip are never stored.
    init(packing raw: [UInt8]) throws {
        let compressed = raw.isEmpty ? nil : Self.deflate(raw)
        data = compressed ?? Data(raw)
        byteCount = raw.count
        checksum = Self.checksum(of: raw)
        guard try expanded() == raw else { throw PackedPayloadError.damaged }
    }

    /// Whether these are the stored bytes, without expanding them.
    func holds(_ raw: [UInt8]) -> Bool {
        byteCount == raw.count && checksum == Self.checksum(of: raw)
    }

    func unpacked() throws -> [UInt8] {
        let raw = try expanded()
        guard Self.checksum(of: raw) == checksum else { throw PackedPayloadError.damaged }
        return raw
    }

    private func expanded() throws -> [UInt8] {
        // A damaged size must not reserve memory for bytes that cannot be there.
        guard byteCount >= 0, byteCount <= data.count * Self.largestExpansion else { throw PackedPayloadError.damaged }
        // Short payloads that do not shrink are kept as they are.
        let raw = data.count == byteCount ? [UInt8](data) : Self.inflate(data, byteCount: byteCount)
        guard raw.count == byteCount else { throw PackedPayloadError.damaged }
        return raw
    }

    private static func deflate(_ raw: [UInt8]) -> Data? {
        // Only a result that is smaller than the input is worth keeping.
        var output = [UInt8](repeating: 0, count: raw.count)
        let written = compression_encode_buffer(&output, raw.count - 1, raw, raw.count, nil, COMPRESSION_ZLIB)
        return written > 0 ? Data(output[..<written]) : nil
    }

    private static func inflate(_ data: Data, byteCount: Int) -> [UInt8] {
        [UInt8](unsafeUninitializedCapacity: byteCount) { output, count in
            count = data.withUnsafeBytes { input in
                guard let source = input.bindMemory(to: UInt8.self).baseAddress, let target = output.baseAddress else { return 0 }
                return compression_decode_buffer(target, byteCount, source, input.count, nil, COMPRESSION_ZLIB)
            }
        }
    }

    private static func checksum(of raw: [UInt8]) -> Int64 {
        SHA256.hash(data: raw).withUnsafeBytes { Int64(littleEndian: $0.loadUnaligned(as: Int64.self)) }
    }
}

enum PackedPayloadError: LocalizedError {
    case damaged
    case unsupportedVersion(Int)

    var errorDescription: String? {
        switch self {
        case .damaged: "Packed data did not match its checksum. Nothing was removed or replaced."
        case .unsupportedVersion(let version): "Packed data uses format \(version), which this version cannot read."
        }
    }
}

/// Text that only equals text with the same bytes, like a key in the database.
/// `String` also equals other spellings of the same characters.
struct ExactText: Hashable, Comparable, Sendable {
    let value: String

    init(_ value: String) { self.value = value }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.value.utf8.elementsEqual(rhs.value.utf8) }
    static func < (lhs: Self, rhs: Self) -> Bool { lhs.value.utf8.lexicographicallyPrecedes(rhs.value.utf8) }

    func hash(into hasher: inout Hasher) {
        var value = value
        value.withUTF8 { hasher.combine(bytes: UnsafeRawBufferPointer($0)) }
    }

    /// The texts with every way to store their accents. Look a text from a
    /// person up with these, because the database does not count them as equal.
    static func spellings(of texts: some Sequence<String>) -> [String] {
        Set(texts.flatMap { text in
            [text, text.precomposedStringWithCanonicalMapping, text.decomposedStringWithCanonicalMapping].map(Self.init)
        }).sorted().map(\.value)
    }
}

extension Sequence {
    /// Use this on what a fetch by key found. A fetch also finds rows that are
    /// not saved yet, and there other bytes for the same accents count as equal.
    func first(where key: KeyPath<Element, String>, isExactly text: String) -> Element? {
        let text = ExactText(text)
        return first { ExactText($0[keyPath: key]) == text }
    }
}

extension Dictionary where Key == ExactText {
    subscript(text: String) -> Value? {
        get { self[ExactText(text)] }
        set { self[ExactText(text)] = newValue }
    }
}

/// A value that has to come back from its packed form with the same bytes.
protocol ExactlyPacked: Equatable {
    /// All of its text, always in the same order.
    var texts: [String?] { get }
}

extension ExactlyPacked {
    func isIdentical(to other: Self) -> Bool {
        self == other && texts.map { $0.map(ExactText.init) } == other.texts.map { $0.map(ExactText.init) }
    }
}

/// Writes the compact fields shared by the packed formats.
struct PackedWriter {
    private(set) var bytes: [UInt8] = []

    mutating func reserve(_ count: Int) { bytes.reserveCapacity(bytes.count + count) }

    mutating func append(byte value: UInt8) { bytes.append(value) }

    mutating func append(bytes value: some Sequence<UInt8>) { bytes.append(contentsOf: value) }

    /// Seven bits per byte, lowest first. Small numbers take one byte.
    mutating func append(count value: Int) { append(unsigned: UInt64(value)) }

    /// Zigzag form, so small negative numbers are short as well.
    mutating func append(number value: Int64) {
        append(unsigned: UInt64(bitPattern: (value << 1) ^ (value >> 63)))
    }

    /// Zero marks an absent number.
    mutating func append(optionalNumber value: Int64?) {
        guard let value else { return append(byte: 0) }
        append(byte: 1)
        append(number: value)
    }

    /// Keeps the exact bit pattern.
    mutating func append(double value: Double) {
        withUnsafeBytes(of: value.bitPattern.littleEndian) { bytes.append(contentsOf: $0) }
    }

    mutating func append(date value: Date) { append(double: value.timeIntervalSinceReferenceDate) }

    mutating func append(string value: String) {
        var value = value
        value.withUTF8 {
            append(count: $0.count)
            bytes.append(contentsOf: $0)
        }
    }

    /// Zero marks an absent string; other values are the length plus one.
    mutating func append(optionalString value: String?) {
        guard var value else { return append(byte: 0) }
        value.withUTF8 {
            append(count: $0.count + 1)
            bytes.append(contentsOf: $0)
        }
    }

    private mutating func append(unsigned value: UInt64) {
        var value = value
        while value >= 0x80 {
            bytes.append(UInt8(truncatingIfNeeded: value) | 0x80)
            value >>= 7
        }
        bytes.append(UInt8(truncatingIfNeeded: value))
    }
}

/// Reads what `PackedWriter` wrote. Every read is bounds-checked, so damaged
/// bytes throw instead of reading past the end.
struct PackedReader {
    let bytes: [UInt8]
    private(set) var offset: Int

    init(_ bytes: [UInt8], offset: Int = 0) {
        self.bytes = bytes
        self.offset = offset
    }

    var isAtEnd: Bool { offset == bytes.count }

    mutating func readByte() throws -> UInt8 {
        guard offset < bytes.count else { throw PackedPayloadError.damaged }
        defer { offset += 1 }
        return bytes[offset]
    }

    mutating func readCount() throws -> Int {
        guard let value = Int(exactly: try readUnsigned()) else { throw PackedPayloadError.damaged }
        return value
    }

    /// A count of elements that each take at least `minimumByteCount` bytes.
    mutating func readElementCount(minimumByteCount: Int = 1) throws -> Int {
        let count = try readCount()
        guard count <= (bytes.count - offset) / minimumByteCount else { throw PackedPayloadError.damaged }
        return count
    }

    mutating func readNumber() throws -> Int64 {
        let value = try readUnsigned()
        return Int64(bitPattern: value >> 1) ^ -Int64(bitPattern: value & 1)
    }

    mutating func readOptionalNumber() throws -> Int64? {
        switch try readByte() {
        case 0: nil
        case 1: try readNumber()
        default: throw PackedPayloadError.damaged
        }
    }

    mutating func readDouble() throws -> Double {
        let start = try skip(8)
        let pattern = bytes.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: start, as: UInt64.self) }
        return Double(bitPattern: UInt64(littleEndian: pattern))
    }

    mutating func readDate() throws -> Date { Date(timeIntervalSinceReferenceDate: try readDouble()) }

    mutating func readString() throws -> String { try readString(count: readCount()) }

    mutating func readOptionalString() throws -> String? {
        let count = try readCount()
        return count == 0 ? nil : try readString(count: count - 1)
    }

    mutating func skipOptionalString() throws {
        let count = try readCount()
        if count > 0 { try skip(count - 1) }
    }

    /// Moves past `count` bytes and returns where they start.
    @discardableResult
    mutating func skip(_ count: Int) throws -> Int {
        guard count >= 0, count <= bytes.count - offset else { throw PackedPayloadError.damaged }
        defer { offset += count }
        return offset
    }

    private mutating func readString(count: Int) throws -> String {
        let start = try skip(count)
        return bytes.withUnsafeBufferPointer { String(decoding: $0[start..<(start + count)], as: UTF8.self) }
    }

    private mutating func readUnsigned() throws -> UInt64 {
        var value: UInt64 = 0
        var shift: UInt64 = 0
        while true {
            let byte = try readByte()
            guard shift < 63 || (shift == 63 && byte <= 1) else { throw PackedPayloadError.damaged }
            value |= UInt64(byte & 0x7f) << shift
            if byte & 0x80 == 0 { return value }
            shift += 7
        }
    }
}
