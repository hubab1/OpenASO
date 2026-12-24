import Foundation
import Testing
@testable import OpenASO

@MainActor
struct KeywordResearchProjectSettingsTests {
    @Test
    func aNewProjectIsNotRefreshedDaily() {
        let settings = KeywordResearchProjectSettings(defaults: makeDefaults())

        #expect(settings.dailyRefreshProjectIDs.isEmpty)
        #expect(settings.appName(for: UUID()) == "")
    }

    @Test
    func settingsOfAProjectAreThereInTheNextProcess() {
        let defaults = makeDefaults()
        let settings = KeywordResearchProjectSettings(defaults: defaults)
        let first = UUID()
        let second = UUID()

        settings.setRefreshesDaily(true, for: first)
        settings.setRefreshesDaily(true, for: second)
        settings.setAppName(" Granola ", for: first)
        settings.setAppName("Otter", for: second)

        let next = KeywordResearchProjectSettings(defaults: defaults)
        #expect(next.dailyRefreshProjectIDs == [first, second])
        #expect(next.appName(for: first) == "Granola")

        next.setRefreshesDaily(false, for: first)
        next.setAppName(" ", for: first)
        let last = KeywordResearchProjectSettings(defaults: defaults)
        #expect(last.dailyRefreshProjectIDs == [second])
        #expect(last.appName(for: first) == "")
        #expect(last.appName(for: second) == "Otter")
    }

    private func makeDefaults() -> UserDefaults {
        UserDefaults(suiteName: "openaso.project.settings.tests.\(UUID().uuidString)")!
    }
}
