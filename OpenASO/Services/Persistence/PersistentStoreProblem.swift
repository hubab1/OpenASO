import CoreData
import Foundation
import SQLite3

/// Why the database does not open, in the way a person can do something about it.
enum PersistentStoreProblem: Equatable, Sendable {
    /// Another process has the database open, but the upgrade needs it alone.
    case inUse
    case newerVersion
    case diskFull
    case noPermission
    /// SQLite can't read the file.
    case damaged
    /// Anything else. The data may be fine, so nobody is told to replace it.
    case other

    var title: String {
        switch self {
        case .inUse: "OpenASO is still open somewhere else"
        case .newerVersion: "This data was saved by a newer version of OpenASO"
        case .diskFull: "There is no space left on your disk"
        case .noPermission: "OpenASO isn’t allowed to open its data"
        case .damaged: "OpenASO can’t read your data"
        case .other: "OpenASO couldn’t open your data"
        }
    }

    var advice: String {
        switch self {
        case .inUse:
            "Quit the AI assistants that use it, then try again.\nYour data is safe."
        case .newerVersion:
            "Install the latest version.\nYour data is safe."
        case .diskFull:
            "OpenASO needs free space to open your data. Delete files you don’t need, empty the Trash, then try again.\nYour data is safe."
        case .noPermission:
            "Show the data in Finder, choose File > Get Info and give yourself permission to read and write. Then try again.\nYour data is safe."
        case .damaged:
            "The file with your data is damaged. OpenASO left it as it is. If you have a backup, for example from Time Machine, quit OpenASO, copy the whole folder to a safe place, then put the backup in its place."
        case .other:
            "OpenASO didn’t delete anything. Try again or restart your Mac. If that doesn’t help, copy the details and get help."
        }
    }
}

// MARK: - Finding the problem

extension PersistentStoreProblem {
    /// SwiftData often hides the reason behind an error of its own. Then the
    /// file itself is looked at, without changing it.
    init(_ error: any Error, fileURL: URL?, freeBytes: Int? = nil) {
        if case StorageUpgradeError.storeInUse = error {
            // A file that can't be read looks like one that still needs the upgrade.
            self = fileURL.flatMap(Self.problemReading(fileAt:)) ?? .inUse
        } else if let fileURL, Self.isSavedByNewerVersion(storeAt: fileURL) {
            self = .newerVersion
        } else if let problem = Self.problem(in: error as NSError) {
            self = problem
        } else if let fileURL {
            self = Self.problem(ofFileAt: fileURL, freeBytes: freeBytes ?? Self.freeBytes(at: fileURL)) ?? .other
        } else {
            self = .other
        }
    }

    /// The upgrade must not start on such a store.
    static func isSavedByNewerVersion(storeAt url: URL) -> Bool {
        // Reading adds an empty log to a store that has none, see `entityVersionHashes(ofStoreAt:)`.
        guard FileManager.default.fileExists(atPath: url.path + "-wal"),
              let metadata = try? NSPersistentStoreCoordinator.metadataForPersistentStore(type: .sqlite, at: url),
              let versions = metadata[NSStoreModelVersionIdentifiersKey] as? [String] else { return false }
        let current = OpenASOMigrationPlan.currentSchema.versionIdentifier
        let currentVersion = "\(current.major).\(current.minor).\(current.patch)"
        return versions.contains { $0.compare(currentVersion, options: .numeric) == .orderedDescending }
    }

    private static func problem(in error: NSError) -> PersistentStoreProblem? {
        if error.domain == "NSSQLiteErrorDomain" { return problem(ofSQLiteCode: error.code) }
        // Core Data may attach the SQLite code directly to a Cocoa error.
        if let code = error.userInfo["NSSQLiteErrorDomain"] as? NSNumber, let problem = problem(ofSQLiteCode: code.intValue) {
            return problem
        }
        if error.domain == NSPOSIXErrorDomain {
            switch Int32(error.code) {
            case ENOSPC, EDQUOT: return .diskFull
            case EACCES, EPERM, EROFS: return .noPermission
            default: return nil
            }
        }
        if error.domain == NSCocoaErrorDomain {
            switch CocoaError.Code(rawValue: error.code) {
            case .fileWriteOutOfSpace: return .diskFull
            case .fileReadNoPermission, .fileWriteNoPermission, .fileWriteVolumeReadOnly: return .noPermission
            case .fileReadCorruptFile: return .damaged
            case .fileLocking: return .inUse
            default: break
            }
        }
        let causes = [error.userInfo[NSUnderlyingErrorKey] as? NSError].compactMap { $0 }
            + (error.userInfo[NSDetailedErrorsKey] as? [NSError] ?? [])
        return causes.lazy.compactMap(problem(in:)).first
    }

    private static func problem(ofSQLiteCode code: Int) -> PersistentStoreProblem? {
        // Extended SQLite errors keep the primary code in the low byte.
        switch Int32(code & 0xff) {
        case SQLITE_BUSY, SQLITE_LOCKED: .inUse
        case SQLITE_FULL: .diskFull
        case SQLITE_PERM, SQLITE_READONLY, SQLITE_AUTH: .noPermission
        case SQLITE_CORRUPT, SQLITE_NOTADB: .damaged
        default: nil
        }
    }

    private static func problem(ofFileAt url: URL, freeBytes: Int?) -> PersistentStoreProblem? {
        if let problem = problemReading(fileAt: url) { return problem }
        if let freeBytes, freeBytes < 20 * 1_024 * 1_024 { return .diskFull }
        return isDamaged(storeAt: url) ? .damaged : nil
    }

    private static func problemReading(fileAt url: URL) -> PersistentStoreProblem? {
        let files = FileManager.default
        let folder = url.deletingLastPathComponent().path
        for path in [folder, url.path, url.path + "-wal", url.path + "-shm"] where files.fileExists(atPath: path) {
            guard files.isReadableFile(atPath: path), files.isWritableFile(atPath: path) else { return .noPermission }
        }
        // SQLite would write into the files next to something that is no database.
        let start = "SQLite format 3\0"
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        guard let bytes = try? file.read(upToCount: start.utf8.count) else { return nil }
        return bytes == Data(start.utf8) ? nil : .damaged
    }

    /// The space that is free right now, without what macOS could clear later.
    private static func freeBytes(at url: URL) -> Int? {
        let folder = url.deletingLastPathComponent()
        return try? folder.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity
    }

    private static func isDamaged(storeAt url: URL) -> Bool {
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        guard sqlite3_open_v2(url.path, &database, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return false }
        // A big database takes long to check. What is not found within a few seconds counts as unknown.
        var deadline = Date.now.addingTimeInterval(5)
        return withUnsafeMutablePointer(to: &deadline) { deadline in
            sqlite3_progress_handler(database, 100_000, { deadline in
                deadline!.assumingMemoryBound(to: Date.self).pointee < .now ? 1 : 0
            }, deadline)
            defer { sqlite3_progress_handler(database, 0, nil, nil) }

            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            var code = sqlite3_prepare_v2(database, "PRAGMA quick_check(1)", -1, &statement, nil)
            if code == SQLITE_OK { code = sqlite3_step(statement) }
            guard code == SQLITE_ROW else { return problem(ofSQLiteCode: Int(code)) == .damaged }
            return sqlite3_column_text(statement, 0).map { String(cString: $0) } != "ok"
        }
    }
}
