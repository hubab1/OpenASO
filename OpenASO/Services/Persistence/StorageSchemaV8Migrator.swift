import CoreData
import Foundation
import SwiftData

/// Moves result lists, screenshots, page texts and daily ratings into the
/// packed rows of schema V8.
///
/// Every batch is saved, read back from disk and compared before the cursor
/// moves behind it, so an interrupted upgrade packs an unchecked batch again.
/// Original rows are only removed once the complete copy has been counted
/// against them. Like the V7 upgrade, this uses the public Core Data bridge
/// and never touches private SQLite tables.
enum StorageSchemaV8Migrator {
    enum Step: String, CaseIterable, Sendable {
        case rankings = "storage-v8-rankings"
        case listings = "storage-v8-listings"
        case ratings = "storage-v8-ratings"
    }

    /// Needs exclusive access to the store. `afterSave` runs behind every
    /// save. Tests throw from it to interrupt the upgrade.
    static func migrateIfNeeded(
        at storeURL: URL,
        afterSave: (Step) throws -> Void = { _ in },
        progress: (@Sendable (StoragePreparationProgress) -> Void)? = nil
    ) throws {
        // Nothing reads the change history of an upgrade, and recording it
        // would write every packed row twice. This needs a store whose earlier
        // history was pruned.
        let packed = try withStore(at: storeURL, options: [NSPersistentHistoryTrackingKey: false]) { store in
            let meter = try store.perform { context in
                ProgressMeter(work: [
                    .rankings: try context.rowCount("RankingFact"), .listings: try context.rowCount("AppStorefrontMetadata"),
                    .ratings: try context.rowCount(PackedRatingHistory.entity, where: outdatedRatings)
                        + context.rowCount("AppDailyRating")
                ], report: progress)
            }
            try packRankings(in: store, meter: meter, afterSave: afterSave)
            try packListings(in: store, meter: meter, afterSave: afterSave)
            try packRatings(in: store, meter: meter, afterSave: afterSave)
            return try store.perform(packedEntities)
        }
        if !packed.isEmpty {
            progress?(.compacting)
            try removeRows(of: packed, at: storeURL)
        }
        // Replacing tables starts a new history, so these saves add to it.
        try withStore(at: storeURL, options: [NSPersistentHistoryTrackingKey: true]) { store in
            for step in Step.allCases where try store.perform({ try !state(of: step, in: $0).completed }) {
                try complete(step, in: store)
                try afterSave(step)
            }
        }
    }

    // MARK: - Opening

    private static func currentModel() throws -> NSManagedObjectModel {
        guard let model = NSManagedObjectModel.makeManagedObjectModel(for: OpenASOSchemaV8.models) else {
            throw CocoaError(.persistentStoreInvalidType)
        }
        return model
    }

