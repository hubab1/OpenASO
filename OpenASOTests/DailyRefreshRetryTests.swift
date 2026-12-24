import Foundation
import Testing
@testable import OpenASO

/// The background item tries again what the daily refresh could not update.
@MainActor
struct DailyRefreshRetryTests {
    private let defaults = RefreshSample.defaults()
    private let calendar = RefreshSample.calendar
    private let otter = RefreshSample.failedApp(1, "Otter", parts: .init(keywordIDs: ["a"]))

    @Test
    func failedAppsAreTriedAgainThreeTimesADayAndNoMore() throws {
        let settings = AppSettingsStore(defaults: defaults)
        #expect(claim(settings, hour: 5)?.retry == nil)
        settings.recordDailyRefresh(record(.partialFailure, failed: [otter]), retriedAppStoreIDs: nil)

        // A second process, or a window that opens right after it.
        #expect(claim(settings, hour: 5, minute: 20) == nil)
        for hour in 6...8 {
            let retry = try #require(claim(settings, hour: hour))
            #expect(retry.retry == .failedApps([otter]))
            #expect(retry.scheduledFor == RefreshSample.at(hour: 5))
            settings.recordDailyRefresh(
                record(.failure, planned: 1, failed: [otter], minutes: Double(hour - 5) * 60 + 5), retriedAppStoreIDs: [1]
            )
        }
        #expect(claim(settings, hour: 9) == nil)
        #expect(settings.lastBackgroundRefreshRun?.plannedAppCount == 10)
        // The next day starts anew.
        #expect(claim(settings, day: 25, hour: 5)?.retry == nil)
    }

    @Test
    func theDayIsDoneWhenTheAppsWork() {
        let settings = AppSettingsStore(defaults: defaults)
        _ = claim(settings, hour: 5)
        settings.recordDailyRefresh(record(.partialFailure, failed: [otter]), retriedAppStoreIDs: nil)
        _ = claim(settings, hour: 6)
        settings.recordDailyRefresh(record(.success, planned: 1, minutes: 65), retriedAppStoreIDs: [1])

        #expect(claim(settings, hour: 7) == nil)
        #expect(settings.lastBackgroundRefreshRun?.disposition == HeadlessRefreshRunDisposition.success.rawValue)
        #expect(settings.lastBackgroundRefreshRun?.plannedAppCount == 10)
    }

    @Test
    func aTryWithoutInternetDoesNotCount() {
        let settings = AppSettingsStore(defaults: defaults)
        let offline = RefreshSample.failedApp(1, "Otter", error: .offline)
        _ = claim(settings, hour: 5)
        settings.recordDailyRefresh(record(.failure, planned: 1, failed: [offline]), retriedAppStoreIDs: nil)
        for hour in 6...12 {
            #expect(claim(settings, hour: hour)?.retry == .failedApps([offline]))
            settings.recordDailyRefresh(
                record(.failure, planned: 1, failed: [offline], minutes: Double(hour - 5) * 60 + 5), retriedAppStoreIDs: [1]
            )
        }
    }

    @Test
    func aRefreshThatWasShutDownStartsAgainWithAllApps() {
        let settings = AppSettingsStore(defaults: defaults)
        settings.recordDailyRefresh(
            RefreshSample.record(.success, planned: 10, scheduledFor: RefreshSample.at(day: 23, hour: 5)), retriedAppStoreIDs: nil
        )
        _ = claim(settings, hour: 5)
        #expect(claim(settings, hour: 6)?.retry == .allApps)
    }

    @Test
    func aStoppedRefreshIsNotStartedAgain() {
        let settings = AppSettingsStore(defaults: defaults)
        _ = claim(settings, hour: 5)
        settings.recordDailyRefresh(record(.cancelled), retriedAppStoreIDs: nil)
        #expect(claim(settings, hour: 6) == nil)
    }

    @Test
    func aStoppedRetryKeepsTheFailedApps() {
        let settings = AppSettingsStore(defaults: defaults)
        settings.recordDailyRefresh(record(.partialFailure, failed: [otter]), retriedAppStoreIDs: nil)
        settings.recordDailyRefresh(record(.cancelled, planned: 1, minutes: 90), retriedAppStoreIDs: [1])
        #expect(settings.lastBackgroundRefreshRun?.failedApps == [otter])
        #expect(settings.lastBackgroundRefreshRun?.finishedAt == RefreshSample.at(hour: 6, minute: 30))
    }

