import Foundation
import Testing
@testable import OpenASO

struct DailyRefreshStatusTests {
    private static let calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        return calendar
    }()
    private static let locale = Locale(identifier: "en_GB")
    /// 24 December 2026, 09:00.
    private static let now = Date(timeIntervalSince1970: 1_798_102_800)

    // MARK: Next refresh

    @Test
    func theNextRefreshIsTomorrowAfterTodaysHasRun() {
        #expect(nextRefresh(hour: 5, claimedAt: at(day: 24, hour: 5))
            == "Next refresh: tomorrow at 05:00. If your Mac is asleep, it starts when the Mac wakes.")
    }

    @Test
    func theNextRefreshIsTodayWhileTodaysIsStillAhead() {
        #expect(nextRefresh(hour: 22, claimedAt: at(day: 23, hour: 22))
            == "Next refresh: today at 22:00. If your Mac is asleep, it starts when the Mac wakes.")
    }

    @Test
    func aMissedRefreshStartsAtTheNextFullHour() {
        #expect(nextRefresh(hour: 5, claimedAt: at(day: 23, hour: 5), now: at(day: 24, hour: 9, minute: 20))
            == "Next refresh: today at 10:00. If your Mac is asleep, it starts when the Mac wakes.")
    }

    @Test
    func withoutTheBackgroundItemOpenASOHasToBeOpen() {
        for status in [BackgroundRefreshAgentStatus.requiresApproval, .notRegistered, .notFound] {
            #expect(nextRefresh(hour: 5, claimedAt: at(day: 24, hour: 5), agentStatus: status)
                == "Next refresh: tomorrow at 05:00, or when you open OpenASO after that.")
        }
    }

    @Test
    func aRefreshThatIsDueStartsAtOnceWhileOpenASOIsOpen() {
        #expect(nextRefresh(hour: 5, claimedAt: at(day: 23, hour: 5), agentStatus: .requiresApproval)
            == "Next refresh: in a moment.")
    }

    @Test
    func nothingIsPromisedWhileTheRefreshIsOff() {
        #expect(nextRefresh(hour: 5, claimedAt: nil, isEnabled: false) == nil)
    }

    // MARK: Background item

    @Test
    func aWorkingBackgroundItemNeedsNoWords() {
        #expect(backgroundProblem(.enabled) == nil)
        #expect(backgroundProblem(nil) == nil)
        #expect(backgroundProblem(.notRegistered, isBeingSetUp: true) == nil)
    }

    @Test
    func aBlockedBackgroundItemSaysWhereToAllowIt() {
        let status = backgroundProblem(.requiresApproval)

        #expect(status?.kind == .needsYou)
        #expect(status?.detail?.contains("System Settings > General > Login Items & Extensions") == true)
    }

    @Test
    func aMissingBackgroundItemKeepsTheTechnicalTextBehindDetails() {
        let status = DailyRefreshStatus.backgroundProblem(
            agentStatus: .notFound,
            isBeingSetUp: false,
            error: ErrorText("macOS didn't accept the background item of OpenASO.", details: "SMAppServiceErrorDomain 22")
        )

        #expect(status?.title == "OpenASO refreshes only while it is open")
        #expect(status?.technicalDetails == "SMAppServiceErrorDomain 22")
        #expect(status?.detail?.contains("SMAppService") == false)
    }

    // MARK: Last refresh

    @Test
    func aRunningRefreshShowsItsProgress() {
        let refresh = LastRefresh(
            activeRun: activeRun(planned: 12, completed: 3), isRunningElsewhere: false,
            record: record(.success, planned: 12), lastClaimedAt: at(day: 24, hour: 5), now: Self.now
        )

        #expect(refresh.status == SettingsStatus(.busy, "Refreshing now", detail: "3 of 12 apps done"))
        #expect(refresh.progress == LastRefresh.Progress(completed: 3, total: 12))
        #expect(refresh.retry == nil)
    }

    @Test
    func aRefreshOfTheBackgroundItemIsAnnouncedWithoutProgress() {
        let refresh = LastRefresh(
            activeRun: nil, isRunningElsewhere: true, record: nil, lastClaimedAt: Self.now, now: Self.now
        )

        #expect(refresh.status.kind == .busy)
        #expect(refresh.progress == nil)
    }

    @Test
    func aCompleteRefreshIsReady() {
        let refresh = lastRefresh(record(.success, planned: 12))

        #expect(refresh.status == SettingsStatus(
            .ready, "Last refresh: all 12 apps updated", detail: "Today at 05:04"
        ))
        #expect(refresh.retry == nil)
        #expect(lastRefresh(record(.success, planned: 1)).status.title == "Last refresh: 1 app updated")
    }

    @Test
    func failedAppsAreNamedWithTheirReasonAndCanBeTriedAgain() {
        let refresh = lastRefresh(record(.partialFailure, planned: 12, failed: [
            FailedAppRefresh(appStoreID: 1, name: "Otter: Transcribe Voice Notes", error: .rateLimited),
            FailedAppRefresh(appStoreID: 2, name: "Fireflies", error: .rateLimited),
            FailedAppRefresh(appStoreID: 3, name: "Granola - AI Meeting Notes", error: .networkUnavailable)
        ]))

        #expect(refresh.status.kind == .needsYou)
        #expect(refresh.status.title == "Last refresh: 9 of 12 apps updated")
        #expect(refresh.status.detail == "Today at 05:04. Apple limited the requests for Otter and Fireflies.\n"
            + "OpenASO couldn't reach Apple for Granola.")
        #expect(refresh.retry == .apps([1, 2, 3]))
    }

    @Test
    func technicalTextStaysBehindDetails() {
        let refresh = lastRefresh(record(.partialFailure, planned: 2, failed: [
            FailedAppRefresh(appStoreID: 1, name: "Otter", error: .providerUnavailable("HTTP 503"))
        ]))

        #expect(refresh.status.detail?.contains("HTTP 503") == false)
        #expect(refresh.status.technicalDetails?.contains("HTTP 503") == true)
    }

    @Test
    func aRefreshWithoutAnyUpdatedAppHasFailed() {
        let refresh = lastRefresh(record(.failure, planned: 1, failed: [
            FailedAppRefresh(appStoreID: 1, name: "Otter", error: .networkUnavailable)
        ]))

        #expect(refresh.status.kind == .failed)
        #expect(refresh.status.title == "Last refresh: 0 of 1 app updated")
    }

    @Test
    func aRefreshThatCouldNotStartSaysSo() {
        let refresh = lastRefresh(BackgroundRefreshRunRecord(
            scheduledFor: at(day: 24, hour: 5), finishedAt: at(day: 24, hour: 5, minute: 4),
            disposition: .failure, issueMessage: "The automatic refresh plan could not be prepared."
        ))

        #expect(refresh.status.kind == .failed)
        #expect(refresh.status.title == "Last refresh failed")
        #expect(refresh.status.technicalDetails == "The automatic refresh plan could not be prepared.")
        #expect(refresh.retry == .allApps)
    }

    @Test
    func aStoppedRefreshCountsTheAppsThatWereDone() {
        let refresh = lastRefresh(record(.cancelled, planned: 12, completed: 5))

        #expect(refresh.status.title == "Last refresh: 5 of 12 apps updated")
        #expect(refresh.retry == .allApps)
    }

    @Test
    func aRefreshWithoutAResultWasInterrupted() {
        let refresh = LastRefresh(
            activeRun: nil, isRunningElsewhere: false, record: record(.success, planned: 12),
            lastClaimedAt: at(day: 24, hour: 6), now: Self.now, calendar: Self.calendar, locale: Self.locale
        )

        #expect(refresh.status.kind == .needsYou)
        #expect(refresh.status.title == "Last refresh: interrupted")
        #expect(refresh.status.detail?.contains("today at 06:00") == true)
        #expect(refresh.retry == .allApps)
    }

    @Test
    func beforeTheFirstRefreshThereIsNothingToWorryAbout() {
        let refresh = LastRefresh(activeRun: nil, isRunningElsewhere: false, record: nil, lastClaimedAt: nil)

        #expect(refresh.status == SettingsStatus(.off, "Last refresh: none yet"))
    }

    @Test
    func aResultOfAnOlderVersionStillShowsItsNumbers() throws {
        let json = """
            {"scheduledFor":819781200,"finishedAt":819781440,"disposition":"partialFailure","plannedAppCount":12,
            "completedAppCount":12,"successfulAppCount":10,"partialFailureAppCount":1,"failedAppCount":1}
            """
        let record = try JSONDecoder().decode(BackgroundRefreshRunRecord.self, from: Data(json.utf8))

        #expect(record.failedApps == nil)
        #expect(lastRefresh(record).status.title == "Last refresh: 11 of 12 apps updated")
        #expect(lastRefresh(record).retry == .allApps)
    }

    @Test
    func longListsOfAppsAreShortened() {
        #expect(LastRefresh.nameList(["A"]) == "A")
        #expect(LastRefresh.nameList(["A", "B"]) == "A and B")
        #expect(LastRefresh.nameList(["A", "B", "C"]) == "A, B and C")
        #expect(LastRefresh.nameList(["A", "B", "C", "D", "E"]) == "A, B, C and 2 more")
    }

    // MARK: Research keywords

    @Test
    func checkedResearchKeywordsAreMentionedAfterTheApps() {
        let refresh = lastRefresh(record(.success, planned: 12, research: .init(planned: 8, completed: 8)))

        #expect(refresh.status == SettingsStatus(
            .ready, "Last refresh: all 12 apps updated", detail: "Today at 05:04. 8 research keywords checked."
        ))
    }

    @Test
    func failedResearchKeywordsAreNotHiddenBehindUpdatedApps() {
        let refresh = lastRefresh(record(.partialFailure, planned: 12, research: .init(planned: 8, completed: 8, failed: 3)))

        #expect(refresh.status == SettingsStatus(
            .needsYou, "Last refresh: all 12 apps updated",
            detail: "Today at 05:04. 3 research keywords couldn't be checked. Try again in Keyword Research."
        ))
        #expect(refresh.retry == nil)
    }

    @Test
    func withoutAnyAppTheResearchKeywordsAreCounted() {
        let checked = lastRefresh(record(.success, planned: 0, research: .init(planned: 8, completed: 8)))
        #expect(checked.status == SettingsStatus(
            .ready, "Last refresh: all 8 research keywords checked", detail: "Today at 05:04"
        ))

        let failed = lastRefresh(record(.failure, planned: 0, research: .init(planned: 1, completed: 1, failed: 1)))
        #expect(failed.status.kind == .failed)
        #expect(failed.status.title == "Last refresh: 0 of 1 research keyword checked")

        let stopped = lastRefresh(record(.cancelled, planned: 0, research: .init(planned: 8, completed: 5, failed: 1)))
        #expect(stopped.status.title == "Last refresh: 4 of 8 research keywords checked")
    }

    @Test
    func aRunningRefreshCountsTheResearchKeywordsAfterTheApps() {
        var run = activeRun(planned: 2, completed: 1)
        run.research = .init(planned: 8, completed: 0)
        #expect(runningRefresh(run).progress == LastRefresh.Progress(completed: 1, total: 2))

        run = activeRun(planned: 2, completed: 2)
        run.research = .init(planned: 8, completed: 5)
        #expect(runningRefresh(run).status.detail == "5 of 8 research keywords done")
        #expect(runningRefresh(run).progress == LastRefresh.Progress(completed: 5, total: 8))
    }

    @Test
    func aRetryOfAppsKeepsTheResultOfTheResearchKeywords() {
        let failed = [FailedAppRefresh(appStoreID: 1, name: "Otter", error: .rateLimited)]
        let result = record(.partialFailure, planned: 12, failed: failed, research: .init(planned: 8, completed: 8, failed: 3))
            .updated(byRetry: record(.success, planned: 1))

        #expect(result.disposition == HeadlessRefreshRunDisposition.partialFailure.rawValue)
        #expect(result.research?.failed == 3)
        #expect(lastRefresh(result).status.kind == .needsYou)
    }

    // MARK: Try again

    @Test
    func aSuccessfulRetryCompletesTheResult() {
        let failed = [
            FailedAppRefresh(appStoreID: 1, name: "Otter", error: .rateLimited),
            FailedAppRefresh(appStoreID: 2, name: "Fireflies", error: .rateLimited)
        ]
        let result = record(.partialFailure, planned: 12, failed: failed)
            .updated(byRetry: record(.success, planned: 2, minute: 30))

        #expect(result.plannedAppCount == 12)
        #expect(result.failedApps == [])
        #expect(lastRefresh(result).status == SettingsStatus(
            .ready, "Last refresh: all 12 apps updated", detail: "Today at 05:30"
        ))
    }

    @Test
    func aRetryThatFailsAgainKeepsOnlyTheAppsThatStillFail() {
        let otter = FailedAppRefresh(appStoreID: 1, name: "Otter", error: .rateLimited)
        let fireflies = FailedAppRefresh(appStoreID: 2, name: "Fireflies", error: .rateLimited)
        let result = record(.partialFailure, planned: 12, failed: [otter, fireflies])
            .updated(byRetry: record(.partialFailure, planned: 2, failed: [otter]))

        #expect(lastRefresh(result).status.title == "Last refresh: 11 of 12 apps updated")
        #expect(lastRefresh(result).retry == .apps([1]))
    }

    @Test
    func anAppThatWasDeletedSinceThenNoLongerCounts() {
        let failed = [FailedAppRefresh(appStoreID: 1, name: "Otter", error: .rateLimited)]

        let others = record(.partialFailure, planned: 12, failed: failed).updated(byRetry: record(.noWork, planned: 0))
        #expect(lastRefresh(others).status.title == "Last refresh: all 11 apps updated")

        let none = record(.failure, planned: 1, failed: failed).updated(byRetry: record(.noWork, planned: 0))
        #expect(none.disposition == HeadlessRefreshRunDisposition.noWork.rawValue)
    }

    @Test
    func anUnfinishedRetrySpeaksForItself() {
        let failed = [FailedAppRefresh(appStoreID: 1, name: "Otter", error: .rateLimited)]
        let retry = record(.cancelled, planned: 1, completed: 0)

        #expect(record(.partialFailure, planned: 12, failed: failed).updated(byRetry: retry) == retry)
    }

    // MARK: Samples

    private func at(day: Int, hour: Int, minute: Int = 0) -> Date {
        Self.calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func nextRefresh(
        hour: Int,
        claimedAt: Date?,
        isEnabled: Bool = true,
        agentStatus: BackgroundRefreshAgentStatus? = .enabled,
        now: Date = now
    ) -> String? {
        DailyRefreshStatus.nextRefresh(
            configuration: DailyRefreshScheduleConfiguration(
                isAutomaticRefreshEnabled: isEnabled, refreshTimeMinutes: hour * 60
            ),
            lastClaimedAt: claimedAt,
            agentStatus: agentStatus,
            now: now,
            calendar: Self.calendar,
            locale: Self.locale
        )
    }

    private func backgroundProblem(
        _ status: BackgroundRefreshAgentStatus?, isBeingSetUp: Bool = false
    ) -> SettingsStatus? {
        DailyRefreshStatus.backgroundProblem(agentStatus: status, isBeingSetUp: isBeingSetUp, error: nil)
    }

    private func lastRefresh(_ record: BackgroundRefreshRunRecord) -> LastRefresh {
        LastRefresh(
            activeRun: nil, isRunningElsewhere: false, record: record, lastClaimedAt: at(day: 24, hour: 5),
            now: Self.now, calendar: Self.calendar, locale: Self.locale
        )
    }

    private func record(
        _ disposition: HeadlessRefreshRunDisposition,
        planned: Int,
        completed: Int? = nil,
        failed: [FailedAppRefresh] = [],
        research: HeadlessRefreshResearchCounts = .init(),
        minute: Int = 4
    ) -> BackgroundRefreshRunRecord {
        let completed = completed ?? planned
        return BackgroundRefreshRunRecord(summary: HeadlessRefreshRunSummary(
            runID: UUID(), activeRunID: nil, scheduledFor: at(day: 24, hour: 5), startedAt: at(day: 24, hour: 5),
            finishedAt: at(day: 24, hour: 5, minute: minute), disposition: disposition, plannedAppCount: planned,
            completedAppCount: completed, successfulAppCount: completed - failed.count,
            partialFailureAppCount: failed.count, failedAppCount: 0, ratingsReviewsAttempted: false,
            ratingsReviewsFullySucceeded: false, issue: nil, research: research, failedApps: failed
        ))
    }

    private func runningRefresh(_ run: HeadlessRefreshActiveSnapshot) -> LastRefresh {
        LastRefresh(activeRun: run, isRunningElsewhere: false, record: nil, lastClaimedAt: nil, now: Self.now)
    }

    private func activeRun(planned: Int?, completed: Int) -> HeadlessRefreshActiveSnapshot {
        HeadlessRefreshActiveSnapshot(
            runID: UUID(), scheduledFor: Self.now, startedAt: Self.now, phase: .refreshing,
            plannedAppCount: planned, completedAppCount: completed, currentAppStoreID: nil
        )
    }
}