    private static func withStore<Value>(
        at url: URL, model: NSManagedObjectModel? = nil, options: [String: Any],
        _ body: (StorageUpgradeStore) throws -> Value
    ) throws -> Value {
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: try model ?? currentModel())
        let store = try coordinator.addPersistentStore(type: .sqlite, at: url, options: options.merging(
            [NSSQLitePragmasOption: ["cache_size": "-65536"]], uniquingKeysWith: { $1 }
        ))
        defer { try? coordinator.remove(store) }
        return try body(StorageUpgradeStore(coordinator: coordinator))
    }

    // MARK: - Removing originals

    private static let placeholderSuffix = "Placeholder"

    /// The entities whose rows are all packed and checked.
    private static func packedEntities(in context: NSManagedObjectContext) throws -> [String] {
        var entities: [String] = []
        if try state(of: .rankings, in: context).isRemovingOriginals { entities += ["RankingFact", "RankingAppRevision"] }
        if try state(of: .listings, in: context).isRemovingOriginals { entities += ["AppStoreScreenshot"] }
        if try state(of: .ratings, in: context).isRemovingOriginals { entities += ["AppDailyRating"] }
        return try entities.filter { try context.rowCount($0) > 0 }
    }

    /// Core Data drops the table of an entity that a schema no longer has and
    /// creates an empty one for an entity that it gains. Doing both takes
    /// seconds. Deleting millions of rows takes minutes, so that is only the
    /// fallback.
    private static func removeRows(of entities: [String], at storeURL: URL) throws {
        do {
            try migrateStore(at: storeURL, to: interimModel(without: entities))
        } catch {
            OpenASOLog.rankingMigration.error("Deleting original rows one by one: \(String(reflecting: error), privacy: .public)")
            return try withStore(at: storeURL, options: [NSPersistentHistoryTrackingKey: false]) { store in
                // Core Data refuses to delete daily ratings in bulk because of
                // their link to an app. Nothing reads them, so they can stay.
                for entity in entities where entity != "AppDailyRating" {
                    try store.perform { _ = try $0.execute(NSBatchDeleteRequest(fetchRequest: NSFetchRequest(entityName: entity))) }
                }
            }
        }
        try migrateStore(at: storeURL, to: currentModel())
    }

    /// The schema between the two steps above. Placeholders keep every other
    /// entity in its position. Core Data would rewrite all rows of the others.
    static func interimModel(without removed: [String]) throws -> NSManagedObjectModel {
        guard let model = try currentModel().copy() as? NSManagedObjectModel else {
            throw CocoaError(.persistentStoreInvalidType)
        }
        for entity in model.entities where !removed.contains(entity.name ?? "") {
            entity.properties.removeAll { property in
                removed.contains((property as? NSRelationshipDescription)?.destinationEntity?.name ?? "")
            }
        }
        model.entities.removeAll { removed.contains($0.name ?? "") }
        model.entities += removed.map { name in
            let placeholder = NSEntityDescription()
            placeholder.name = name + placeholderSuffix
            return placeholder
        }
        return model
    }

    /// An upgrade that stops between those steps leaves a store that matches no
    /// version of the schema. Call this before SwiftData opens it.
    static func restoreEmptiedTables(at storeURL: URL) throws {
        guard let hashes = NSPersistentStoreCoordinator.entityVersionHashes(ofStoreAt: storeURL),
              hashes.keys.contains(where: { $0.hasSuffix(placeholderSuffix) }) else { return }
        try migrateStore(at: storeURL, to: currentModel())
    }

    private static func migrateStore(at storeURL: URL, to model: NSManagedObjectModel) throws {
        // With tracking off, Core Data fails to replace tables of a store that
        // once had a change history.
        try withStore(at: storeURL, model: model, options: [
            NSPersistentHistoryTrackingKey: true,
            NSMigratePersistentStoresAutomaticallyOption: true, NSInferMappingModelAutomaticallyOption: true
        ]) { _ in }
    }

    // MARK: - Step state

    private struct StepState {
        var cursor: String?
        /// Rows packed so far, in the unit the step counts its source in.
        var packedCount = 0
        /// The copy is complete and checked. Only the originals are left.
        var isRemovingOriginals = false
        var completed = false
    }

    private static func state(of step: Step, in context: NSManagedObjectContext) throws -> StepState {
        guard let row = try context.upgradeState(step.rawValue) else { return StepState() }
        return StepState(
            cursor: row.value(forKey: "lastIdentityKey") as? String,
            packedCount: row.value(forKey: "archivedRecordCount") as? Int ?? 0,
            isRemovingOriginals: row.value(forKey: "pendingDeletionPayload") != nil,
            completed: row.value(forKey: "completed") as? Bool ?? false
        )
    }

    private static func startRemovingOriginals(of step: Step, in store: StorageUpgradeStore) throws {
        try store.update(step.rawValue) { state in
            state.setValue(Data("originals".utf8), forKey: "pendingDeletionPayload")
        }
    }

    private static func complete(_ step: Step, in store: StorageUpgradeStore) throws {
        try store.update(step.rawValue) { state in
            state.setValue(nil, forKey: "pendingDeletionPayload")
            state.setValue(true, forKey: "completed")
            state.setValue(Date.now, forKey: "lastMaintenanceAt")
        }
    }

    // MARK: - Batches

    /// Saves a batch, checks it on disk and only then moves the cursor behind
    /// it. A batch that was saved but not checked is packed again by the next
    /// run, which overwrites its rows.
    private static func save<Archive: StorageUpgradeArchive>(
        _ archives: [Archive], of step: Step, past cursor: String?, by count: Int,
        in store: StorageUpgradeStore, afterSave: (Step) throws -> Void
    ) throws {
        try store.perform { context in
            let request = NSFetchRequest<NSManagedObject>(entityName: Archive.entity)
            request.predicate = NSPredicate(format: "identityKey IN %@", archives.map(\.identityKey))
            let rows = Dictionary(uniqueKeysWithValues: try context.fetch(request).map {
                (($0.value(forKey: "identityKey") as? String).map(ExactText.init), $0)
            })
            for archive in archives {
                let row = rows[ExactText(archive.identityKey)]
                    ?? NSEntityDescription.insertNewObject(forEntityName: Archive.entity, into: context)
                row.setValuesForKeys(archive.attributes)
            }
            try context.save()
        }
        try afterSave(step)
        try requireStored(archives, in: store)
        try store.update(step.rawValue) { state in
            state.setValue(cursor, forKey: "lastIdentityKey")
            state.setValue((state.value(forKey: "archivedRecordCount") as? Int ?? 0) + count, forKey: "archivedRecordCount")
        }
        try afterSave(step)
    }

    /// Reads a saved batch back from disk and compares it with what was packed.
    private static func requireStored<Archive: StorageUpgradeArchive>(
        _ archives: [Archive], in store: StorageUpgradeStore
    ) throws {
        let stored = try store.perform { context in
            try context.rows(
                Archive.entity, where: NSPredicate(format: "identityKey IN %@", archives.map(\.identityKey))
            ).map(Archive.init)
        }
        let byKey = Dictionary(uniqueKeysWithValues: stored.map { (ExactText($0.identityKey), $0) })
        guard archives.allSatisfy({ byKey[ExactText($0.identityKey)] == $0 }) else {
            throw StorageUpgradeError.incompleteCopy("database")
        }
    }

    // MARK: - Result lists

    private static func packRankings(
        in store: StorageUpgradeStore, meter: ProgressMeter, afterSave: (Step) throws -> Void
    ) throws {
        let state = try store.perform { try Self.state(of: .rankings, in: $0) }
        guard !state.completed, !state.isRemovingOriginals else { return meter.finish(.rankings) }
        meter.advance(.rankings, by: state.packedCount)
        let texts = try store.perform(rankedAppTexts)
        let queryKeys = try store.perform {
            try $0.distinctStrings("RankingCrawlRecord", "queryKey", after: state.cursor)
        }
        for batch in queryKeys.batches(of: 36) {
            let chunks = try batch.concurrentMap(batchSize: 1) { queryKey in
                try store.perform { try packedChunks(queryKey: queryKey, texts: texts, in: $0) }
            }.flatMap(\.self)
            let count = chunks.reduce(0) { $0 + $1.rankedAppCount }
            try save(chunks, of: .rankings, past: batch.last, by: count, in: store, afterSave: afterSave)
            meter.advance(.rankings, by: count)
        }
        try store.perform { context in
            guard try context.total("RankingResultChunk", "rankedAppCount") == context.rowCount("RankingFact"),
                  try context.total("RankingResultChunk", "crawlCount") == context.rowCount("RankingCrawlRecord") else {
                throw StorageUpgradeError.incompleteCopy("search results")
            }
        }
        try startRemovingOriginals(of: .rankings, in: store)
        try afterSave(.rankings)
    }

    /// App names by revision row, held once for the whole step.
    private static func rankedAppTexts(in context: NSManagedObjectContext) throws -> [NSManagedObjectID: RankedApp] {
        let rows = try context.rows(
            "RankingAppRevision", ["appStoreID", "bundleID", "name", "subtitle", "sellerName"], includesObjectID: true
        )
        return try Dictionary(uniqueKeysWithValues: rows.map { row in
            (try row.objectID(), RankedApp(
                position: 0, appStoreID: try row.appStoreID(), bundleID: row.optional("bundleID"),
                name: try row.value("name"), subtitle: row.optional("subtitle"), sellerName: row.optional("sellerName")
            ))
        })
    }

    private static func packedChunks(
        queryKey: String, texts: [NSManagedObjectID: RankedApp], in context: NSManagedObjectContext
    ) throws -> [PackedRankingChunk] {
        let crawls = try context.rows(
            "RankingCrawlRecord", ["observationKey", "observedAt", "sourceRaw", "resultCount"],
            includesObjectID: true, where: NSPredicate(format: "queryKey == %@", queryKey)
        )
        return try Dictionary(grouping: crawls) { RankingResultStore.period(of: try $0.value("observedAt")) }.map { period, crawls in
            try autoreleasepool {
                try PackedRankingChunk(
                    queryKey: queryKey, period: period, content: content(of: crawls, texts: texts, in: context)
                )
            }
        }
    }

    private static func content(
        of crawls: [StorageUpgradeRow], texts: [NSManagedObjectID: RankedApp], in context: NSManagedObjectContext
    ) throws -> RankingResultContent {
        struct Source: Hashable {
            let textID: NSManagedObjectID
            let appStoreID: Int64
        }
        var content = RankingResultContent()
        var numbers: [Source: Int] = [:]
        var entries: [NSManagedObjectID: [RankingResultLists.Entry]] = [:]
        let facts = try context.rows(
            "RankingFact", ["position", "appStoreID", "revision", "observation"],
            where: NSPredicate(format: "observation IN %@", try crawls.map { try $0.objectID() })
        )
        for fact in facts {
            let source = Source(textID: try fact.objectID("revision"), appStoreID: try fact.appStoreID())
            let number: Int
            if let known = numbers[source] {
                number = known
            } else {
                guard let app = texts[source.textID] else { throw StorageUpgradeError.incompleteCopy("app names") }
                number = content.number(of: .init(RankedApp(
                    position: 0, appStoreID: source.appStoreID, bundleID: app.bundleID, name: app.name,
                    subtitle: app.subtitle, sellerName: app.sellerName
                )))
                numbers[source] = number
            }
            entries[try fact.objectID("observation"), default: []]
                .append(.init(position: try fact.integer("position"), record: number))
        }
        for crawl in crawls {
            content.append(
                observationKey: try crawl.value("observationKey"), observedAt: try crawl.value("observedAt"),
                sourceRaw: try crawl.value("sourceRaw"), resultCount: try crawl.integer("resultCount"),
                entries: entries[try crawl.objectID()] ?? []
            )
        }
        return content
    }

    // MARK: - Screenshots and page texts

    private static func packListings(
        in store: StorageUpgradeStore, meter: ProgressMeter, afterSave: (Step) throws -> Void
    ) throws {
        let state = try store.perform { try Self.state(of: .listings, in: $0) }
        guard !state.completed else { return meter.finish(.listings) }
        meter.advance(.listings, by: state.packedCount)
        if !state.isRemovingOriginals {
            let keys = try store.perform {
                try $0.distinctStrings("AppStorefrontMetadata", "identityKey", after: state.cursor)
            }
            for batch in keys.batches(of: 7_200) {
                let listings = try batch.batches(of: 200).concurrentMap(batchSize: 1) { keys in
                    try store.perform { try packedListings(metadataKeys: keys, in: $0) }
                }.flatMap(\.self)
                try save(listings, of: .listings, past: batch.last, by: batch.count, in: store, afterSave: afterSave)
                meter.advance(.listings, by: batch.count)
            }
            try store.perform { context in
                let packedCount = try Self.state(of: .listings, in: context).packedCount
                guard try packedCount == context.rowCount("AppStorefrontMetadata"),
                      try context.total("StorefrontListingArchive", "screenshotCount") == context.rowCount("AppStoreScreenshot") else {
                    throw StorageUpgradeError.incompleteCopy("App Store pages")
                }
            }
            try startRemovingOriginals(of: .listings, in: store)
            try afterSave(.listings)
        }
        try store.perform { context in
            let texts = NSBatchUpdateRequest(entityName: "AppStorefrontMetadata")
            texts.predicate = NSPredicate(format: "descriptionText != nil OR releaseNotes != nil")
            texts.propertiesToUpdate = ["descriptionText": NSNull(), "releaseNotes": NSNull()]
            try context.execute(texts)
        }
    }

    /// One archive per page. Pages without texts or screenshots have none.
    ///
    /// Screenshots do not keep an app and storefront of their own. Every
    /// version wrote them with those of their page, and a key that says
    /// something else is stored with the screenshot.
    private static func packedListings(
        metadataKeys: [String], in context: NSManagedObjectContext
    ) throws -> [PackedStorefrontListing] {
        let pages = try context.rows(
            "AppStorefrontMetadata",
            ["identityKey", "appStoreID", "storefront", "descriptionText", "releaseNotes", "lastFetchedAt"],
            includesObjectID: true, where: NSPredicate(format: "identityKey IN %@", metadataKeys)
        )
        let rows = try context.rows(
            "AppStoreScreenshot", [
                "identityKey", "platformRaw", "displayTypeRaw", "sortOrder", "urlString", "width", "height",
                "sourceRaw", "lastFetchedAt", "metadata"
            ],
            where: NSPredicate(format: "metadata IN %@", try pages.map { try $0.objectID() })
        )
        let screenshots = try Dictionary(grouping: rows) { try $0.objectID("metadata") }
        return try pages.compactMap { page in
            let appStoreID = try page.appStoreID()
            let storefront: String = try page.value("storefront")
            let listing = StorefrontListing(
                screenshots: try screenshots[page.objectID(), default: []].map {
                    try screenshot($0, appStoreID: appStoreID, storefront: storefront)
                },
                descriptionText: page.optional("descriptionText"), releaseNotes: page.optional("releaseNotes")
            )
            guard listing != StorefrontListing() else { return nil }
            return try PackedStorefrontListing(
                identityKey: page.value("identityKey"), appStoreID: appStoreID, storefront: storefront,
                listing: listing, pageDate: page.value("lastFetchedAt")
            )
        }
    }

    private static func screenshot(
        _ row: StorageUpgradeRow, appStoreID: Int64, storefront: String
    ) throws -> ListingScreenshot {
        var result = ListingScreenshot(
            platformRaw: try row.value("platformRaw"), displayTypeRaw: try row.value("displayTypeRaw"),
            sortOrder: try row.integer("sortOrder"), urlString: try row.value("urlString"),
            width: row.optional("width"), height: row.optional("height"),
            sourceRaw: try row.value("sourceRaw"), lastFetchedAt: try row.value("lastFetchedAt")
        )
        let key: String = try row.value("identityKey")
        let usualKey = result.identityKey(appStoreID: appStoreID, storefront: storefront)
        if ExactText(usualKey) != ExactText(key) { result.identityKeyOverride = key }
        return result
    }

    // MARK: - Ratings

    private static var outdatedRatings: NSPredicate {
        NSPredicate(format: "formatVersion == %d", PackedRatingHistory.jsonFormat)
    }

    /// Rewrites JSON archives as columns, which take half the space and expand
    /// many times faster. The newest day of each app and storefront, which V7
    /// kept in a row with five indexes, joins the archive of its year. The new
    /// form is expanded and compared before it replaces the old one. An archive
    /// that cannot be read stays as it is.
    private static func packRatings(
        in store: StorageUpgradeStore, meter: ProgressMeter, afterSave: (Step) throws -> Void
    ) throws {
        let state = try store.perform { try Self.state(of: .ratings, in: $0) }
        guard !state.completed, !state.isRemovingOriginals else { return meter.finish(.ratings) }
        meter.advance(.ratings, by: state.packedCount)
        let source = try store.perform { try ratingSource(after: state.cursor, in: $0) }
        for batch in source.keys.sorted().batches(of: 3_600) {
            let archives = try batch.batches(of: 100).concurrentMap(batchSize: 1) { keys in
                try store.perform { try packedRatings(keys: keys, source: source, in: $0) }
            }.flatMap(\.self)
            let count = batch.reduce(0) { $0 + source[$1, default: RatingSource()].rowCount }
            try save(archives, of: .ratings, past: batch.last?.value, by: count, in: store, afterSave: afterSave)
            meter.advance(.ratings, by: count)
        }
        // Days of an archive that cannot be read stay in their own table.
        guard try areDaysArchived(in: store) else { return }
        try startRemovingOriginals(of: .ratings, in: store)
        try afterSave(.ratings)
    }

    /// What one yearly archive is made of.
    private struct RatingSource {
        var isOutdated = false
        /// Rows of single days, normally one at most.
        var days: [NSManagedObjectID] = []

        var rowCount: Int { days.count + (isOutdated ? 1 : 0) }
    }

    private static func ratingSource(
        after cursor: String?, in context: NSManagedObjectContext
    ) throws -> [ExactText: RatingSource] {
        var source: [ExactText: RatingSource] = [:]
        for row in try context.rows(PackedRatingHistory.entity, ["identityKey"], where: outdatedRatings) {
            source[ExactText(try row.value("identityKey")), default: RatingSource()].isOutdated = true
        }
        for row in try context.rows("AppDailyRating", ["appStoreID", "storefront", "ratingDate"], includesObjectID: true) {
            let date: String = try row.value("ratingDate")
            let key = RatingHistoryChunk.key(
                appStoreID: try row.appStoreID(), storefront: try row.value("storefront"), year: String(date.prefix(4))
            )
            source[ExactText(key), default: RatingSource()].days.append(try row.objectID())
        }
        guard let cursor = cursor.map(ExactText.init) else { return source }
        return source.filter { $0.key > cursor }
    }

    private static func packedRatings(
        keys: [ExactText], source: [ExactText: RatingSource], in context: NSManagedObjectContext
    ) throws -> [PackedRatingHistory] {
        let stored = try StoredRatings(keys: keys, source: source, in: context)
        return keys.compactMap { key in
            do {
                var records = try stored.archivedRecords(of: key)
                for day in stored.days[key] ?? [] {
                    if let archived = records[day.exactKey], archived.observedAt > day.observedAt { continue }
                    records[day.exactKey] = day
                }
                guard let any = records.values.first else { throw RatingHistoryError.invalidArchive(key.value) }
                return try PackedRatingHistory(
                    records: Array(records.values), appStoreID: any.appStoreID, storefront: any.storefront,
                    year: String(any.ratingDate.prefix(4))
                )
            } catch {
                OpenASOLog.rankingMigration.error("Rating archive \(key.value, privacy: .public) keeps its old format: \(String(reflecting: error), privacy: .public)")
                return nil
            }
        }
    }

    /// Whether the archives hold every single day as it is, or a newer
    /// observation of it.
    private static func areDaysArchived(in store: StorageUpgradeStore) throws -> Bool {
        let source = try store.perform { try ratingSource(after: nil, in: $0) }.filter { !$0.value.days.isEmpty }
        return try Array(source.keys).batches(of: 100).concurrentMap(batchSize: 1) { keys in
            try store.perform { context in
                let stored = try StoredRatings(keys: keys, source: source, in: context)
                return keys.allSatisfy { key in
                    guard let days = stored.days[key], days.count == source[key]?.days.count,
                          let archived = try? stored.archivedRecords(of: key) else { return false }
                    return days.allSatisfy { day in
                        guard let record = archived[day.exactKey] else { return false }
                        return record.observedAt > day.observedAt || record.isIdentical(to: day)
                    }
                }
            }
        }.allSatisfy(\.self)
    }

    /// The archives and single days of some keys, as they are on disk.
    private struct StoredRatings {
        private let archives: [ExactText: PackedRatingHistory]
        let days: [ExactText: [RatingHistoryRecord]]

        init(keys: [ExactText], source: [ExactText: RatingSource], in context: NSManagedObjectContext) throws {
            archives = Dictionary(uniqueKeysWithValues: try context.rows(
                PackedRatingHistory.entity, where: NSPredicate(format: "identityKey IN %@", keys.map(\.value))
            ).map { (ExactText(try $0.value("identityKey")), try PackedRatingHistory($0)) })
            days = Dictionary(grouping: try context.rows(
                "AppDailyRating", RatingHistoryRecord.columns,
                where: NSPredicate(format: "SELF IN %@", keys.flatMap { source[$0]?.days ?? [] })
            ).map(RatingHistoryRecord.init)) { ExactText($0.chunkKey) }
        }

        func archivedRecords(of key: ExactText) throws -> [ExactText: RatingHistoryRecord] {
            guard let archive = archives[key] else { return [:] }
            guard ExactText(archive.identityKey) == key else { throw RatingHistoryError.invalidArchive(key.value) }
            return Dictionary(try archive.records().map { ($0.exactKey, $0) }, uniquingKeysWith: { $1 })
        }
    }
}

