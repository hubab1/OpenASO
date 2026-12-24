import CoreData
import Foundation

enum StorageUpgradeError: LocalizedError {
    case storeInUse
    case newerVersion
    case incompleteCopy(String)
    case damagedSource(entity: String, attribute: String)

    var errorDescription: String? {
        switch self {
        case .storeInUse:
            "Another process has the database open, but its upgrade needs it alone."
        case .newerVersion:
            "The database has a newer format than this version knows."
        case .incompleteCopy(let part):
            "The compressed copy of the \(part) did not match the original. The original was kept."
        case .damagedSource(let entity, let attribute):
            "A \(entity) row has no readable \(attribute). Nothing was removed."
        }
    }
}

extension NSPersistentStoreCoordinator {
    /// The schema of a store, read without opening it.
    ///
    /// Reading adds an empty log next to a store that has none, but a store
    /// that turns out to be unreadable has to keep its files as they are. Core
    /// Data never removes the log, so only a copy without it is unknown here.
    static func entityVersionHashes(ofStoreAt url: URL) -> [String: Data]? {
        guard FileManager.default.fileExists(atPath: url.path + "-wal") else { return nil }
        let metadata = try? metadataForPersistentStore(type: .sqlite, at: url)
        return metadata?[NSStoreModelVersionHashesKey] as? [String: Data]
    }
}

/// Core Data access to a store that is being upgraded. Every batch runs in a
/// new context, so it always starts from what is on disk and holds no memory
/// afterwards.
struct StorageUpgradeStore: Sendable {
    let coordinator: NSPersistentStoreCoordinator

    func perform<Value>(_ body: (NSManagedObjectContext) throws -> Value) throws -> Value {
        try autoreleasepool {
            let context = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
            context.persistentStoreCoordinator = coordinator
            context.undoManager = nil
            // performAndWait only returns after the closure ran.
            nonisolated(unsafe) let body = body
            return try context.performAndWait { try body(context) }
        }
    }

    /// Changes the state of one upgrade step.
    func update(_ stateKey: String, _ change: (NSManagedObject) -> Void) throws {
        try perform { context in
            change(try context.upgradeState(stateKey) ?? context.insertUpgradeState(stateKey))
            try context.save()
        }
    }
}

/// One fetched row. A missing required value means the source is damaged.
struct StorageUpgradeRow {
    let entity: String
    let values: NSDictionary

    func value<Value>(_ key: String) throws -> Value {
        guard let value = values.object(forKey: key) as? Value else {
            throw StorageUpgradeError.damagedSource(entity: entity, attribute: key)
        }
        return value
    }

    func optional<Value>(_ key: String) -> Value? { values.object(forKey: key) as? Value }

    func objectID(_ key: String = NSManagedObjectContext.objectIDKey) throws -> NSManagedObjectID { try value(key) }
    func integer(_ key: String) throws -> Int { try (value(key) as NSNumber).intValue }
    func appStoreID(_ key: String = "appStoreID") throws -> Int64 { try (value(key) as NSNumber).int64Value }
}

extension NSManagedObjectContext {
    static let objectIDKey = "objectID"

    /// Rows as plain dictionaries, which cost a fraction of managed objects.
    /// Without `keys`, a row holds every attribute.
    func rows(
        _ entity: String, _ keys: [String] = [], includesObjectID: Bool = false, where predicate: NSPredicate? = nil
    ) throws -> [StorageUpgradeRow] {
        let request = NSFetchRequest<NSDictionary>(entityName: entity)
        request.resultType = .dictionaryResultType
        request.predicate = predicate
        var properties: [Any] = keys
        if includesObjectID {
            let objectID = NSExpressionDescription()
            objectID.name = Self.objectIDKey
            objectID.expression = .expressionForEvaluatedObject()
            objectID.expressionResultType = .objectIDAttributeType
            properties.append(objectID)
        }
        if !properties.isEmpty { request.propertiesToFetch = properties }
        return try fetch(request).map { StorageUpgradeRow(entity: entity, values: $0) }
    }

    /// Distinct values behind `cursor`, in the order the store sorts them.
    func distinctStrings(_ entity: String, _ key: String, after cursor: String?, where predicate: NSPredicate? = nil) throws -> [String] {
        let request = NSFetchRequest<NSDictionary>(entityName: entity)
        request.resultType = .dictionaryResultType
        request.propertiesToFetch = [key]
        request.returnsDistinctResults = true
        request.sortDescriptors = [NSSortDescriptor(key: key, ascending: true)]
        request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            cursor.map { NSPredicate(format: "%K > %@", key, $0) }, predicate
        ].compactMap(\.self))
        return try fetch(request).map { try StorageUpgradeRow(entity: entity, values: $0).value(key) }
    }

    func rowCount(_ entity: String, where predicate: NSPredicate? = nil) throws -> Int {
        let request = NSFetchRequest<any NSFetchRequestResult>(entityName: entity)
        request.predicate = predicate
        return try count(for: request)
    }

    func total(_ entity: String, _ key: String) throws -> Int {
        try rows(entity, [key]).reduce(0) { try $0 + $1.integer(key) }
    }

    func upgradeState(_ key: String) throws -> NSManagedObject? {
        let request = NSFetchRequest<NSManagedObject>(entityName: "StorageMigrationState")
        request.predicate = NSPredicate(format: "migrationKey == %@", key)
        request.fetchLimit = 1
        return try fetch(request).first
    }

    fileprivate func insertUpgradeState(_ key: String) -> NSManagedObject {
        let state = NSEntityDescription.insertNewObject(forEntityName: "StorageMigrationState", into: self)
        state.setValuesForKeys(["migrationKey": key, "archivedRecordCount": 0, "completed": false, "needsCompaction": true])
        return state
    }
}
