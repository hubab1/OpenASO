import Foundation
import Testing
@testable import OpenASO

@MainActor
struct AnalyticsServiceTests {
    @Test
    func settingsStoreUsesConfiguredAnalyticsDefaultAndPersistsChanges() {
        let defaults = UserDefaults(suiteName: "analytics-settings-\(UUID().uuidString)")!
        let store = AppSettingsStore(defaults: defaults)

        #expect(store.isAnalyticsEnabled == AppSettingsStore.defaultIsAnalyticsEnabled)

        store.setAnalyticsEnabled(true)
        #expect(AppSettingsStore(defaults: defaults).isAnalyticsEnabled)

        store.setAnalyticsEnabled(false)
        #expect(!store.isAnalyticsEnabled)
        #expect(!AppSettingsStore(defaults: defaults).isAnalyticsEnabled)
    }

    @Test
    func settingsStorePersistsAndNormalizesMCPServerPort() {
        let defaults = UserDefaults(suiteName: "mcp-port-settings-\(UUID().uuidString)")!
        let store = AppSettingsStore(defaults: defaults)

        #expect(store.mcpServerPort == MCPServerPort.defaultValue)

        store.saveMCPServerPort(52_345)
        #expect(AppSettingsStore(defaults: defaults).mcpServerPort == 52_345)

        store.saveMCPServerPort(1)
        #expect(store.mcpServerPort == MCPServerPort.minimum)
        #expect(AppSettingsStore(defaults: defaults).mcpServerPort == MCPServerPort.minimum)

        store.saveMCPServerPort(70_000)
        #expect(store.mcpServerPort == MCPServerPort.maximum)
        #expect(AppSettingsStore(defaults: defaults).mcpServerPort == MCPServerPort.maximum)
    }

    @Test
    func disabledAnalyticsNoOpsAndUpdatesOptOut() {
        let defaults = UserDefaults(suiteName: "analytics-disabled-\(UUID().uuidString)")!
        let store = AppSettingsStore(defaults: defaults)
        let client = RecordingAnalyticsClient()
        let service = AnalyticsService(settingsStore: store, client: client, defaults: defaults)

        service.setAnalyticsEnabled(false)
        service.capture(.keywordDeleted(deleteCount: 3))

        #expect(client.optOutStates == [true])
        #expect(client.events.map(\.name) == [])
    }

    @Test
    func enabledAnalyticsCapturesEventsDirectly() {
        let defaults = UserDefaults(suiteName: "analytics-enabled-\(UUID().uuidString)")!
        let store = AppSettingsStore(defaults: defaults)
        store.setAnalyticsEnabled(true)
        let client = RecordingAnalyticsClient()
        let service = AnalyticsService(settingsStore: store, client: client, defaults: defaults)
        service.skipNoticeForExistingUser { true }

        service.capture(.keywordDeleted(deleteCount: 3))
        service.capture(AnalyticsEvent(name: "keyword_deleted", properties: ["keyword": "private"]))

        #expect(client.events.count == 2)
        #expect(client.events.first?.name == "keyword_deleted")
        #expect(client.events.first?.properties["delete_count_bucket"] as? String == "2-5")
        #expect(client.events.last?.properties["keyword"] as? String == "private")
    }

    @Test
    func enablingAnalyticsCapturesPreferenceChange() {
        let defaults = UserDefaults(suiteName: "analytics-preference-\(UUID().uuidString)")!
        let store = AppSettingsStore(defaults: defaults)
        let client = RecordingAnalyticsClient()
        let service = AnalyticsService(settingsStore: store, client: client, defaults: defaults)

        service.setAnalyticsEnabled(true)

        #expect(client.optOutStates == [false])
        #expect(client.events.first?.name == "analytics_preference_changed")
        #expect(client.events.first?.properties["enabled"] as? Bool == true)
    }
}

/// A new installation tells people about usage data before it sends any.
@MainActor
struct AnalyticsNoticeTests {
    private let defaults: UserDefaults
    private let client = RecordingAnalyticsClient()