// MARK: - Progress

/// Combines the three steps into one share of the whole upgrade.
private final class ProgressMeter {
    typealias Step = StorageSchemaV8Migrator.Step

    /// How long one source row takes compared with one ranked app.
    private static let weights: [Step: Double] = [.rankings: 1, .listings: 150, .ratings: 45]

    private let report: (@Sendable (StoragePreparationProgress) -> Void)?
    private let work: [Step: Double]
    private var done: [Step: Double] = [:]

    init(work: [Step: Int], report: (@Sendable (StoragePreparationProgress) -> Void)?) {
        self.report = report
        self.work = Dictionary(uniqueKeysWithValues: work.map { ($0, Double($1) * (Self.weights[$0] ?? 1)) })
    }

    func advance(_ step: Step, by count: Int) {
        done[step, default: 0] += Double(count) * (Self.weights[step] ?? 1)
        update()
    }

    func finish(_ step: Step) {
        done[step] = work[step]
        update()
    }

    private func update() {
        let total = work.values.reduce(0, +)
        guard let report, total > 0 else { return }
        report(.packing(min(1, done.values.reduce(0, +) / total)))
    }
}

// MARK: - Packed rows

/// A packed value that the upgrade writes to its entity and reads back.
private protocol StorageUpgradeArchive: Equatable {
    static var entity: String { get }
    var identityKey: String { get }
    var attributes: [String: Any] { get }
    init(_ row: StorageUpgradeRow) throws
}

