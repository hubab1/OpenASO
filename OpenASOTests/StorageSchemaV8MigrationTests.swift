import CoreData
import CryptoKit
import Foundation
import SwiftData
import Synchronization
import Testing
@testable import OpenASO

@MainActor
struct StorageSchemaV8MigrationTests {
    @Test
    func upgradeKeepsEveryResultListListingAndRating() throws {
        try withReleasedV7Store { url, expected in
            let events = Mutex<[StoragePreparationProgress]>([])
            try autoreleasepool {
                let container = try ModelContainerFactory.makePersistentModelContainer(
                    at: url, progress: { event in events.withLock { $0.append(event) } }
                )
                try expectUpgraded(container, holds: expected)
            }
            let shares = events.withLock { $0 }.compactMap { event -> Double? in
                guard case .packing(let share) = event else { return nil }
                return share
            }
            #expect(shares == shares.sorted())
            #expect(shares.last == 1)

            // A finished upgrade opens without repeating any of it.
            events.withLock { $0.removeAll() }
            let reopened = try ModelContainerFactory.makePersistentModelContainer(
                at: url, progress: { event in events.withLock { $0.append(event) } }
            )
            try expectUpgraded(reopened, holds: expected)
            #expect(events.withLock { $0 } == [.opening, .ready])
        }
    }