    init() throws {
        defaults = try #require(UserDefaults(suiteName: "AnalyticsNoticeTests-\(UUID().uuidString)"))
    }

    @Test
    func aNewInstallationSendsNothingBeforeTheNoticeWasShown() {
        let service = startApp(hasApps: false)
        service.captureLaunch()
        service.capture(.settingsOpened(focusSection: "none"))
        #expect(names == [])

        service.noticeWasShown()
        #expect(names == ["app_launched"])

        service.capture(.trackedAppAdded(platform: .iphone, source: "search"))
        #expect(names == ["app_launched", "tracked_app_added"])
    }

    @Test
    func theNextStartOfANewInstallationSendsAtOnce() {
        startApp(hasApps: false).noticeWasShown()

        startApp(hasApps: true).captureLaunch()

        #expect(names == ["app_launched", "app_launched"])
    }

    @Test
    func nothingChangesForPeopleWhoAlreadyTrackApps() {
        let service = startApp(hasApps: true)

        service.capture(.workspaceViewed(.keywords))
        service.captureLaunch()

        #expect(names == ["workspace_viewed", "app_launched"])
    }

    @Test
    func appsThatAreAddedBeforeTheNoticeDoNotCount() {
        startApp(hasApps: false).captureLaunch()

        // An assistant added an app, so the first screen never came up.
        startApp(hasApps: true).captureLaunch()

        #expect(names == [])
    }

    @Test
    func anUnreadableDatabaseIsAskedAgainAtTheNextStart() {
        let service = AnalyticsService(
            settingsStore: AppSettingsStore(defaults: defaults), client: client, defaults: defaults)
        service.skipNoticeForExistingUser { throw OpenASOError.networkUnavailable }
        service.captureLaunch()
        #expect(names == [])

        startApp(hasApps: true).captureLaunch()

        #expect(names == ["app_launched"])
    }

    @Test
    func oneLaunchIsCountedHoweverOftenAWindowOpens() {
        let service = startApp(hasApps: false)
        service.noticeWasShown()
        service.captureLaunch()
        service.captureLaunch()
        service.noticeWasShown()

        #expect(names == ["app_launched"])
    }

    @Test
    func nothingIsSentWhileTheSwitchIsOff() {
        AppSettingsStore(defaults: defaults).setAnalyticsEnabled(false)
        let service = startApp(hasApps: true)
        service.captureLaunch()
        service.capture(.workspaceViewed(.keywords))
        #expect(names == [])

        // The launch is over. It is not sent later with a wrong time.
        service.setAnalyticsEnabled(true)
        service.captureLaunch()

        #expect(names == ["analytics_preference_changed"])
    }

    @Test
    func theSwitchCountsAsNotice() {
        let service = startApp(hasApps: false)
        service.setAnalyticsEnabled(false)
        #expect(names == [])

        service.setAnalyticsEnabled(true)
        service.capture(.workspaceViewed(.keywords))

        #expect(names == ["analytics_preference_changed", "workspace_viewed"])
    }

    @Test
    func aSwitchThatIsTurnedOffInAnotherProcessCounts() {
        let service = startApp(hasApps: true)

        AppSettingsStore(defaults: defaults).setAnalyticsEnabled(false)
        service.capture(.keywordRefreshStarted(trigger: "mcp", trackCount: 1))

        #expect(names == [])
    }

    private var names: [String] {
        client.events.map(\.name)
    }

    private func startApp(hasApps: Bool) -> AnalyticsService {
        let service = AnalyticsService(
            settingsStore: AppSettingsStore(defaults: defaults), client: client, defaults: defaults)
        service.skipNoticeForExistingUser { hasApps }
        return service
    }
}

@MainActor
private final class RecordingAnalyticsClient: AnalyticsClient {
    private(set) var events: [(name: String, properties: [String: Any])] = []
    private(set) var optOutStates: [Bool] = []

    func capture(name: String, properties: [String: Any]) {
        events.append((name, properties))
    }

    func setOptOut(_ isOptedOut: Bool) {
        optOutStates.append(isOptedOut)
    }
}
