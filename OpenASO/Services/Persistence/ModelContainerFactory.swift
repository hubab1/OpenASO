import CoreData
import CryptoKit
import Darwin
import Foundation
import ObjectiveC
import SwiftData
import Synchronization

enum PersistentStoreError: LocalizedError, Sendable {
    case locationUnavailable(
        folderURL: URL? = nil, problem: PersistentStoreProblem = .other, diagnosticDescription: String
    )
    case openFailed(storeURL: URL, problem: PersistentStoreProblem = .other, diagnosticDescription: String)
    /// The upgrade needs the store alone, but another process has it open.
    case inUse(storeURL: URL)
    case unexpected(diagnosticDescription: String)

    var storeURL: URL? {
        switch self {
        case .openFailed(let storeURL, _, _), .inUse(let storeURL): storeURL
        case .locationUnavailable, .unexpected: nil
        }
    }

    /// The file or folder that a person has to look at.
    var fileURL: URL? {
        if case .locationUnavailable(let folderURL, _, _) = self { folderURL } else { storeURL }
    }

    var problem: PersistentStoreProblem {
        switch self {
        case .locationUnavailable(_, let problem, _), .openFailed(_, let problem, _): problem
        case .inUse: .inUse
        case .unexpected: .other
        }
    }

    var diagnosticDescription: String {
        switch self {
        case .locationUnavailable(_, _, let diagnosticDescription),
             .openFailed(_, _, let diagnosticDescription),
             .unexpected(let diagnosticDescription):
            diagnosticDescription
        case .inUse:
            String(reflecting: StorageUpgradeError.storeInUse)
        }
    }

    var errorDescription: String? { problem.title }

    var recoverySuggestion: String? { problem.advice }

    var diagnosticReport: String {
        var lines = ["\(problem.title). \(problem.advice)"]
        if let storeURL {
            lines.append("Database: \(storeURL.path(percentEncoded: false))")
        }
        lines.append("Details: \(diagnosticDescription)")
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
        lines.append("OpenASO \(version), macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        // People paste this into public pages, so the name of their account stays out of it.
        return lines.joined(separator: "\n").replacing(NSHomeDirectory(), with: "~")
    }
}

enum ModelContainerFactory {
    private static let writingContexts = Mutex<Set<ObjectIdentifier>>([])

    typealias ContainerOpener = (Schema, ModelConfiguration) throws -> ModelContainer

    static var schema: Schema {
        Schema(versionedSchema: OpenASOMigrationPlan.currentSchema)
    }

    static func makeModelContainer(
        isStoredInMemoryOnly: Bool,
        namespace: AppNamespace = .current,
        opener: ContainerOpener = openModelContainer,
        progress: (@Sendable (StoragePreparationProgress) -> Void)? = nil
    ) throws -> ModelContainer {
        let schema = Self.schema
        if isStoredInMemoryOnly {
            let configuration = ModelConfiguration(
                schema: schema,
                isStoredInMemoryOnly: true
            )
            progress?(.opening)
            let container = try opener(schema, configuration)
            progress?(.ready)
            return container
        }

        let persistentStoreURL: URL
        do {
            persistentStoreURL = try storeURL(namespace: namespace)
        } catch {
            throw PersistentStoreError.locationUnavailable(
                folderURL: (error as NSError).userInfo[NSFilePathErrorKey].map { URL(filePath: "\($0)") },
                problem: PersistentStoreProblem(error, fileURL: nil),
                diagnosticDescription: String(reflecting: error)
            )
        }

        return try makePersistentModelContainer(
            at: persistentStoreURL,
            opener: opener, progress: progress
        )
    }

    static func makePersistentModelContainer(
        at storeURL: URL,
        opener: ContainerOpener = openModelContainer,
        compactStore: (URL) throws -> Void = PersistentStoreCompactor.compactIfNeeded,
        progress: (@Sendable (StoragePreparationProgress) -> Void)? = nil
    ) throws -> ModelContainer {
        do {
            progress?(.opening)
            let container = try withMigrationAccess(for: storeURL, progress: progress) { canMigrate in
                try openStore(
                    at: storeURL, canMigrate: canMigrate, opener: opener, compactStore: compactStore, progress: progress
                )
            }
            progress?(.ready)
            return container
        } catch {
            let problem = PersistentStoreProblem(error, fileURL: storeURL)
            if problem == .inUse { throw PersistentStoreError.inUse(storeURL: storeURL) }
            throw PersistentStoreError.openFailed(
                storeURL: storeURL, problem: problem,
                diagnosticDescription: String(reflecting: error)
            )
        }
    }

