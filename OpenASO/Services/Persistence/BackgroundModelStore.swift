import AppKit
import CoreData
import Dispatch
import Foundation
import SwiftData

/// Runs database work off the main thread.
///
/// Writes run one after another. Reads have workers of their own, so a screen
/// never waits for a refresh that is saving or for another long read.
actor BackgroundModelStore {
    private static let readerCount = 4

    nonisolated let modelContainer: ModelContainer
    private let writer: BackgroundModelContextWorker
    private let readers: [BackgroundModelContextWorker]
    private var readsInProgress: [Int]

    init(modelContainer: ModelContainer) {
        self.modelContainer = modelContainer
        writer = BackgroundModelContextWorker(modelContainer: modelContainer)
        readers = (0..<Self.readerCount).map { _ in BackgroundModelContextWorker(modelContainer: modelContainer) }
        readsInProgress = Array(repeating: 0, count: Self.readerCount)
    }

    func read<Value: Sendable>(
        _ operation: @Sendable (ModelContext) throws -> Value
    ) async throws -> Value {
        let reader = leastBusyReader()
        readsInProgress[reader] += 1
        defer { readsInProgress[reader] -= 1 }
        return try await readers[reader].read(operation)
    }

    /// Reads rows that one save replaces together, such as a search and its
    /// results. Waits for a save in progress, so it never sees half of it.
    func readTransaction<Value: Sendable>(
        _ operation: @Sendable (ModelContext) throws -> Value
    ) async throws -> Value {
        try await read { try ModelContainerFactory.withReadTransaction(in: $0, operation) }
    }

    func write<Value: Sendable>(
        _ operation: @Sendable (ModelContext) throws -> Value
    ) async throws -> Value {
        try await writer.write(operation)
    }

    func fetch<Model: PersistentModel, Value: Sendable>(
        _ descriptor: FetchDescriptor<Model>,
        map transform: @Sendable ([Model]) throws -> Value
    ) async throws -> Value {
        try await read { try transform($0.fetch(descriptor)) }
    }

    func fetchCount<Model: PersistentModel>(
        _ descriptor: FetchDescriptor<Model>
    ) async throws -> Int {
        try await read { try $0.fetchCount(descriptor) }
    }

    private func leastBusyReader() -> Int {
        readsInProgress.indices.min { readsInProgress[$0] < readsInProgress[$1] } ?? 0
    }

    /// Emits when this or another OpenASO process saves, and when the app
    /// becomes active, because a message can get lost while the Mac sleeps.
    /// Changes that come while the last one is still being handled count as one.
    nonisolated func changes() -> AsyncStream<Void> {
        let storeURL = modelContainer.configurations.first?.url
        let (changes, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        nonisolated(unsafe) let observer = NotificationCenter.default.addObserver(
            forName: .NSPersistentStoreRemoteChange, object: nil, queue: nil
        ) { notification in
            guard notification.userInfo?[NSPersistentStoreURLKey] as? URL == storeURL else { return }
            continuation.yield()
        }
        nonisolated(unsafe) let activation = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: nil
        ) { _ in continuation.yield() }
        continuation.onTermination = { _ in
            NotificationCenter.default.removeObserver(observer)
            NotificationCenter.default.removeObserver(activation)
        }
        return changes
    }
}

/// Every operation gets a new context. A context keeps the values it read
/// first, while other workers and processes go on saving.
private actor BackgroundModelContextWorker {
    // SwiftData's default executor can run synchronous jobs on the caller's
    // thread. Own a serial queue so database I/O cannot borrow the UI thread.
    private nonisolated let executor = DispatchSerialQueue(
        label: "com.thirdtech.openaso.persistence",
        qos: .userInitiated,
        target: .global(qos: .userInitiated)
    )
    private let modelContainer: ModelContainer
    private var lastHistoryPruneAt: Date?

    nonisolated var unownedExecutor: UnownedSerialExecutor {
        executor.asUnownedSerialExecutor()
    }

    init(modelContainer: ModelContainer) {
        self.modelContainer = modelContainer
    }

    func read<Value: Sendable>(
        _ operation: @Sendable (ModelContext) throws -> Value
    ) throws -> Value {
        let modelContext = ModelContext(modelContainer)
        modelContext.autosaveEnabled = false
        return try operation(modelContext)
    }

    func write<Value: Sendable>(
        _ operation: @Sendable (ModelContext) throws -> Value
    ) throws -> Value {
        try ModelContainerFactory.withWriteTransaction(in: modelContainer) { modelContext in
            let value = try operation(modelContext)
            try modelContext.save()
            let now = Date.now
            if now.timeIntervalSince(lastHistoryPruneAt ?? .distantPast) >= 3_600 {
                lastHistoryPruneAt = now
                do { try PersistentHistoryMaintenance.prune(in: modelContext) }
                catch {
                    OpenASOLog.rankingMigration.error("Internal history maintenance failed: \(String(reflecting: error), privacy: .public)")
                }
            }
            return value
        }
    }
}