    @Test
    func upgradeContinuesAfterAnInterruptionAtEverySave() throws {
        try withReleasedV7Store { url, expected in
            try openCurrentSchema(at: url)
            let saves = Mutex(0)
            try withCopy(of: url) { copy in
                try StorageSchemaV8Migrator.migrateIfNeeded(at: copy, afterSave: { _ in saves.withLock { $0 += 1 } })
            }
            let saveCount = saves.withLock { $0 }
            // The rows of each step, its cursor, the end of its copy and its end.
            #expect(saveCount == 12)
            for interruption in 0..<saveCount {
                try withCopy(of: url) { copy in
                    var remaining = interruption
                    #expect(throws: InjectedUpgradeInterruption.self) {
                        try StorageSchemaV8Migrator.migrateIfNeeded(at: copy, afterSave: { _ in
                            guard remaining > 0 else { throw InjectedUpgradeInterruption.stop }
                            remaining -= 1
                        })
                    }
                    let container = try ModelContainerFactory.makePersistentModelContainer(at: copy)
                    try expectUpgraded(container, holds: expected)
                }
            }
        }
    }

    @Test
    func upgradeRecoversWhenItStoppedBetweenItsTableReplacements() throws {
        try withReleasedV7Store { url, expected in
            try openCurrentSchema(at: url)
            var ratingSaves = 0 // The third one says that every row is packed.
            #expect(throws: InjectedUpgradeInterruption.self) {
                try StorageSchemaV8Migrator.migrateIfNeeded(at: url, afterSave: { step in
                    ratingSaves += step == .ratings ? 1 : 0
                    if ratingSaves == 3 { throw InjectedUpgradeInterruption.stop }
                })
            }
            // The first half of the replacement: a schema that no version declares.
            let coordinator = NSPersistentStoreCoordinator(managedObjectModel: try StorageSchemaV8Migrator.interimModel(
                without: ["RankingFact", "RankingAppRevision", "AppStoreScreenshot", "AppDailyRating"]
            ))
            let store = try coordinator.addPersistentStore(type: .sqlite, at: url, options: [
                NSPersistentHistoryTrackingKey: true, NSMigratePersistentStoresAutomaticallyOption: true,
                NSInferMappingModelAutomaticallyOption: true
            ])
            try coordinator.remove(store)

            let container = try ModelContainerFactory.makePersistentModelContainer(at: url)
            try expectUpgraded(container, holds: expected)
        }
    }

    /// The upgrade reads each batch back before it moves on, so it cannot
    /// remove the originals of rows that the disk did not keep.
    @Test(arguments: [StorageSchemaV8Migrator.Step.rankings, .listings])
    func aBatchThatWasDamagedOnDiskIsPackedAgain(step: StorageSchemaV8Migrator.Step) throws {
        try withReleasedV7Store { url, expected in
            try openCurrentSchema(at: url)
            #expect(throws: StorageUpgradeError.self) {
                try StorageSchemaV8Migrator.migrateIfNeeded(at: url, afterSave: { savedStep in
                    guard savedStep == step else { return }
                    let schema = ModelContainerFactory.schema
                    let context = ModelContext(try ModelContainer(
                        for: schema, configurations: ModelConfiguration(schema: schema, url: url)
                    ))
                    if step == .rankings {
                        try #require(try context.fetch(FetchDescriptor<RankingResultChunk>()).first).texts = Data([0])
                    } else {
                        try #require(try context.fetch(FetchDescriptor<StorefrontListingArchive>()).first).texts = Data([0])
                    }
                    try context.save()
                })
            }
            let container = try ModelContainerFactory.makePersistentModelContainer(at: url)
            try expectUpgraded(container, holds: expected)
        }
    }

    @Test
    func aDayWhoseArchiveCannotBeReadKeepsItsRow() throws {
        try withReleasedV7Store { url, expected in
            try autoreleasepool {
                let schema = Schema(versionedSchema: OpenASOSchemaV7.self)
                let context = ModelContext(try ModelContainer(
                    for: schema, configurations: ModelConfiguration(schema: schema, url: url)
                ))
                context.insert(AppDailyRating(
                    appStoreID: 42, storefront: "fr", ratingCount: 106, averageRating: 4.5, ratingDate: "2026-01-06"
                ))
                try context.save()
            }
            let container = try ModelContainerFactory.makePersistentModelContainer(at: url)
            // Its table is either dropped with all rows or stays with all of them.
            try expectUpgraded(container, holds: expected, dayRowCount: expected.dayRowCount + 1)
        }
    }

    @Test
    func otherClientsCannotUseAnUnfinishedUpgrade() throws {
        try withReleasedV7Store { url, expected in
            try autoreleasepool {
                let owner = try ModelContainerFactory.makePersistentModelContainer(at: url)
                let context = ModelContext(owner)
                let key = StorageSchemaV8Migrator.Step.listings.rawValue
                let state = try #require(try context.fetch(
                    FetchDescriptor<StorageMigrationState>(predicate: #Predicate { $0.migrationKey == key })
                ).first)
                // As if the upgrade stopped before its last note on this step.
                state.pendingDeletionPayload = Data("originals".utf8)
                state.completed = false
                try context.save()
                #expect(performing: { try ModelContainerFactory.makePersistentModelContainer(at: url) }, throws: isInUse)
            }
            let container = try ModelContainerFactory.makePersistentModelContainer(at: url)
            try expectUpgraded(container, holds: expected)
        }
    }

    @Test
    func upgradeAsksToQuitAnOlderClientAndWorksAfterwards() throws {
        try withReleasedV7Store { url, expected in
            // Fills its pipe and then keeps the store open, like a server of an older version.
            let client = Process()
            let output = Pipe()
            client.executableURL = URL(fileURLWithPath: "/bin/cat")
            client.arguments = [url.path]
            client.standardOutput = output
            client.standardError = FileHandle.nullDevice
            try client.run()
            _ = output.fileHandleForReading.readData(ofLength: 1)
            #expect(performing: { try ModelContainerFactory.makePersistentModelContainer(at: url) }, throws: isInUse)

            client.terminate()
            client.waitUntilExit()
            let container = try ModelContainerFactory.makePersistentModelContainer(at: url)
            try expectUpgraded(container, holds: expected)
        }
    }

    private func isInUse(_ error: any Error) -> Bool {
        if case PersistentStoreError.inUse = error { true } else { false }
    }

    @Test
    func olderVersionCannotOpenAnUpgradedStore() throws {
        try withReleasedV7Store { url, expected in
            _ = try autoreleasepool { try ModelContainerFactory.makePersistentModelContainer(at: url) }
            #expect(throws: (any Error).self) {
                try autoreleasepool {
                    let schema = Schema(versionedSchema: OpenASOSchemaV7.self)
                    _ = try ModelContainer(
                        for: schema, migrationPlan: ReleasedV7StoragePlan.self,
                        configurations: ModelConfiguration(schema: schema, url: url)
                    )
                }
            }
            let container = try ModelContainerFactory.makePersistentModelContainer(at: url)
            try expectUpgraded(container, holds: expected)
        }
    }

    // MARK: - Unusual content

    /// Swift counts both spellings of "é" as the same text. The database keeps
    /// them apart, and so has the upgrade.
    @Test
    func upgradeKeepsTextsApartThatOnlyLookTheSame() throws {
        let spellings = ["Caf\u{E9}", "Cafe\u{301}"]
        let start = Date(timeIntervalSince1970: 1_780_000_000)
        func bytes(_ texts: [String?]) -> [[UInt8]?] { texts.map { $0.map { Array($0.utf8) } } }

        try withStore(filledBy: { context in
            let app = StoreApp(
                appStoreID: 77, bundleID: nil, name: "App", sellerName: nil, iconURLString: nil, defaultPlatform: .iphone
            )
            let page = AppStorefrontMetadata(
                appStoreID: 77, storefront: "us", defaultPlatform: .iphone, name: "App", source: .appStoreWeb,
                lastFetchedAt: start, storeApp: app
            )
            context.insert(app)
            context.insert(page)
            for (index, spelling) in spellings.enumerated() {
                let date = start.addingTimeInterval(Double(index) * 86_400)
                let crawl = RankingCrawlRecord(
                    keyword: spelling, storefront: "us", platform: .iphone, observedAt: date, source: .appStoreWeb,
                    resultCount: index + 1
                )
                let revision = revision(Int64(index + 1), name: spelling, subtitle: nil)
                context.insert(crawl)
                context.insert(revision)
                context.insert(RankingFact(
                    position: 1, appStoreID: revision.appStoreID, revision: revision, observation: crawl
                ))
                context.insert(AppStoreScreenshot(
                    appStoreID: 77, storefront: "us", platformRaw: "iphone", displayTypeRaw: spelling, sortOrder: index,
                    urlString: "https://example.com/\(index).png", source: .appStoreWeb, lastFetchedAt: start, metadata: page
                ))
                for (storefront, day) in [("us", "2026-\(spelling)"), ("gb", "2026-01-0\(index + 1)")] {
                    context.insert(AppDailyRating(
                        appStoreID: 77, storefront: storefront, ratingCount: index, averageRating: nil, ratingDate: day,
                        observedAt: date, confidence: spelling
                    ))
                }
                // Both spellings in one save would count as the same row.
                try context.save()
            }
        }, { url, _ in
            let context = ModelContext(try ModelContainerFactory.makePersistentModelContainer(at: url))
            let crawls = try context.fetch(FetchDescriptor<RankingCrawlRecord>(sortBy: [SortDescriptor(\.observedAt)]))
            #expect(bytes(crawls.map(\.keyword)) == bytes(spellings))
            #expect(try context.fetchCount(FetchDescriptor<RankingResultChunk>()) == 2)
            #expect(bytes(try crawls.map { try RankingResultStore.list(of: $0, in: context).apps.first?.name }) == bytes(spellings))

            let listing = try #require(try StorefrontListingStore.listings(appStoreID: 77, in: context)["us"])
            let displayTypes = listing.screenshots.sorted { $0.sortOrder < $1.sortOrder }.map(\.displayTypeRaw)
            #expect(bytes(displayTypes) == bytes(spellings.map { $0.lowercased() }))

            for storefront in ["us", "gb"] {
                let ratings = try RatingHistoryStore.fetch(appStoreIDs: [77], storefronts: [storefront], in: context)
                #expect(ratings.map(\.ratingCount) == [1, 0])
                #expect(bytes(ratings.map(\.confidenceRaw)) == bytes(spellings.reversed()))
                if storefront == "us" { #expect(bytes(ratings.map(\.ratingDate)) == bytes(spellings.reversed().map { "2026-\($0)" })) }
            }
            #expect(try context.fetchCount(FetchDescriptor<AppDailyRating>()) == 0)
        })
    }

    /// Version 0.4.6 never put more than 512 days into an archive and left the
    /// newest one in a row of its own.
    @Test
    func aFullArchiveTakesItsNewestDay() throws {
        try withStore(filledBy: { context in
            let days = importedDays(1...513)
            context.insert(try jsonArchive(of: days.prefix(512).map(RatingHistoryRecord.init)))
            context.insert(days[512])
        }, { url, _ in
            let context = ModelContext(try ModelContainerFactory.makePersistentModelContainer(at: url))
            #expect(try context.fetchCount(FetchDescriptor<AppDailyRating>()) == 0)
            let page = try RatingHistoryStore.page(appStoreID: 77, limit: 1, in: context)
            #expect(page.total == 513)
            #expect(page.records.map(\.ratingCount) == [513])
        })
    }

    /// The days say nothing about their order here, so none of them may count
    /// as an older copy of another one.
    @Test
    func aV6StoreKeepsMoreDaysThanAnArchiveHadBefore() throws {
        try withStore(of: OpenASOSchemaV6.self, filledBy: { context in
            for day in importedDays(1...513, observedAt: Date(timeIntervalSince1970: 1_780_000_000)) { context.insert(day) }
        }, { url, _ in
            let context = ModelContext(try ModelContainerFactory.makePersistentModelContainer(at: url))
            #expect(try context.fetchCount(FetchDescriptor<AppDailyRating>()) == 0)
            let ratings = try RatingHistoryStore.fetch(appStoreIDs: [77], in: context)
            #expect(ratings.compactMap(\.ratingCount).sorted() == Array(1...513))
        })
    }

    @Test
    func upgradeKeepsTextsOfAnySize() throws {
        let text = String(repeating: "a", count: 8 * 1_024 * 1_024)
        try withStore(filledBy: { context in
            let app = StoreApp(
                appStoreID: 77, bundleID: nil, name: "App", sellerName: nil, iconURLString: nil, defaultPlatform: .iphone
            )
            context.insert(app)
            context.insert(AppStorefrontMetadata(
                appStoreID: 77, storefront: "us", defaultPlatform: .iphone, name: "App", descriptionText: text,
                source: .appStoreWeb, storeApp: app
            ))
        }, { url, _ in
            let context = ModelContext(try ModelContainerFactory.makePersistentModelContainer(at: url))
            #expect(try StorefrontListingStore.listings(appStoreID: 77, in: context)["us"]?.descriptionText == text)
        })
    }

    /// Days of an import, whose dates are only names. Each has its number as
    /// its rating count.
    private func importedDays(_ numbers: ClosedRange<Int>, observedAt: Date? = nil) -> [AppDailyRating] {
        numbers.map { number in
            AppDailyRating(
                appStoreID: 77, storefront: "us", ratingCount: number, averageRating: nil,
                ratingDate: String(format: "2026-day-%03d", number),
                observedAt: observedAt ?? Date(timeIntervalSince1970: 1_780_000_000 + Double(number))
            )
        }
    }

    // MARK: - Released store

    private struct ReleasedContent {
        var lists: [String: [RankedApp]] = [:]
        var resultCounts: [String: Int] = [:]
        var listings: [String: StorefrontListing] = [:]
        var ratings: [RatingHistoryRecord] = []
        var dayRowCount = 0
        var damagedArchive: PackedRatingHistory?
    }

    /// A store as version 0.4.6 left it, with the rows that V8 packs.
    private func withReleasedV7Store(_ body: (URL, ReleasedContent) throws -> Void) throws {
        try withStore(filledBy: { context in
            var content = ReleasedContent()
            try insertRankings(into: &content, in: context)
            insertListings(into: &content, in: context)
            try insertRatings(into: &content, in: context)
            return content
        }, body)
    }

    /// A store of an earlier version that finished its own upgrades.
    private func withStore<Content>(
        of version: any VersionedSchema.Type = OpenASOSchemaV7.self,
        filledBy fill: (ModelContext) throws -> Content, _ body: (URL, Content) throws -> Void
    ) throws {
        try withTemporaryDirectory { directory in
            let url = directory.appendingPathComponent("default.store")
            let content = try autoreleasepool {
                let schema = Schema(versionedSchema: version)
                let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url))
                let context = ModelContext(container)
                context.autosaveEnabled = false
                let ranking = RankingMigrationState()
                ranking.phase = .completed
                context.insert(ranking)
                if version is OpenASOSchemaV7.Type {
                    let ratings = StorageMigrationState()
                    ratings.completed = true
                    ratings.needsCompaction = false
                    context.insert(ratings)
                }
                let content = try fill(context)
                try context.save()
                return content
            }
            try body(url, content)
        }
    }

    private func insertRankings(into content: inout ReleasedContent, in context: ModelContext) throws {
        let start = Date(timeIntervalSince1970: 1_787_000_000)
        let first = revision(100, name: "Caf\u{E9}", subtitle: nil)
        let respelled = revision(100, name: "Cafe\u{301}", subtitle: "")
        let second = revision(200, name: "番茄 Timer", subtitle: "Focus")
        // Nothing lists this name, so no list loses anything without it.
        let unused = revision(300, name: "Unused", subtitle: nil)
        for revision in [first, respelled, second, unused] { context.insert(revision) }
        for (term, storefront) in [("focus timer", "us"), ("éclair", "fr"), ("番茄", "cn")] {
            let query = KeywordQuery(term: term, storefront: storefront, platform: .iphone)
            context.insert(query)
            // Two periods, one of them with a list whose positions have gaps.
            for (day, ranked) in [
                (0, [(1, first), (2, second)]), (1, [(1, second), (4, respelled)]), (2, []), (40, [(3, first)]),
            ] {
                let crawl = RankingCrawlRecord(
                    keyword: term, storefront: storefront, platform: .iphone,
                    observedAt: start.addingTimeInterval(Double(day) * 86_400), source: .appStoreWeb,
                    resultCount: ranked.count + 50, query: query
                )
                context.insert(crawl)
                for (position, revision) in ranked {
                    context.insert(RankingFact(
                        position: position, appStoreID: revision.appStoreID, revision: revision, observation: crawl
                    ))
                }
                content.lists[crawl.observationKey] = ranked.map { position, revision in
                    RankedApp(
                        position: position, appStoreID: revision.appStoreID, bundleID: revision.bundleID,
                        name: revision.name, subtitle: revision.subtitle, sellerName: revision.sellerName
                    )
                }
                content.resultCounts[crawl.observationKey] = crawl.resultCount
            }
        }
    }

    private func revision(_ appStoreID: Int64, name: String, subtitle: String?) -> RankingAppRevision {
        RankingAppRevision(
            appStoreID: appStoreID, bundleID: "com.example.\(appStoreID)", name: name, subtitle: subtitle, sellerName: "Example"
        )
    }

    private func insertListings(into content: inout ReleasedContent, in context: ModelContext) {
        let fetchedAt = Date(timeIntervalSince1970: 1_787_000_123.456)
        let app = StoreApp(
            appStoreID: 100, bundleID: "com.example.100", name: "Café", sellerName: "Example", iconURLString: nil,
            defaultPlatform: .iphone
        )
        context.insert(app)
        for (storefront, description, notes, screenshotCount) in [
            ("us", "Cafe\u{301} 👩‍👩‍👧", "", 3), ("fr", nil, "Notes", 0), ("de", nil, nil, 2), ("gb", nil, nil, 0),
        ] as [(String, String?, String?, Int)] {
            let metadata = AppStorefrontMetadata(
                appStoreID: 100, storefront: storefront, defaultPlatform: .iphone, name: "Café",
                descriptionText: description, releaseNotes: notes, source: .appStoreWeb, lastFetchedAt: fetchedAt,
                storeApp: app
            )
            context.insert(metadata)
            var screenshots: [ListingScreenshot] = []
            for index in 0..<screenshotCount {
                let row = AppStoreScreenshot(
                    appStoreID: 100, storefront: storefront, platformRaw: index == 2 ? "ipad" : "iphone", sortOrder: index,
                    urlString: "https://example.com/\(storefront)/\(index).png", width: index == 1 ? 1_290 : nil,
                    source: index == 0 ? .iTunesLookup : .appStoreWeb,
                    lastFetchedAt: fetchedAt.addingTimeInterval(Double(index)), metadata: metadata
                )
                if index == 1 { row.identityKey = "imported::\(storefront)" }
                context.insert(row)
                screenshots.append(ListingScreenshot(
                    platformRaw: row.platformRaw, displayTypeRaw: row.displayTypeRaw, sortOrder: row.sortOrder,
                    urlString: row.urlString, width: row.width, height: row.height, sourceRaw: row.sourceRaw,
                    lastFetchedAt: row.lastFetchedAt, identityKeyOverride: index == 1 ? row.identityKey : nil
                ))
            }
            let listing = StorefrontListing(screenshots: screenshots, descriptionText: description, releaseNotes: notes)
            if listing != StorefrontListing() { content.listings[metadata.identityKey] = listing }
        }
    }

    private func insertRatings(into content: inout ReleasedContent, in context: ModelContext) throws {
        let start = Date(timeIntervalSince1970: 1_767_225_600)
        var ratings: [String: RatingHistoryRecord] = [:]
        for storefront in ["gb", "us", "jp", "fr"] {
            let records = (1...5).map { day in
                let result = AppStorefrontRatingResult(
                    appStoreID: 42, storefront: storefront, ratingCount: day == 3 ? nil : 100 + day,
                    averageRating: 4 + Double(day) / 7, ratingCounts: nil,
                    observedAt: start.addingTimeInterval(Double(day) * 86_400.5), source: .iTunesSearch
                )
                return RatingHistoryRecord(
                    result, ratingDate: "2026-01-0\(day)", submissionCount: 1, winningCount: 1, confidence: nil
                )
            }
            let chunk = try jsonArchive(of: records)
            if storefront == "fr" {
                // An archive that no version can read has to stay as it is.
                chunk.payload[chunk.payload.startIndex] ^= 0xff
                content.damagedArchive = PackedRatingHistory(chunk)
            } else {
                for record in records { ratings[record.identityKey] = record }
            }
            context.insert(chunk)
        }

        // The newest day of an app and storefront, which V7 keeps in a row.
        let app = StoreApp(
            appStoreID: 42, bundleID: nil, name: "Rated", sellerName: nil, iconURLString: nil, defaultPlatform: .iphone
        )
        context.insert(app)
        for (storefront, date, days, linkedApp) in [
            ("gb", "2026-01-06", 6, app), // Continues its archive.
            ("us", "2026-01-05", 5.5, nil), // Newer than the archived copy.
            ("jp", "2026-01-05", 4.5, nil), // Older than the archived copy.
            ("de", "2025-12-31", 0, app), // Has no archive yet.
        ] as [(String, String, Double, StoreApp?)] {
            let row = AppDailyRating(
                appStoreID: 42, storefront: storefront, ratingCount: 1_000, averageRating: nil, oneStarRatingCount: 7,
                ratingDate: date, observedAt: start.addingTimeInterval(days * 86_400), submissionCount: 3, winningCount: 2,
                confidence: "evidence", source: .appStorePage, storeApp: linkedApp
            )
            context.insert(row)
            content.dayRowCount += 1
            if storefront != "jp" { ratings[row.identityKey] = RatingHistoryRecord(row) }
        }
        content.ratings = Array(ratings.values)
    }

    /// Days of one app, storefront and year in the form of version 0.4.6.
    private func jsonArchive(of records: [RatingHistoryRecord]) throws -> RatingHistoryChunk {
        let json = try JSONEncoder().encode(records)
        let chunk = RatingHistoryChunk(
            appStoreID: records[0].appStoreID, storefront: records[0].storefront, year: String(records[0].ratingDate.prefix(4))
        )
        chunk.recordCount = records.count
        chunk.firstObservedAt = records.map(\.observedAt).min()!
        chunk.lastObservedAt = records.map(\.observedAt).max()!
        chunk.formatVersion = PackedRatingHistory.jsonFormat
        chunk.uncompressedByteCount = json.count
        chunk.digest = Data(SHA256.hash(data: json))
        chunk.payload = try (json as NSData).compressed(using: .zlib) as Data
        return chunk
    }

    // MARK: - Checks

    private func expectUpgraded(
        _ container: ModelContainer, holds expected: ReleasedContent, dayRowCount: Int = 0
    ) throws {
        let context = ModelContext(container)
        #expect(try context.fetchCount(FetchDescriptor<RankingFact>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<RankingAppRevision>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<AppStoreScreenshot>()) == 0)
        let pages = try context.fetch(FetchDescriptor<AppStorefrontMetadata>())
        #expect(pages.count == 4)
        #expect(pages.allSatisfy { $0.descriptionText == nil && $0.releaseNotes == nil })

        let crawls = try context.fetch(FetchDescriptor<RankingCrawlRecord>())
        #expect(crawls.count == expected.lists.count)
        let lists = try RankingResultStore.lists(of: crawls, in: context)
        #expect(lists.count == expected.lists.count)
        for (key, apps) in expected.lists { #expect(lists[key]?.holds(apps) == true) }
        let chunkKeys = try RankingResultStore.versions(queryKeys: Array(Set(crawls.map(\.queryKey))), in: context)
            .map(\.chunkKey)
        let headers = try RankingResultStore.packedLists(chunkKeys: chunkKeys, in: context)
            .flatMap { try $0.expanded().crawls }
        #expect(Dictionary(uniqueKeysWithValues: headers.map { ($0.observationKey, $0.resultCount) }) == expected.resultCounts)

        let listings = try StorefrontListingStore.listings(appStoreID: 100, in: context)
        #expect(listings.count == expected.listings.count)
        for page in pages { #expect(listings[page.storefront] == expected.listings[page.identityKey]) }
        #expect(listings["us"]?.descriptionText.map { Array($0.utf8) } == Array("Cafe\u{301} 👩‍👩‍👧".utf8))

        let archives = try context.fetch(FetchDescriptor<RatingHistoryChunk>())
        #expect(archives.count == 5)
        let damaged = archives.filter { $0.storefront == "fr" }.map(PackedRatingHistory.init)
        #expect(damaged == [expected.damagedArchive])
        let readable = archives.filter { $0.storefront != "fr" }
        #expect(readable.allSatisfy { $0.formatVersion == PackedRatingHistory.columnFormat })
        #expect(try readable.flatMap(RatingHistoryStore.records).sorted { $0.identityKey < $1.identityKey }
            == expected.ratings.sorted { $0.identityKey < $1.identityKey })
        #expect(try context.fetchCount(FetchDescriptor<AppDailyRating>()) == dayRowCount)

        let states = try context.fetch(FetchDescriptor<StorageMigrationState>())
        #expect(states.count == 1 + StorageSchemaV8Migrator.Step.allCases.count)
        #expect(states.allSatisfy { $0.completed && $0.pendingDeletionPayload == nil && !$0.needsCompaction })
    }

    // MARK: - Files

    /// What the app does with a released store before the V8 upgrade starts.
    private func openCurrentSchema(at url: URL) throws {
        try autoreleasepool {
            let schema = ModelContainerFactory.schema
            let container = try ModelContainer(
                for: schema, migrationPlan: OpenASOMigrationPlan.self,
                configurations: ModelConfiguration(schema: schema, url: url)
            )
            try PersistentHistoryMaintenance.prune(in: ModelContext(container))
        }
    }

    private func withCopy(of url: URL, _ body: (URL) throws -> Void) throws {
        try withTemporaryDirectory { directory in
            let copy = directory.appendingPathComponent(url.lastPathComponent)
            for suffix in ["", "-wal", "-shm"] {
                try FileManager.default.copyItem(atPath: url.path + suffix, toPath: copy.path + suffix)
            }
            try autoreleasepool { try body(copy) }
        }
    }

    private func withTemporaryDirectory(_ body: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("OpenASO-V8-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(directory)
    }
}

private enum ReleasedV7StoragePlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { Array(OpenASOMigrationPlan.schemas.prefix(7)) }
    static var stages: [MigrationStage] { Array(OpenASOMigrationPlan.stages.prefix(6)) }
}

private enum InjectedUpgradeInterruption: Error { case stop }
