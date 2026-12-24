import Foundation
import SwiftData

/// What the import of a file will do, worked out before anything is saved.
struct KeywordImportPlan: Sendable {
    /// What a person decides, or what the open app decides for them.
    struct Choices: Equatable, Sendable {
        /// Rows without an app ID belong to this app.
        let appStoreID: Int64
        /// The device of rows without one.
        var platform: AppPlatform
        /// The countries of a file without any.
        var countries: Set<String> = []
    }

    struct Keyword: Sendable {
        let candidate: AddKeywordsQueryResolver.Candidate
        let row: TrackedKeywordCSVRow
    }

    struct App: Identifiable, Sendable {
        let id: Int64
        let name: String
        let isTracked: Bool
        /// All keywords of the file, also those that are tracked already.
        fileprivate(set) var keywordCount = 0
        fileprivate(set) var newKeywords: [Keyword] = []
    }

    struct ChangedNotes: Equatable, Sendable {
        let keywordID: String
        let appStoreID: Int64
        let current: String
        let new: String
    }

    /// More would take the App Store days to check.
    static let keywordLimit = 50_000

    let choices: Choices
    /// The open app first, the others in the order of the file.
    private(set) var apps: [App] = []
    private(set) var countryCount = 0
    /// Rows with a keyword that an earlier row has already.
    private(set) var repeatedCount = 0
    private(set) var changedNotes: [ChangedNotes] = []

    var keywordCount: Int { apps.reduce(0) { $0 + $1.keywordCount } }
    var newKeywordCount: Int { apps.reduce(0) { $0 + $1.newKeywords.count } }
    var trackedCount: Int { keywordCount - newKeywordCount }

    init(_ file: KeywordFile, choices: Choices, in modelContext: ModelContext) throws {
        self.choices = choices
        guard file.rowCount(inCountries: choices.countries.count) <= Self.keywordLimit else {
            throw KeywordImportError.tooManyKeywords
        }

        var indexes: [Int64: Int] = [:]
        var trackedNotes: [Int64: [String: String]] = [:]
        var countries: Set<String> = []
        var seenKeys: Set<String> = []
        for (number, row) in file.rows(in: choices.countries.sorted()).enumerated() {
            if number.isMultiple(of: 500) { try Task.checkCancellation() }

            let appStoreID = Int64(row.appID) ?? choices.appStoreID
            let candidate = AddKeywordsQueryResolver.Candidate(
                term: row.keyword, storefront: row.storeDomain,
                platform: AppPlatform(rawValue: row.platform) ?? choices.platform, notes: row.note
            )
            let key = candidate.trackIdentityKey(appStoreID: appStoreID)
            guard seenKeys.insert(key).inserted else {
                repeatedCount += 1
                continue
            }
            countries.insert(row.storeDomain)

            if indexes[appStoreID] == nil {
                indexes[appStoreID] = apps.count
                let app = try Self.app(appStoreID, nameInFile: row.appName, in: modelContext)
                apps.append(app)
                if app.isTracked { trackedNotes[appStoreID] = try Self.notes(ofApp: appStoreID, in: modelContext) }
            }
            guard let index = indexes[appStoreID] else { continue }
            apps[index].keywordCount += 1
            if let notes = trackedNotes[appStoreID]?[key] {
                if !row.note.isEmpty, row.note != notes.trimmingCharacters(in: .whitespacesAndNewlines) {
                    changedNotes.append(ChangedNotes(
                        keywordID: key, appStoreID: appStoreID, current: notes, new: row.note
                    ))
                }
            } else {
                apps[index].newKeywords.append(Keyword(candidate: candidate, row: row))
            }
        }
        countryCount = countries.count
        if let openApp = apps.firstIndex(where: { $0.id == choices.appStoreID }) {
            apps.insert(apps.remove(at: openApp), at: 0)
        }
    }

    private static func app(_ appStoreID: Int64, nameInFile: String, in modelContext: ModelContext) throws -> App {
        var trackedApps = FetchDescriptor<TrackedApp>(predicate: #Predicate { $0.appStoreID == appStoreID })
        trackedApps.fetchLimit = 1
        if let app = try modelContext.fetch(trackedApps).first {
            return App(id: appStoreID, name: app.name, isTracked: true)
        }
        var knownApps = FetchDescriptor<StoreApp>(predicate: #Predicate { $0.appStoreID == appStoreID })
        knownApps.fetchLimit = 1
        let name = try modelContext.fetch(knownApps).first?.name ?? nameInFile
        return App(id: appStoreID, name: name.isEmpty ? "App ID \(appStoreID)" : name, isTracked: false)
    }

    /// The notes of the app's keywords by their IDs.
    private static func notes(ofApp appStoreID: Int64, in modelContext: ModelContext) throws -> [String: String] {
        var descriptor = FetchDescriptor<TrackedAppKeyword>(predicate: #Predicate { $0.appStoreID == appStoreID })
        descriptor.propertiesToFetch = [\.identityKey, \.notes]
        return Dictionary(try modelContext.fetch(descriptor).map { ($0.identityKey, $0.notes) }) { first, _ in first }
    }
}

enum KeywordImportError: LocalizedError, Equatable {
    case tooManyKeywords

    var errorDescription: String? {
        "You can import up to \(KeywordImportPlan.keywordLimit.formatted()) keywords at a time. "
            + "Choose fewer countries or a smaller file."
    }
}

// MARK: - Texts

extension KeywordImportPlan {
    /// "36 keywords for 2 apps in 4 countries".
    var title: String {
        let apps = apps.count > 1 ? " for \(DisplayText.count(apps.count, "app"))" : ""
        return "\(DisplayText.count(keywordCount, "keyword"))\(apps) in \(DisplayText.count(countryCount, "country", "countries"))"
    }

    /// What happens to the keywords that are not new.
    var details: [String] {
        var details: [String] = []
        switch trackedCount {
        case 0: break
        case keywordCount: details.append(keywordCount == 1 ? "It is already tracked." : "All of them are already tracked.")
        case 1: details.append("1 is already tracked.")
        case let count: details.append("\(count.formatted()) are already tracked.")
        }
        if repeatedCount > 0 {
            details.append(repeatedCount == 1
                ? "1 row repeats a keyword and is left out."
                : "\(repeatedCount.formatted()) rows repeat a keyword and are left out.")
        }
        return details
    }

    /// Named when the file isn't just for the open app.
    var namedApps: [App] {
        apps.map(\.id) == [choices.appStoreID] ? [] : apps
    }

    var changedNotesText: String? {
        switch changedNotes.count {
        case 0: nil
        case 1: "1 note in this file is different."
        case let count: "\(count.formatted()) notes in this file are different."
        }
    }

    /// What the button does, nil when there is nothing to do at all.
    var actionTitle: String? {
        if newKeywordCount > 0 {
            "Import \(newKeywordCount.formatted()) \(newKeywordCount == 1 ? "Keyword" : "Keywords")"
        } else if !changedNotes.isEmpty {
            "Update \(changedNotes.count.formatted()) \(changedNotes.count == 1 ? "Note" : "Notes")"
        } else {
            nil
        }
    }

    func changesSomething(updatesNotes: Bool) -> Bool {
        newKeywordCount > 0 || (updatesNotes && !changedNotes.isEmpty)
    }
}