private extension StorageUpgradeRow {
    func payload(_ key: String) throws -> PackedPayload {
        PackedPayload(
            data: try value(key), byteCount: try integer("\(key)ByteCount"), checksum: try value("\(key)Checksum")
        )
    }
}

extension PackedRankingChunk: StorageUpgradeArchive {
    fileprivate static let entity = "RankingResultChunk"

    fileprivate var identityKey: String { RankingResultChunk.key(queryKey: queryKey, period: period) }

    fileprivate var attributes: [String: Any] {
        [
            "identityKey": identityKey, "queryKey": queryKey, "period": period, "firstObservedAt": firstObservedAt,
            "lastObservedAt": lastObservedAt, "crawlCount": crawlCount, "rankedAppCount": rankedAppCount,
            "formatVersion": formatVersion, "lists": lists.data, "listsByteCount": lists.byteCount,
            "listsChecksum": lists.checksum, "texts": texts.data, "textsByteCount": texts.byteCount,
            "textsChecksum": texts.checksum
        ]
    }

    fileprivate init(_ row: StorageUpgradeRow) throws {
        self.init(
            queryKey: try row.value("queryKey"), period: try row.integer("period"),
            firstObservedAt: try row.value("firstObservedAt"), lastObservedAt: try row.value("lastObservedAt"),
            crawlCount: try row.integer("crawlCount"), rankedAppCount: try row.integer("rankedAppCount"),
            formatVersion: try row.integer("formatVersion"), lists: try row.payload("lists"), texts: try row.payload("texts")
        )
    }
}

