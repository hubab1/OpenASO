import Foundation
import Testing
@testable import OpenASO

/// Packed rows replace the only copy of data that Apple does not serve again,
/// so these check exact values rather than values that merely compare equal.
struct PackedStorageFormatTests {
    private let start = Date(timeIntervalSince1970: 1_787_000_000)

    @Test
    func rankingChunkKeepsExactTextsGapsAndRepeatedApps() throws {
        // Swift compares these two spellings as equal. They are different bytes.
        let composed = "Caf\u{E9}", decomposed = "Cafe\u{301}"
        #expect(composed == decomposed)
        let lists: [[RankedApp]] = [
            [app(1, 10, name: composed), app(2, 20, subtitle: ""), app(3, 30, bundleID: nil, sellerName: nil)],
            [app(1, 10, name: decomposed), app(2, 20, subtitle: nil), app(3, 30)],
            // Gaps, a repeated app and results that do not start at one.
            [app(4, 20), app(9, 10, name: "👩‍👩‍👧 番茄"), app(12, 20, name: "Renamed")],
            [],
        ]
        let packed = try chunk(of: lists)
        #expect(packed.crawlCount == 4)
        #expect(packed.rankedAppCount == 9)

        let expandedLists = try packed.expandedLists()
        let texts = try packed.expandedTexts()
        for (index, expected) in lists.enumerated() {
            let stored = try expandedLists.entries(inCrawl: index).map {
                try texts.app(record: $0.record, position: $0.position, appStoreID: expandedLists.appStoreIDs[$0.record])
            }
            #expect(stored.map(exactValue) == expected.map(exactValue))
            #expect(expandedLists.crawls[index].appCount == expected.count)
            #expect(expandedLists.crawls[index].resultCount == expected.count + 7)
        }
        #expect(expandedLists.positions(of: 10) == [1, 1, 9, nil])
        #expect(expandedLists.positions(of: 20) == [2, 2, 4, nil])
        #expect(expandedLists.positions(of: 99) == [nil, nil, nil, nil])
        #expect(try expandedLists.entries(inCrawl: 2, limit: 1).map(\.position) == [4])
    }

    @Test
    func exactTextsKeepSpellingsApart() {
        let composed = "Caf\u{E9}", decomposed = "Cafe\u{301}"
        #expect(ExactText(composed) != ExactText(decomposed))
        #expect(ExactText.spellings(of: [composed]).map { Array($0.utf8) } == [decomposed, composed].map { Array($0.utf8) })
        #expect(ExactText.spellings(of: ["b", "a", "b"]) == ["a", "b"])

        var values: [ExactText: Int] = [:]
        values[composed] = 1
        #expect(values[decomposed] == nil)
        values[decomposed] = 2
        #expect(values[composed] == 1)
        #expect(values.count == 2)
    }

    @Test
    func rankingChunkHoldsMoreAppRecordsThanSixteenBitsCount() throws {
        let crawlCount = 330, appCount = 200
        let lists = (0..<crawlCount).map { crawl in
            (0..<appCount).map { app($0 + 1, Int64(crawl * appCount + $0)) }
        }
        let packed = try chunk(of: lists)
        let expanded = try packed.expandedLists()
        #expect(expanded.appStoreIDs.count == crawlCount * appCount)
        #expect(expanded.appStoreIDs.count > Int(UInt16.max) + 1)
        for crawl in [0, 163, crawlCount - 1] {
            let entries = try expanded.entries(inCrawl: crawl)
            #expect(entries.map { expanded.appStoreIDs[$0.record] } == lists[crawl].map(\.appStoreID))
            #expect(expanded.positions(of: Int64(crawl * appCount + 41))[crawl] == 42)
        }
    }

