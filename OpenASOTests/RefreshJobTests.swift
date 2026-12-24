import Foundation
import Testing
@testable import OpenASO

/// What the card in the sidebar says while a refresh runs and when it ends.
@MainActor
struct RefreshJobTests {
    private let store = AppRefreshProgressStore()

    @Test
    func oneAppIsNamedAndItsKeywordsAreCountedFirst() {
        let request = RefreshSample.request(keywords: 36, countries: ["us", "de", "fr", "jp"], ratings: true)
        let (job, id) = begin([request])
        #expect(job.title == "Refreshing Granola")
        #expect(store.currentJob?.detail(store.activeRefresh) == "0 of 36 keywords")

        store.updateStep(.keywords, status: .running, completed: 12, total: 36, failureCount: 0, refreshID: id)
        store.updateStep(.ratings, status: .running, completed: 3, total: 4, failureCount: 0, refreshID: id)
        #expect(job.detail(store.activeRefresh) == "12 of 36 keywords")

        store.updateStep(.keywords, status: .completed, completed: 36, total: 36, failureCount: 0, refreshID: id)
        #expect(job.detail(store.activeRefresh) == "Ratings, 3 of 4 countries")
    }

    @Test
    func severalAppsAreOneJob() {
        let requests = [
            RefreshSample.request(1, keywords: 5), RefreshSample.request(2, name: "Otter: Transcribe", keywords: 20),
            RefreshSample.request(3, name: "Fireflies", keywords: 5), RefreshSample.request(1, ratings: true)
        ]
        let job = RefreshJob(steps: requests.map(RefreshJob.Step.init))
        store.begin(job)
        store.update(job.id) { $0.currentStep = 1 }
        let id = RefreshJob.$currentID.withValue(job.id) { store.beginRefresh(requests[1]) }
        store.updateStep(.keywords, status: .running, completed: 5, total: 20, failureCount: 0, refreshID: id)

        #expect(store.currentJob?.title == "Refreshing 2 of 3 Apps")
        #expect(store.currentJob?.detail(store.activeRefresh) == "Otter: 5 of 20 keywords")

        // The ratings of all apps are looked up together.
        store.update(job.id) { $0.currentStep = 3 }
        #expect(store.currentJob?.title == "Refreshing 3 Apps")
    }

    @Test
    func theBarNeverGoesBack() {
        let (_, id) = begin([RefreshSample.request(keywords: 10)])
        store.updateStep(.keywords, status: .running, completed: 8, total: 10, failureCount: 0, refreshID: id)
        #expect(store.fraction == 0.8)
        store.updateStep(.ratings, status: .running, completed: 0, total: 10, failureCount: 0, refreshID: id)
        #expect(store.fraction == 0.8)
    }

    @Test
    func waitingWorkIsCountedInKeywordsAndApps() {
        let keywords = RefreshJob(steps: [.init(appStoreID: 1, appName: "Granola", keywordCount: 6)])
        let app = RefreshJob(steps: [.init(appStoreID: 2, appName: "Otter", keywordCount: 6, includesRatings: true)])
        let apps = RefreshJob(steps: [
            .init(appStoreID: 2, appName: "Otter", keywordCount: 6), .init(appStoreID: 3, appName: "Fireflies", keywordCount: 1)
        ])
        #expect(RefreshJob.waitingText([]) == nil)
        #expect(RefreshJob.waitingText([keywords]) == "6 keywords waiting")
        #expect(RefreshJob.waitingText([app]) == "1 app waiting")
        #expect(RefreshJob.waitingText([keywords, apps]) == "6 keywords and 2 apps waiting")
    }

    @Test
    func theDailyRefreshCountsItsApps() {
        let job = RefreshJob(.daily)
        store.begin(job)
        #expect(job.title == "Refreshing All Apps")

        store.showDaily(snapshot(completed: 2, planned: 10))
        #expect(store.currentJob?.title == "Refreshing 3 of 10 Apps")
        #expect(store.currentJob?.detail(nil) == "App Store information")
        #expect(store.fraction == 0.2)

        let summary = RefreshJobResult(stopped: store.currentJob!, updatedKeywordCount: 0)
        #expect(summary.text == "Stopped. 2 of 10 apps updated.")
        #expect(RefreshJobResult(stopped: job, updatedKeywordCount: 0).text == "Stopped.")
    }

    @Test
    func theResultSaysWhatWasUpdated() {
        let job = RefreshJob(steps: [.init(appStoreID: 1, appName: "Granola - AI Meeting Notes", keywordCount: 36)])
        #expect(RefreshJobResult(finished: job).title == "Granola")
        #expect(RefreshJobResult(finished: job).text == "36 keywords updated")
        #expect(RefreshJobResult(stopped: job, updatedKeywordCount: 12).text == "Stopped. 12 of 36 keywords updated.")
        #expect(RefreshJobResult(stopped: job, updatedKeywordCount: 36).text
            == "Stopped. 36 keywords updated, but not all ratings.")

        let ratings = RefreshJob(steps: [.init(appStoreID: 1, appName: "Granola", includesRatings: true)])
        #expect(RefreshJobResult(finished: ratings).text == "Ratings and reviews updated")
        let apps = RefreshJob(steps: [.init(appStoreID: 1, appName: "Granola"), .init(appStoreID: 2, appName: "Otter")])
        #expect(RefreshJobResult(finished: apps).title == "2 apps updated")
    }

    @Test
    func onlyTheRunningJobSaysThatItWasStopped() {
        let first = RefreshJob(steps: [.init(appStoreID: 1, appName: "Granola", keywordCount: 36)])
        let second = RefreshJob(steps: [.init(appStoreID: 1, appName: "Granola", keywordCount: 6)])
        store.begin(first)
        store.begin(second)
        let result = RefreshJobResult(stopped: first, updatedKeywordCount: 12)
        store.end(first.id, result: result)
        #expect(store.result == nil)
        #expect(store.hasJobs)
        store.end(second.id, result: RefreshJobResult(stopped: second, updatedKeywordCount: 0))
        #expect(store.result == result)
        #expect(!store.hasJobs)

        // New work takes its place.
        store.begin(RefreshJob())
        #expect(store.result == nil)
    }

    @Test
    func aResultGoesAfterItsTimeButNotUnderThePointer() async throws {
        let timer = ResultTimer(duration: .milliseconds(30))
        var isGone = false
        timer.start { isGone = true }
        timer.hold(true)
        try await Task.sleep(for: .milliseconds(120))
        #expect(!isGone)
        timer.hold(false)
        try await eventually { isGone }
    }

    private func begin(_ requests: [AppDetailRefreshRequest]) -> (RefreshJob, UUID) {
        let job = RefreshJob(steps: requests.map(RefreshJob.Step.init))
        store.begin(job)
        return (job, RefreshJob.$currentID.withValue(job.id) { store.beginRefresh(requests[0]) })
    }

    private func snapshot(completed: Int, planned: Int) -> HeadlessRefreshSnapshot {
        HeadlessRefreshSnapshot(activeRun: HeadlessRefreshActiveSnapshot(
            runID: UUID(), scheduledFor: .now, startedAt: .now, phase: .refreshing, plannedAppCount: planned,
            completedAppCount: completed, currentAppStoreID: 1
        ), recentRuns: [])
    }
}