extension PackedStorefrontListing: StorageUpgradeArchive {
    fileprivate static let entity = "StorefrontListingArchive"

    fileprivate var attributes: [String: Any] {
        [
            "identityKey": identityKey, "appStoreID": appStoreID, "storefront": storefront, "formatVersion": formatVersion,
            "screenshotCount": screenshotCount, "screenshots": screenshots.data,
            "screenshotsByteCount": screenshots.byteCount, "screenshotsChecksum": screenshots.checksum,
            "texts": texts.data, "textsByteCount": texts.byteCount, "textsChecksum": texts.checksum
        ]
    }

    fileprivate init(_ row: StorageUpgradeRow) throws {
        self.init(
            identityKey: try row.value("identityKey"), appStoreID: try row.appStoreID(),
            storefront: try row.value("storefront"), formatVersion: try row.integer("formatVersion"),
            screenshotCount: try row.integer("screenshotCount"), screenshots: try row.payload("screenshots"),
            texts: try row.payload("texts")
        )
    }
}

private extension RatingHistoryRecord {
    static let columns = [
        "identityKey", "appStoreID", "storefront", "ratingDate", "ratingCount", "averageRating", "oneStarRatingCount",
        "twoStarRatingCount", "threeStarRatingCount", "fourStarRatingCount", "fiveStarRatingCount", "observedAt",
        "submissionCount", "winningCount", "confidenceRaw", "sourceRaw", "storeApp.appStoreID"
    ]