    @Test
    func replacingOneListKeepsTheOthersAndDropsUnusedNames() throws {
        var content = try chunk(of: [[app(1, 10), app(2, 20)], [app(1, 20, name: "Only here")]]).content()
        content.removeCrawls { $0.observationKey == "crawl-1" }
        let record = content.number(of: .init(app(1, 30)))
        content.append(
            observationKey: "crawl-1", observedAt: start.addingTimeInterval(86_400), sourceRaw: "appStoreWeb",
            resultCount: 1, entries: [.init(position: 1, record: record)]
        )
        let packed = try PackedRankingChunk(queryKey: "query", period: 1, content: content)
        let lists = try packed.expandedLists()
        #expect(lists.positions(of: 10) == [1, nil])
        #expect(lists.positions(of: 20) == [2, nil])
        #expect(lists.positions(of: 30) == [nil, 1])
        #expect(lists.appStoreIDs == [10, 20, 30])
    }

    @Test
    func listingKeepsEveryScreenshotDetailAndExactText() throws {
        let later = start.addingTimeInterval(0.123456789)
        let listing = StorefrontListing(
            screenshots: [
                screenshot("iphone", order: 0, url: "https://example.com/a.png"),
                screenshot("iphone", order: 1, url: "https://example.com/b.png", date: later),
                screenshot("iphone", order: 7, url: "https://example.com/c.png", width: 1_290, height: nil),
                screenshot("ipad", display: "ipad 13", order: 0, url: "https://example.com/d.png", width: 2_064, height: 2_752),
                screenshot("ipad", display: "ipad 13", order: 0, url: "https://example.com/e.png", key: "imported-key"),
                screenshot("mac", display: "Caf\u{E9}", order: 0, url: "https://example.com/f.png"),
                screenshot("mac", display: "Cafe\u{301}", order: 0, url: "https://example.com/g.png"),
            ],
            descriptionText: "Cafe\u{301} 👩‍👩‍👧", releaseNotes: ""
        )
        let packed = try PackedStorefrontListing(
            identityKey: "1::us", appStoreID: 1, storefront: "us", listing: listing, pageDate: start
        )
        let stored = try packed.listing(pageDate: start)
        #expect(packed.screenshotCount == 7)
        #expect(stored.isIdentical(to: listing))
        #expect(stored.screenshots.map(\.lastFetchedAt.timeIntervalSinceReferenceDate)
            == listing.screenshots.map(\.lastFetchedAt.timeIntervalSinceReferenceDate))
        #expect(stored.screenshots.map { $0.identityKey(appStoreID: 1, storefront: "us") }.contains("imported-key"))
        #expect(stored.releaseNotes == "")

