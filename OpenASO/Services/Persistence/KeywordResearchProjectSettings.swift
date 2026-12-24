import Foundation
import Observation

/// What people set for a research project beside its keywords. It is kept in
/// the defaults that the app and its background process share. The settings of
/// a deleted project stay, because undo brings back the same project.
@MainActor
@Observable
final class KeywordResearchProjectSettings {
    /// Projects whose keywords the daily refresh checks, too.
    private(set) var dailyRefreshProjectIDs: Set<UUID>
    private var appNames: [UUID: String]

    @ObservationIgnored private let defaults: UserDefaults

    private enum Key {
        static let dailyRefreshProjectIDs = "dailyRefresh.researchProjectIDs"
        static let appNames = "keywordResearch.appNames"
    }

    init(defaults: UserDefaults = .openASOShared) {
        self.defaults = defaults
        let projectIDs = defaults.stringArray(forKey: Key.dailyRefreshProjectIDs) ?? []
        dailyRefreshProjectIDs = Set(projectIDs.compactMap { UUID(uuidString: $0) })
        let names = defaults.dictionary(forKey: Key.appNames) as? [String: String] ?? [:]
        appNames = names.reduce(into: [:]) { appNames, entry in
            if let projectID = UUID(uuidString: entry.key) {
                appNames[projectID] = entry.value
            }
        }
    }

    func setRefreshesDaily(_ refreshesDaily: Bool, for projectID: UUID) {
        dailyRefreshProjectIDs[contains: projectID] = refreshesDaily
        defaults.set(dailyRefreshProjectIDs.map(\.uuidString).sorted(), forKey: Key.dailyRefreshProjectIDs)
    }

    /// The name of the app that the project belongs to, as typed in the project form.
    func appName(for projectID: UUID) -> String {
        appNames[projectID] ?? ""
    }

    func setAppName(_ name: String, for projectID: UUID) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        appNames[projectID] = name.isEmpty ? nil : name
        let names = appNames.map { ($0.key.uuidString, $0.value) }
        defaults.set(Dictionary(uniqueKeysWithValues: names), forKey: Key.appNames)
    }
}