    init(_ row: StorageUpgradeRow) throws {
        self.init(
            identityKey: try row.value("identityKey"), appStoreID: try row.appStoreID(),
            storefront: try row.value("storefront"), ratingDate: try row.value("ratingDate"),
            ratingCount: row.optional("ratingCount"), averageRating: row.optional("averageRating"),
            oneStarRatingCount: row.optional("oneStarRatingCount"), twoStarRatingCount: row.optional("twoStarRatingCount"),
            threeStarRatingCount: row.optional("threeStarRatingCount"),
            fourStarRatingCount: row.optional("fourStarRatingCount"),
            fiveStarRatingCount: row.optional("fiveStarRatingCount"), observedAt: try row.value("observedAt"),
            submissionCount: try row.integer("submissionCount"), winningCount: try row.integer("winningCount"),
            confidenceRaw: row.optional("confidenceRaw"), sourceRaw: try row.value("sourceRaw"),
            storeAppID: row.optional("storeApp.appStoreID")
        )
    }
}

extension PackedRatingHistory: StorageUpgradeArchive {
    fileprivate static let entity = "RatingHistoryChunk"

    fileprivate var attributes: [String: Any] {
        [
            "identityKey": identityKey, "appStoreID": appStoreID, "storefront": storefront, "year": year,
            "firstObservedAt": firstObservedAt, "lastObservedAt": lastObservedAt, "recordCount": recordCount,
            "formatVersion": formatVersion, "uncompressedByteCount": uncompressedByteCount, "digest": digest,
            "payload": payload
        ]
    }

    fileprivate init(_ row: StorageUpgradeRow) throws {
        self.init(
            appStoreID: try row.appStoreID(), storefront: try row.value("storefront"), year: try row.value("year"),
            firstObservedAt: try row.value("firstObservedAt"), lastObservedAt: try row.value("lastObservedAt"),
            recordCount: try row.integer("recordCount"), formatVersion: try row.integer("formatVersion"),
            uncompressedByteCount: try row.integer("uncompressedByteCount"), digest: try row.value("digest"),
            payload: try row.value("payload")
        )
    }
}