        let empty = try PackedStorefrontListing(
            identityKey: "2::us", appStoreID: 2, storefront: "us", listing: .init(), pageDate: start
        )
        #expect(try empty.listing(pageDate: start) == StorefrontListing())
        #expect(try empty.listing(pageDate: start).releaseNotes == nil)
    }

    @Test
    func listingFetchedWithItsPageStaysTheSameWhenThePageMoves() throws {
        let next = start.addingTimeInterval(86_400.25)
        func listing(iphone: Date, ipad: Date) -> StorefrontListing {
            StorefrontListing(screenshots: [
                screenshot("iphone", order: 0, url: "https://example.com/a.png", date: iphone),
                screenshot("ipad", order: 0, url: "https://example.com/b.png", date: ipad),
            ])
        }
        let packed = try PackedStorefrontListing(
            identityKey: "1::us", appStoreID: 1, storefront: "us", listing: listing(iphone: start, ipad: start), pageDate: start
        )
        #expect(packed.holds(listing(iphone: next, ipad: next), pageDate: next))
        #expect(try packed.listing(pageDate: next) == listing(iphone: next, ipad: next))
        #expect(!packed.holds(listing(iphone: next, ipad: start), pageDate: next))

        let split = try PackedStorefrontListing(
            identityKey: "1::us", appStoreID: 1, storefront: "us", listing: listing(iphone: next, ipad: start), pageDate: next
        )
        #expect(try split.listing(pageDate: next) == listing(iphone: next, ipad: start))
    }

    @Test
    func ratingColumnsKeepUnusualRecords() throws {
        var records = (1...28).map(rating(day:))
        records[3].sourceRaw = "future-source"
        records[4].storeAppID = nil
        records[5].averageRating = -0.0
        records[6].identityKey = "imported::2026-02-07"
        records[7].observedAt = .distantPast
        // Same year prefix, but not a calendar date. Imported data can hold it.
        records[8].ratingDate = "2026-week-9"
        // Two spellings of the same text.
        for (index, spelling) in [(9, "Caf\u{E9}"), (10, "Cafe\u{301}")] {
            records[index].identityKey = "imported::\(spelling)"
            records[index].confidenceRaw = spelling
        }
        for candidates in [records, Array(records.prefix(3)), [records[4]], (1...600).map(rating(day:))] {
            let packed = try PackedRatingHistory(records: candidates, appStoreID: 42, storefront: "gb", year: "2026")
            let stored = try packed.records()
            let expected = candidates.sorted { $0.exactKey < $1.exactKey }
            #expect(packed.formatVersion == PackedRatingHistory.columnFormat)
            #expect(stored.count == expected.count)
            #expect(zip(stored, expected).allSatisfy { $0.isIdentical(to: $1) })
            #expect(stored.map(\.averageRating?.bitPattern) == expected.map(\.averageRating?.bitPattern))
        }
    }

    @Test
    func damagedBytesAreNeverReadAsData() throws {
        let ranking = try chunk(of: (0..<3).map { _ in (1...20).map { app($0, Int64($0 * 7)) } })
        for payload in [ranking.lists, ranking.texts] {
            #expect(payload.data.count < payload.byteCount)
            let original = try payload.unpacked()
            var rejectedCount = 0
            for index in payload.data.indices {
                var data = payload.data
                data[index] ^= 0x10
                do {
                    // The last bits of compressed data mean nothing. Changing
                    // them is harmless, but any other change has to be noticed.
                    let read = try PackedPayload(data: data, byteCount: payload.byteCount, checksum: payload.checksum).unpacked()
                    #expect(read == original)
                } catch is PackedPayloadError { rejectedCount += 1 }
            }
            #expect(rejectedCount >= payload.data.count - 2)
            #expect(throws: PackedPayloadError.self) {
                try PackedPayload(
                    data: payload.data.prefix(payload.data.count / 2), byteCount: payload.byteCount, checksum: payload.checksum
                ).unpacked()
            }
            // A wrong size is found before anything reserves that much memory.
            for byteCount in [payload.byteCount - 1, .max, -1] {
                #expect(throws: PackedPayloadError.self) {
                    try PackedPayload(data: payload.data, byteCount: byteCount, checksum: payload.checksum).unpacked()
                }
            }
        }
        // Bytes that pass their checksum but end early or hold more than they say.
        let lists = try ranking.lists.unpacked(), texts = try ranking.texts.unpacked()
        for count in 0..<lists.count {
            #expect(throws: PackedPayloadError.self) { try RankingResultLists(Array(lists.prefix(count))) }
        }
        for count in 0..<texts.count {
            #expect(throws: PackedPayloadError.self) { try RankingResultTexts(Array(texts.prefix(count))) }
        }
        #expect(throws: PackedPayloadError.self) { try RankingResultLists(lists + [0]) }
        #expect(throws: PackedPayloadError.self) { try RankingResultTexts(texts + [0]) }
    }

    @Test
    func textsOfAnySizeCanBePacked() throws {
        // Nothing shrinks more than this.
        let raw = [UInt8](repeating: 0x61, count: 20 * 1_024 * 1_024)
        let packed = try PackedPayload(packing: raw)
        #expect(packed.data.count < raw.count / 900)
        #expect(try packed.unpacked() == raw)
    }

    @Test
    func numbersOfEverySizeSurviveTheirShortForm() throws {
        let numbers: [Int64] = [0, 1, -1, 63, 64, -64, -65, 127, 128, 1 << 35, -(1 << 35), .max, .min]
        var writer = PackedWriter()
        for number in numbers { writer.append(number: number) }
        for number in numbers { writer.append(optionalNumber: number) }
        writer.append(optionalNumber: nil)
        writer.append(count: .max)
        var reader = PackedReader(writer.bytes)
        for number in numbers { #expect(try reader.readNumber() == number) }
        for number in numbers { #expect(try reader.readOptionalNumber() == number) }
        #expect(try reader.readOptionalNumber() == nil)
        #expect(try reader.readCount() == .max)
        #expect(reader.isAtEnd)
        // A count that needs more than 64 bits is damage, not a number.
        var overflow = PackedReader([UInt8](repeating: 0xff, count: 11))
        #expect(throws: PackedPayloadError.self) { try overflow.readCount() }
    }

    @Test
    func keyRangeHoldsExactlyTheKeysOfItsParent() {
        let range = StoredKeyRange(childrenOf: "42::us")
        func contains(_ key: String) -> Bool { key >= range.first && key < range.end }
        #expect(["42::us::", "42::us::1", "42::us::zz::ü", "42::us:::"].allSatisfy(contains))
        #expect(!["42::us", "42::us:", "42::usa::1", "42::ut::1", "421::us::1", "42::us;1"].contains(where: contains))
    }

    // MARK: - Helpers

    private func app(
        _ position: Int, _ appStoreID: Int64, bundleID: String? = "com.example", name: String = "App",
        subtitle: String? = "Subtitle", sellerName: String? = "Seller"
    ) -> RankedApp {
        RankedApp(
            position: position, appStoreID: appStoreID, bundleID: bundleID, name: name, subtitle: subtitle,
            sellerName: sellerName
        )
    }

    /// Strings as bytes, so that different spellings of one text differ.
    private func exactValue(_ app: RankedApp) -> [[UInt8]?] {
        [
            Array("\(app.position)/\(app.appStoreID)".utf8), app.bundleID.map { Array($0.utf8) }, Array(app.name.utf8),
            app.subtitle.map { Array($0.utf8) }, app.sellerName.map { Array($0.utf8) },
        ]
    }

    private func chunk(of lists: [[RankedApp]]) throws -> PackedRankingChunk {
        var content = RankingResultContent()
        for (index, apps) in lists.enumerated() {
            let entries = apps.map { RankingResultLists.Entry(position: $0.position, record: content.number(of: .init($0))) }
            content.append(
                observationKey: "crawl-\(index)", observedAt: start.addingTimeInterval(Double(index) * 86_400),
                sourceRaw: "appStoreWeb", resultCount: apps.count + 7, entries: entries
            )
        }
        return try PackedRankingChunk(queryKey: "query", period: 1, content: content)
    }

    private func rating(day: Int) -> RatingHistoryRecord {
        let stars = AppStoreRatingCounts(oneStar: day, twoStar: 0, threeStar: 3, fourStar: .max, fiveStar: 5)
        let result = AppStorefrontRatingResult(
            appStoreID: 42, storefront: "gb", ratingCount: day.isMultiple(of: 5) ? nil : 1_000 - day * 13,
            averageRating: day.isMultiple(of: 3) ? nil : 4 + Double(day) / 97,
            ratingCounts: day.isMultiple(of: 2) ? stars : nil,
            observedAt: start.addingTimeInterval(Double(day) * 86_399.123), source: .iTunesSearch
        )
        return RatingHistoryRecord(
            result, ratingDate: String(format: "2026-02-%02d", day), submissionCount: day % 3, winningCount: 0,
            confidence: day == 9 ? "" : nil
        )
    }

    private func screenshot(
        _ platform: String, display: String = "default", order: Int, url: String, width: Int? = nil,
        height: Int? = nil, date: Date? = nil, key: String? = nil
    ) -> ListingScreenshot {
        ListingScreenshot(
            platformRaw: platform, displayTypeRaw: display, sortOrder: order, urlString: url, width: width,
            height: height, sourceRaw: "appStoreWeb", lastFetchedAt: date ?? start, identityKeyOverride: key
        )
    }
}
