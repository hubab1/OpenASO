import AppKit
import Foundation
import Testing
@testable import OpenASO

struct FirstStepsTests {
    @Test
    func startsWithTheApp() {
        #expect(states(.start) == [.active, .later, .later])
    }

    @Test
    func anAppWithoutKeywordsNeedsKeywords() {
        #expect(states(FirstSteps(keywordCount: 0, checkedKeywordCount: 0)) == [.done, .active, .later])
    }

    @Test
    func newKeywordsNeedRanks() {
        #expect(states(FirstSteps(keywordCount: 36, checkedKeywordCount: 0)) == [.done, .done, .active])
    }

    @Test
    func theFirstCheckedKeywordFinishesTheSteps() {
        let steps = FirstSteps(keywordCount: 36, checkedKeywordCount: 1)

        #expect(steps.active == nil)
        #expect(states(steps) == [.done, .done, .done])
    }

    private func states(_ steps: FirstSteps) -> [FirstSteps.State] {
        FirstSteps.Step.allCases.map(steps.state(of:))
    }
}

struct FirstStartNotesTests {
    @Test
    func tellsTheTimeOfTheDailyCheckAndAboutUsageData() {
        let notes = FirstStartNotes(
            checkMinutes: 5 * 60, sendsUsageData: true, locale: Locale(identifier: "en_US@hours=h23"))

        #expect(notes.dailyCheck == "OpenASO checks your ranks once a day, after 05:00.")
        #expect(notes.usageData == "It sends anonymous usage data. You can turn this off in")
    }

    @Test
    func theTimeFollowsTheFormatOfTheMac() {
        let notes = FirstStartNotes(
            checkMinutes: 17 * 60 + 30, sendsUsageData: true, locale: Locale(identifier: "en_US"))

        // Some versions of macOS put a narrow space before AM and PM.
        #expect(notes.dailyCheck?.replacing("\u{202F}", with: " ").hasSuffix("after 5:30 PM.") == true)
    }

    @Test
    func saysNothingAboutWhatIsSwitchedOff() {
        let notes = FirstStartNotes(checkMinutes: nil, sendsUsageData: false)

        #expect(notes.dailyCheck == nil)
        #expect(notes.usageData == nil)
    }

    @Test
    func namesOpenASOWhenTheLineBeforeIsMissing() {
        let notes = FirstStartNotes(checkMinutes: nil, sendsUsageData: true)

        #expect(notes.usageData?.hasPrefix("OpenASO sends anonymous usage data.") == true)
    }
}

@MainActor
struct SeenObserverTests {
    @Test
    func onlyAWindowThatCanBeSeenCounts() async throws {
        let window = CoverableWindow()
        var timesSeen = 0
        window.contentView = SeenObserverView(duration: .milliseconds(20)) { timesSeen += 1 }

        try await Task.sleep(for: .milliseconds(100))
        #expect(timesSeen == 0)

        window.isCovered = false
        try await eventually { timesSeen == 1 }
    }

    @Test
    func aWindowThatIsCoveredTooSoonDoesNotCount() async throws {
        let window = CoverableWindow()
        var timesSeen = 0
        window.contentView = SeenObserverView(duration: .milliseconds(60)) { timesSeen += 1 }

        window.isCovered = false
        window.isCovered = true

        try await Task.sleep(for: .milliseconds(180))
        #expect(timesSeen == 0)
    }

    /// Stays off the screen and only says whether it could be seen.
    private final class CoverableWindow: NSWindow {
        var isCovered = true {
            didSet {
                NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: self)
            }
        }

        override var occlusionState: NSWindow.OcclusionState {
            isCovered ? [] : .visible
        }

        init() {
            super.init(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
            isReleasedWhenClosed = false
        }
    }
}

@MainActor
struct AppCountTests {
    @Test
    func theAppCountIsUnknownUntilTheAppsWereRead() throws {
        let defaults = try #require(UserDefaults(suiteName: "AppCountTests-\(UUID().uuidString)"))
        let app = TrackedApp(appStoreID: 1, bundleID: nil, name: "Granola", sellerName: nil, defaultPlatform: .iphone)
        let navigation = MainNavigation(defaults: defaults)
        #expect(navigation.appCount == nil)

        navigation.update(apps: [app])
        #expect(navigation.appCount == 1)

        navigation.update(apps: [])
        #expect(navigation.appCount == 0)
        #expect(navigation.selectedApp == nil)

        // What happens when the app could not be deleted.
        navigation.update(apps: [app])
        #expect(navigation.appCount == 1)
        #expect(navigation.selectedApp === app)
    }
}