    @Test
    func appsThatWereNotTriedAgainStayFailed() {
        let fireflies = RefreshSample.failedApp(2, "Fireflies")
        let result = record(.partialFailure, failed: [otter, fireflies])
            .updated(byRetry: record(.success, planned: 1), of: [1])
        #expect(result.failedApps == [fireflies])
        #expect(result.plannedAppCount == 10)
        #expect(result.disposition == HeadlessRefreshRunDisposition.partialFailure.rawValue)
    }

    @Test
    func anOpenAppLooksAgainWhenTheNextTryIsDue() {
        let settings = AppSettingsStore(defaults: defaults)
        let first = settings.evaluateAndClaimAutomaticRefresh(at: RefreshSample.at(hour: 5), calendar: calendar)
        #expect(first.nextCheckAt == RefreshSample.at(hour: 5, minute: 45))
        settings.recordDailyRefresh(record(.partialFailure, failed: [otter]), retriedAppStoreIDs: nil)
        let early = settings.evaluateAndClaimAutomaticRefresh(at: RefreshSample.at(hour: 5, minute: 20), calendar: calendar)
        #expect(early.nextCheckAt == RefreshSample.at(hour: 5, minute: 45))
        settings.recordDailyRefresh(record(.success), retriedAppStoreIDs: nil)
        let done = settings.evaluateAndClaimAutomaticRefresh(at: RefreshSample.at(hour: 6), calendar: calendar)
        #expect(done.nextCheckAt == RefreshSample.at(day: 25, hour: 5))
    }

    // MARK: - Parts

    @Test
    func anotherTryLoadsOnlyWhatFailed() {
        let request = RefreshSample.request(1, keywords: 3, countries: ["us", "de"], ratings: true)
        let plan = HeadlessRefreshAppPlan(
            appStoreID: 1, metadataRequest: AppMetadataRefreshRequest(appStoreID: 1), appDetailRequest: request
        )

        let keywords = plan.only(.init(keywordIDs: ["1-0", "deleted"]))
        #expect(keywords.appDetailRequest.trackIdentityKeys == ["1-0"])
        #expect(!keywords.appDetailRequest.refreshRatings && !keywords.appDetailRequest.refreshReviews)
        #expect(!keywords.refreshesInformation)

        let ratings = plan.only(.init(ratingsCountries: ["de"], includesRatings: true, includesInformation: true))
        #expect(ratings.appDetailRequest.trackIdentityKeys.isEmpty)
        #expect(ratings.appDetailRequest.storefrontSelection.codes == ["de"])
        #expect(ratings.refreshesInformation)
    }

    @Test
    func aRefreshRemovesOnlyThePartsThatItUpdated() throws {
        let failure = RefreshSample.failedApp(
            1, "Otter", parts: .init(keywordIDs: ["1-0", "1-1"], ratingsCountries: ["de"], includesRatings: true, includesInformation: true)
        )
        let keywords = RefreshSample.request(1, keywords: 2)
        let afterKeywords = try #require(failure.updated(by: RefreshSample.result(of: keywords, failedKeywords: 1), of: keywords))
        #expect(afterKeywords.parts == .init(
            keywordIDs: ["1-0"], ratingsCountries: ["de"], includesRatings: true, includesInformation: true
        ))

        let all = RefreshSample.request(1, keywords: 2, countries: ["de"], ratings: true)
        let afterAll = try #require(afterKeywords.updated(by: RefreshSample.result(of: all), of: all))
        #expect(afterAll.parts == .init(includesInformation: true))
        #expect(afterAll.updatedInformation() == nil)
    }

    private func claim(
        _ settings: AppSettingsStore, day: Int = 24, hour: Int, minute: Int = 0
    ) -> DailyRefreshScheduleClaim? {
        settings.evaluateAndClaimAutomaticRefresh(at: RefreshSample.at(day: day, hour: hour, minute: minute), calendar: calendar).claim
    }

    private func record(
        _ disposition: HeadlessRefreshRunDisposition, planned: Int = 10, failed: [FailedAppRefresh] = [], minutes: Double = 10
    ) -> BackgroundRefreshRunRecord {
        RefreshSample.record(disposition, planned: planned, failed: failed, scheduledFor: RefreshSample.at(hour: 5), minutes: minutes)
    }
}
