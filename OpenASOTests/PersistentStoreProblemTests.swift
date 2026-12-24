import CoreData
import Foundation
import SQLite3
import SwiftData
import Testing
@testable import OpenASO

@MainActor
struct PersistentStoreProblemTests {
    @Test(arguments: [
        (NSError(domain: NSCocoaErrorDomain, code: CocoaError.fileWriteOutOfSpace.rawValue), PersistentStoreProblem.diskFull),
        (NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC)), .diskFull),
        (NSError(domain: NSCocoaErrorDomain, code: CocoaError.fileWriteNoPermission.rawValue), .noPermission),
        (NSError(domain: NSCocoaErrorDomain, code: CocoaError.fileWriteVolumeReadOnly.rawValue), .noPermission),
        (NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES)), .noPermission),
        (NSError(domain: "NSSQLiteErrorDomain", code: Int(SQLITE_FULL)), .diskFull),
        (NSError(domain: "NSSQLiteErrorDomain", code: Int(SQLITE_BUSY)), .inUse),
        (NSError(domain: "NSSQLiteErrorDomain", code: Int(SQLITE_CORRUPT)), .damaged),
        // An extended code, attached to a Cocoa error.
        (NSError(domain: NSCocoaErrorDomain, code: 256, userInfo: ["NSSQLiteErrorDomain": 2_058]), .other),
        (NSError(domain: NSCocoaErrorDomain, code: 256, userInfo: ["NSSQLiteErrorDomain": 267]), .damaged),
        (NSError(domain: NSCocoaErrorDomain, code: 256, userInfo: [
            NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))
        ]), .diskFull),
        (NSError(domain: NSCocoaErrorDomain, code: 1_560, userInfo: [
            NSDetailedErrorsKey: [NSError(domain: "Other", code: 1), NSError(domain: "NSSQLiteErrorDomain", code: 8)]
        ]), .noPermission),
        (NSError(domain: "SwiftData.SwiftDataError", code: 1), .other)
    ])
    func namesTheReasonBehindAnError(error: NSError, expected: PersistentStoreProblem) {
        #expect(PersistentStoreProblem(error, fileURL: nil) == expected)
    }

    @Test
    func everyProblemSaysThatNothingIsLost() {
        for problem in [PersistentStoreProblem.inUse, .newerVersion, .diskFull, .noPermission] {
            #expect(problem.advice.hasSuffix("Your data is safe."))
            #expect(!problem.advice.localizedStandardContains("backup"))
        }
        #expect(PersistentStoreProblem.damaged.advice.contains("OpenASO left it as it is."))
        #expect(PersistentStoreProblem.other.advice.contains("didn’t delete anything"))
        #expect(!PersistentStoreProblem.other.advice.localizedStandardContains("backup"))
    }

    @Test
    func aFileThatIsNoDatabaseIsDamagedAndStaysAsItIs() throws {
        try withTemporaryDirectory { directory in
            let url = directory.appendingPathComponent("default.store")
            let bytes = Data(repeating: 7, count: 64 * 1_024)
            try bytes.write(to: url)
            #expect(problem(openingStoreAt: url) == .damaged)
            #expect(try Data(contentsOf: url) == bytes)
        }
    }

    @Test
    func aStoreWithBrokenPagesIsDamaged() throws {
        try withTemporaryDirectory { directory in
            let url = directory.appendingPathComponent("default.store")
            var database: OpaquePointer?
            #expect(sqlite3_open(url.path, &database) == SQLITE_OK)
            let rows = "WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 2000) SELECT i, 'meeting notes' FROM n"
            #expect(sqlite3_exec(database, "CREATE TABLE note (id INTEGER PRIMARY KEY, text TEXT); INSERT INTO note \(rows)", nil, nil, nil) == SQLITE_OK)
            sqlite3_close(database)
            #expect(PersistentStoreProblem(HiddenReason(), fileURL: url, freeBytes: 1_000_000_000) == .other)

            var data = try Data(contentsOf: url)
            data.replaceSubrange(4_096..., with: Data(repeating: 0xA5, count: data.count - 4_096))
            try data.write(to: url)
            #expect(PersistentStoreProblem(HiddenReason(), fileURL: url, freeBytes: 1_000_000_000) == .damaged)
            #expect(try Data(contentsOf: url) == data)
        }
    }

    @Test
    func aHealthyStoreIsNotCalledDamagedWhenTheReasonIsUnknown() throws {
        try withTemporaryDirectory { directory in
            let url = try makeStore(in: directory)
            #expect(PersistentStoreProblem(HiddenReason(), fileURL: url, freeBytes: 1_000_000_000) == .other)
            #expect(PersistentStoreProblem(HiddenReason(), fileURL: url, freeBytes: 0) == .diskFull)
        }
    }

    @Test
    func aStoreWithoutPermissionSaysSo() throws {
        try withTemporaryDirectory { directory in
            let url = try makeStore(in: directory)
            try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: url.path)
            #expect(problem(openingStoreAt: url) == .noPermission)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)

            try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
            #expect(PersistentStoreProblem(HiddenReason(), fileURL: url) == .noPermission)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
            #expect(problem(openingStoreAt: url) == nil)
        }
    }

    @Test
    func aStoreOfANewerVersionIsLeftAlone() throws {
        try withTemporaryDirectory { directory in
            let url = directory.appendingPathComponent("default.store")
            try autoreleasepool {
                let schema = Schema(versionedSchema: FutureSchema.self)
                let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url))
                let context = ModelContext(container)
                context.insert(FutureSchema.FutureNote(text: "meeting notes"))
                try context.save()
            }
            #expect(problem(openingStoreAt: url) == .newerVersion)
            let schema = Schema(versionedSchema: FutureSchema.self)
            let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url))
            let notes = try ModelContext(container).fetch(FetchDescriptor<FutureSchema.FutureNote>())
            #expect(notes.map(\.text) == ["meeting notes"])
        }
    }

    @Test
    func aStoreOfThisVersionIsNotNewer() throws {
        try withTemporaryDirectory { directory in
            let url = try makeStore(in: directory)
            #expect(!PersistentStoreProblem.isSavedByNewerVersion(storeAt: url))
            #expect(!PersistentStoreProblem.isSavedByNewerVersion(storeAt: directory.appendingPathComponent("missing.store")))
        }
    }

    @Test
    func detailsNameTheVersionsButNotTheAccount() {
        let home = NSHomeDirectory()
        let error = PersistentStoreError.openFailed(
            storeURL: URL(filePath: "\(home)/Library/default.store"), problem: .damaged,
            diagnosticDescription: "\(home)/Library/default.store is not a database"
        )
        #expect(!error.diagnosticReport.contains(home))
        #expect(error.diagnosticReport.contains("Database: ~/Library/default.store"))
        #expect(error.diagnosticReport.contains("macOS"))
    }

    // MARK: - Helpers

    private struct HiddenReason: Error {}

    private func problem(openingStoreAt url: URL) -> PersistentStoreProblem? {
        autoreleasepool {
            do {
                _ = try ModelContainerFactory.makePersistentModelContainer(at: url)
                return nil
            } catch {
                return (error as? PersistentStoreError)?.problem
            }
        }
    }

    private func makeStore(in directory: URL) throws -> URL {
        let url = directory.appendingPathComponent("default.store")
        try autoreleasepool { _ = try ModelContainerFactory.makePersistentModelContainer(at: url) }
        return url
    }

    private func withTemporaryDirectory(_ body: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("OpenASO-Problem-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(directory)
    }
}

private enum FutureSchema: VersionedSchema {
    static var versionIdentifier: Schema.Version {
        Schema.Version(OpenASOMigrationPlan.currentSchema.versionIdentifier.major + 2, 0, 0)
    }

    static var models: [any PersistentModel.Type] { [FutureNote.self] }

    @Model
    final class FutureNote {
        var text: String

        init(text: String) { self.text = text }
    }
}