    private static func openStore(
        at storeURL: URL, canMigrate: Bool, opener: ContainerOpener, compactStore: (URL) throws -> Void,
        progress: (@Sendable (StoragePreparationProgress) -> Void)?
    ) throws -> ModelContainer {
        let schema = Self.schema
        let configuration = ModelConfiguration(schema: schema, url: storeURL)
        if hasCurrentSchema(at: storeURL) {
            let ready: ModelContainer? = try autoreleasepool {
                let container = try opener(schema, configuration)
                let states = try ModelContext(container).fetch(FetchDescriptor<StorageMigrationState>())
                let isMaintained = !canMigrate || !states.contains(where: \.needsCompaction)
                return isUpgradeComplete(states) && isMaintained ? container : nil
            }
            if let ready { return ready }
        }
        guard !PersistentStoreProblem.isSavedByNewerVersion(storeAt: storeURL) else {
            throw StorageUpgradeError.newerVersion
        }
        // A failed migration owner also releases its lock. Shared access
        // alone does not prove that the upgrade finished.
        guard canMigrate else { throw StorageUpgradeError.storeInUse }
        if FileManager.default.fileExists(atPath: storeURL.path) {
            try PersistentStoreCompactor.requireNoOlderClients(at: storeURL)
            try StorageSchemaV8Migrator.restoreEmptiedTables(at: storeURL)
        }
        try autoreleasepool {
            let container = try opener(schema, configuration)
            try RankingSchemaV6Migrator.migrateIfNeeded(in: container)
            // No app consumer persists SwiftData history tokens. Research
            // observations live in model entities, not this change log.
            try PersistentHistoryMaintenance.prune(in: ModelContext(container))
        }
        try StorageSchemaV7Migrator.migrateIfNeeded(at: storeURL, progress: progress)
        try StorageSchemaV8Migrator.migrateIfNeeded(at: storeURL, progress: progress)
        progress?(.compacting)
        var compactionFinished = false
        do {
            try compactStore(storeURL)
            compactionFinished = true
        } catch {
            guard PersistentStoreCompactor.canRetryLater(error) else { throw error }
            // Logical migration has already verified all research data.
            // Reopening still has to succeed before returning a usable store.
            OpenASOLog.rankingMigration.error("Optional storage compaction deferred: \(String(reflecting: error), privacy: .public)")
        }
        let container = try opener(schema, configuration)
        if compactionFinished {
            let context = ModelContext(container)
            for state in try context.fetch(FetchDescriptor<StorageMigrationState>()) { state.needsCompaction = false }
            try context.save()
        }
        return container
    }

    /// Reads only the metadata, so a normal launch can skip looking for older
    /// clients and other work that protects a schema change.
    private static func hasCurrentSchema(at storeURL: URL) -> Bool {
        guard let stored = NSPersistentStoreCoordinator.entityVersionHashes(ofStoreAt: storeURL) else { return false }
        return stored == NSManagedObjectModel.makeManagedObjectModel(for: OpenASOMigrationPlan.currentSchema.models)?
            .entityVersionHashesByName
    }

    private static func isUpgradeComplete(_ states: [StorageMigrationState]) -> Bool {
        let completed = Set(states.filter { $0.completed && $0.pendingDeletionPayload == nil }.map(\.migrationKey))
        return completed.contains(StorageSchemaV7Migrator.stateKey)
            && completed.isSuperset(of: StorageSchemaV8Migrator.Step.allCases.map(\.rawValue))
    }

    /// Serialize complete worker transactions across app, MCP, and refresh
    /// processes. Fresh contexts prevent cached chunks from overwriting a
    /// different writer's committed days. No network await occurs under this lock.
    static func withWriteTransaction<Value>(
        in container: ModelContainer, _ operation: (ModelContext) throws -> Value
    ) throws -> Value {
        try withTransactionAccess(in: container, mode: LOCK_EX) {
            let context = ModelContext(container)
            context.autosaveEnabled = false
            let identity = ObjectIdentifier(context)
            writingContexts.withLock { _ = $0.insert(identity) }
            defer { writingContexts.withLock { _ = $0.remove(identity) } }
            do {
                let result = try operation(context)
                if context.hasChanges { try context.save() }
                return result
            } catch {
                context.rollback()
                throw error
            }
        }
    }

    /// A bounded history query reads chunk metadata first and payloads later,
    /// under one shared lease. Fresh contexts avoid mixing cached generations.
    /// Reads inside an existing write transaction reuse its exclusive lease.
    static func withReadTransaction<Value>(
        in context: ModelContext, _ operation: (ModelContext) throws -> Value
    ) throws -> Value {
        if writingContexts.withLock({ $0.contains(ObjectIdentifier(context)) }) {
            return try operation(context)
        }
        return try withTransactionAccess(in: context.container, mode: LOCK_SH) {
            if context.hasChanges { return try operation(context) }
            let fresh = ModelContext(context.container)
            fresh.autosaveEnabled = false
            return try operation(fresh)
        }
    }

    private static func withTransactionAccess<Value>(
        in container: ModelContainer, mode: Int32, _ operation: () throws -> Value
    ) throws -> Value {
        let configuration = container.configurations.first!
        let identity = configuration.isStoredInMemoryOnly
            ? "memory:\(ObjectIdentifier(container))"
            : configuration.url.standardizedFileURL.path
        let digest = SHA256.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("OpenASO-Writes", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("\(digest).lock")
        let descriptor = url.path.withCString { Darwin.open($0, O_CREAT | O_RDWR | O_CLOEXEC, S_IRUSR | S_IWUSR) }
        guard descriptor >= 0 else { throw CocoaError(.fileWriteUnknown) }
        defer { Darwin.close(descriptor) }
        while flock(descriptor, mode) != 0 {
            guard errno == EINTR else { throw CocoaError(.fileLocking) }
        }
        defer { flock(descriptor, LOCK_UN) }
        return try operation()
    }

    private static func storeURL(namespace: AppNamespace) throws -> URL {
        let storeDirectoryURL = try namespace.applicationSupportDirectoryURL()
            .appendingPathComponent("SwiftData", isDirectory: true)
        try FileManager.default.createDirectory(at: storeDirectoryURL, withIntermediateDirectories: true)
        return storeDirectoryURL.appendingPathComponent("default.store", isDirectory: false)
    }

    private static func openModelContainer(
        schema: Schema,
        configuration: ModelConfiguration
    ) throws -> ModelContainer {
        try ModelContainer(
            for: schema,
            migrationPlan: OpenASOMigrationPlan.self,
            configurations: [configuration]
        )
    }

    private static func withMigrationAccess(
        for storeURL: URL,
        progress: (@Sendable (StoragePreparationProgress) -> Void)?,
        _ operation: (Bool) throws -> ModelContainer
    ) throws -> ModelContainer {
        let lockDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("OpenASO-Migrations", isDirectory: true)
        try FileManager.default.createDirectory(
            at: lockDirectory,
            withIntermediateDirectories: true
        )
        let digest = SHA256.hash(data: Data(storeURL.standardizedFileURL.path.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
        let lockURL = lockDirectory.appendingPathComponent("\(digest).lock")
        let descriptor = lockURL.path.withCString {
            Darwin.open($0, O_CREAT | O_RDWR | O_CLOEXEC, S_IRUSR | S_IWUSR)
        }
        guard descriptor >= 0 else {
            throw CocoaError(.fileWriteUnknown)
        }
        let lease = PersistentStoreLease(descriptor: descriptor)
        let exclusive = flock(descriptor, LOCK_EX | LOCK_NB) == 0
        if !exclusive {
            guard errno == EWOULDBLOCK || errno == EAGAIN else { throw CocoaError(.fileLocking) }
            if flock(descriptor, LOCK_SH | LOCK_NB) != 0 {
                progress?(.waitingForClients)
                while flock(descriptor, LOCK_SH) != 0 {
                    guard errno == EINTR else { throw CocoaError(.fileLocking) }
                }
                progress?(.opening)
            }
        }
        let container = try operation(exclusive)
        if exclusive, flock(descriptor, LOCK_SH) != 0 { throw CocoaError(.fileLocking) }
        // Hold shared access for the container's lifetime. Another app, MCP,
        // or refresh process can read/write, but cannot compact a live store.
        let key = UnsafeRawPointer(bitPattern: UInt(bitPattern: ObjectIdentifier(PersistentStoreLease.self)))!
        objc_setAssociatedObject(container, key, lease, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return container
    }
}

private final class PersistentStoreLease: Sendable {
    let descriptor: Int32

    init(descriptor: Int32) { self.descriptor = descriptor }

    deinit {
        flock(descriptor, LOCK_UN)
        Darwin.close(descriptor)
    }
}
