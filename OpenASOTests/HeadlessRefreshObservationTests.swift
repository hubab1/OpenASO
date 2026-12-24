import Foundation
import Synchronization
import Testing
@testable import OpenASO

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct HeadlessRefreshObservationTests {
    @Test
    func streamsReplayCurrentSnapshotAndBroadcastUpdatesToEverySubscriber() async {
        let recorder = HeadlessRefreshObservationRecorder(log: { _ in })
        let runID = UUID(uuidString: "10000000-0000-0000-0000-000000000001")!
        let instant = Date(timeIntervalSince1970: 1_000)
        let initialSnapshot = HeadlessRefreshSnapshot(
            activeRun: makeActiveSnapshot(
                runID: runID,
                instant: instant,
                phase: .planning,
                plannedAppCount: nil,
                completedAppCount: 0
            ),
            recentRuns: []
        )
        await recorder.record(HeadlessRefreshObservation(
            event: .runStarted(
                runID: runID,
                scheduledFor: instant,
                startedAt: instant
            ),
            snapshot: initialSnapshot
        ))

        let firstStream = await recorder.updates()
        let secondStream = await recorder.updates()
        var firstIterator = firstStream.makeAsyncIterator()
        var secondIterator = secondStream.makeAsyncIterator()

        #expect(await recorder.subscriberCount() == 2)
        let firstReplay = await firstIterator.next()
        let secondReplay = await secondIterator.next()
        #expect(firstReplay == initialSnapshot)
        #expect(secondReplay == initialSnapshot)

        let refreshingSnapshot = HeadlessRefreshSnapshot(
            activeRun: makeActiveSnapshot(
                runID: runID,
                instant: instant,
                phase: .refreshing,
                plannedAppCount: 3,
                completedAppCount: 0,
                currentAppStoreID: 9_182_736_450
            ),
            recentRuns: []
        )
        await recorder.record(HeadlessRefreshObservation(
            event: .planLoaded(runID: runID, plannedAppCount: 3),
            snapshot: refreshingSnapshot
        ))

        let firstUpdate = await firstIterator.next()
        let secondUpdate = await secondIterator.next()
        #expect(firstUpdate == refreshingSnapshot)
        #expect(secondUpdate == refreshingSnapshot)
        #expect(await recorder.currentSnapshot() == refreshingSnapshot)
    }

    @Test
    func slowSubscriberReceivesTheLatestCoherentTerminalSnapshot() async {
        let recorder = HeadlessRefreshObservationRecorder(log: { _ in })
        let runID = UUID(uuidString: "10000000-0000-0000-0000-000000000002")!
        let instant = Date(timeIntervalSince1970: 2_000)
        let planningSnapshot = HeadlessRefreshSnapshot(
            activeRun: makeActiveSnapshot(
                runID: runID,
                instant: instant,
                phase: .planning,
                plannedAppCount: nil,
                completedAppCount: 0
            ),
            recentRuns: []
        )
        await recorder.record(HeadlessRefreshObservation(
            event: .runStarted(
                runID: runID,
                scheduledFor: instant,
                startedAt: instant
            ),
            snapshot: planningSnapshot
        ))

        let stream = await recorder.updates()
        var iterator = stream.makeAsyncIterator()
        let replayedSnapshot = await iterator.next()
        #expect(replayedSnapshot == planningSnapshot)

        let plannedSnapshot = HeadlessRefreshSnapshot(
            activeRun: makeActiveSnapshot(
                runID: runID,
                instant: instant,
                phase: .refreshing,
                plannedAppCount: 2,
                completedAppCount: 0
            ),
            recentRuns: []
        )
        await recorder.record(HeadlessRefreshObservation(
            event: .planLoaded(runID: runID, plannedAppCount: 2),
            snapshot: plannedSnapshot
        ))

        let appStartedSnapshot = HeadlessRefreshSnapshot(
            activeRun: makeActiveSnapshot(
                runID: runID,
                instant: instant,
                phase: .refreshing,
                plannedAppCount: 2,
                completedAppCount: 0,
                currentAppStoreID: 9_182_736_450
            ),
            recentRuns: []
        )
        await recorder.record(HeadlessRefreshObservation(
            event: .appStarted(
                runID: runID,
                appStoreID: 9_182_736_450,
                position: 1,
                total: 2
            ),
            snapshot: appStartedSnapshot
        ))

        let appFinishedSnapshot = HeadlessRefreshSnapshot(
            activeRun: makeActiveSnapshot(
                runID: runID,
                instant: instant,
                phase: .refreshing,
                plannedAppCount: 2,
                completedAppCount: 1
            ),
            recentRuns: []
        )
        await recorder.record(HeadlessRefreshObservation(
            event: .appFinished(
                runID: runID,
                appStoreID: 9_182_736_450,
                position: 1,
                total: 2,
                disposition: .success
            ),
            snapshot: appFinishedSnapshot
        ))

        let summary = makeSummary(
            runID: runID,
            instant: instant,
            disposition: .partialFailure,
            plannedAppCount: 2,
            completedAppCount: 2,
            successfulAppCount: 1,
            partialFailureAppCount: 1,
            failedAppCount: 0,
            issue: HeadlessRefreshIssue(kind: .appRefreshFailed)
        )
        let terminalSnapshot = HeadlessRefreshSnapshot(
            activeRun: nil,
            recentRuns: [summary]
        )
        await recorder.record(HeadlessRefreshObservation(
            event: .runFinished(summary),
            snapshot: terminalSnapshot
        ))

        let latestBufferedSnapshot = await iterator.next()
        #expect(latestBufferedSnapshot == terminalSnapshot)
        #expect(await recorder.currentSnapshot() == terminalSnapshot)
    }

    @Test
    func aggregateLogMessagesAreExactBoundedAndRedacted() async {
        let logRecorder = HeadlessObservationLogRecorder()
        let recorder = HeadlessRefreshObservationRecorder(log: logRecorder.record)
        let runID = UUID(uuidString: "10000000-0000-0000-0000-000000000004")!
        let activeRunID = UUID(uuidString: "10000000-0000-0000-0000-000000000005")!
        let instant = Date(timeIntervalSince1970: 4_000)
        let appStoreID: Int64 = 9_182_736_450
        let summary = makeSummary(
            runID: runID,
            instant: instant,
            duration: 2,
            disposition: .partialFailure,
            plannedAppCount: 7,
            completedAppCount: 5,
            successfulAppCount: 2,
            partialFailureAppCount: 1,
            failedAppCount: 2,
            ratingsReviewsAttempted: true,
            ratingsReviewsFullySucceeded: false,
            issue: HeadlessRefreshIssue(kind: .appRefreshFailed)
        )
        let expectedSummaryMessage = "Headless refresh completed runID=\(runID.uuidString) disposition=partialFailure durationMs=2000 planned=7 completed=5 success=2 partialFailure=1 failure=2 unfinished=2 ratingsReviewsAttempted=true ratingsReviewsFullySucceeded=false issue=appRefreshFailed"
        #expect(summary.redactedLogMessage == expectedSummaryMessage)

        let maximumDurationSummary = makeSummary(
            runID: runID,
            instant: instant,
            duration: .greatestFiniteMagnitude,
            disposition: .failure,
            plannedAppCount: 0,
            completedAppCount: 0,
            successfulAppCount: 0,
            partialFailureAppCount: 0,
            failedAppCount: 0,
            issue: nil
        )
        #expect(maximumDurationSummary.redactedLogMessage.contains("durationMs=\(Int.max)"))

        let negativeDurationSummary = makeSummary(
            runID: runID,
            instant: instant,
            duration: -1,
            disposition: .failure,
            plannedAppCount: 0,
            completedAppCount: 0,
            successfulAppCount: 0,
            partialFailureAppCount: 0,
            failedAppCount: 0,
            issue: nil
        )
        #expect(negativeDurationSummary.redactedLogMessage.contains("durationMs=0"))

        let started = HeadlessRefreshEvent.runStarted(
            runID: runID,
            scheduledFor: instant,
            startedAt: instant
        )
        let planLoaded = HeadlessRefreshEvent.planLoaded(
            runID: runID,
            plannedAppCount: 7
        )
        let appStarted = HeadlessRefreshEvent.appStarted(
            runID: runID,
            appStoreID: appStoreID,
            position: 1,
            total: 7
        )
        let appFinished = HeadlessRefreshEvent.appFinished(
            runID: runID,
            appStoreID: appStoreID,
            position: 1,
            total: 7,
            disposition: .failure
        )
        let finished = HeadlessRefreshEvent.runFinished(summary)
        let skipped = HeadlessRefreshEvent.runSkipped(
            requestRunID: runID,
            activeRunID: activeRunID,
            at: instant
        )
        let reused = HeadlessRefreshEvent.completedRunReused(
            requestRunID: runID,
            priorDisposition: .partialFailure,
            at: instant
        )
        let rejected = HeadlessRefreshEvent.runRejected(
            requestRunID: runID,
            at: instant
        )

        #expect(started.redactedLogMessage == "Headless refresh started runID=\(runID.uuidString)")
        #expect(planLoaded.redactedLogMessage == nil)
        #expect(appStarted.redactedLogMessage == nil)
        #expect(appFinished.redactedLogMessage == nil)
        #expect(finished.redactedLogMessage == expectedSummaryMessage)
        #expect(skipped.redactedLogMessage == "Headless refresh skipped requestRunID=\(runID.uuidString) activeRunID=\(activeRunID.uuidString)")
        #expect(reused.redactedLogMessage == "Headless refresh reused requestRunID=\(runID.uuidString) priorDisposition=partialFailure")
        #expect(rejected.redactedLogMessage == "Headless refresh rejected requestRunID=\(runID.uuidString)")

        let activeSnapshot = HeadlessRefreshSnapshot(
            activeRun: makeActiveSnapshot(
                runID: runID,
                instant: instant,
                phase: .refreshing,
                plannedAppCount: 7,
                completedAppCount: 0,
                currentAppStoreID: appStoreID
            ),
            recentRuns: []
        )
        let terminalSnapshot = HeadlessRefreshSnapshot(activeRun: nil, recentRuns: [summary])
        for observation in [
            HeadlessRefreshObservation(event: started, snapshot: activeSnapshot),
            HeadlessRefreshObservation(event: planLoaded, snapshot: activeSnapshot),
            HeadlessRefreshObservation(event: appStarted, snapshot: activeSnapshot),
            HeadlessRefreshObservation(event: appFinished, snapshot: activeSnapshot),
            HeadlessRefreshObservation(event: finished, snapshot: terminalSnapshot),
            HeadlessRefreshObservation(event: skipped, snapshot: terminalSnapshot),
            HeadlessRefreshObservation(event: reused, snapshot: terminalSnapshot),
            HeadlessRefreshObservation(event: rejected, snapshot: terminalSnapshot),
        ] {
            await recorder.record(observation)
        }

        let messages = logRecorder.values()
        #expect(messages == [
            started.redactedLogMessage,
            expectedSummaryMessage,
            skipped.redactedLogMessage,
            reused.redactedLogMessage,
            rejected.redactedLogMessage,
        ].compactMap { $0 })
        #expect(messages.allSatisfy { $0.utf8.count < 512 })
        #expect(messages.allSatisfy { !$0.contains("\n") && !$0.contains("\r") })

        let renderedMessages = messages.joined(separator: " ").lowercased()
        for sentinel in [
            String(appStoreID),
            "secret-app-name-sentinel",
            "com.example.secret-bundle-sentinel",
            "secret-keyword-sentinel",
            "secret-storefront-sentinel",
            "secret-session-sentinel",
            "secret-private-key-sentinel",
            "secret-raw-error-sentinel",
        ] {
            #expect(!renderedMessages.contains(sentinel.lowercased()))
        }
    }
}

private final class HeadlessObservationLogRecorder: Sendable {
    private let messages = Mutex<[String]>([])

    func record(_ message: String) {
        messages.withLock { $0.append(message) }
    }

    func values() -> [String] {
        messages.withLock { $0 }
    }
}

private func makeActiveSnapshot(
    runID: UUID,
    instant: Date,
    phase: HeadlessRefreshRunPhase,
    plannedAppCount: Int?,
    completedAppCount: Int,
    currentAppStoreID: Int64? = nil
) -> HeadlessRefreshActiveSnapshot {
    HeadlessRefreshActiveSnapshot(
        runID: runID,
        scheduledFor: instant,
        startedAt: instant,
        phase: phase,
        plannedAppCount: plannedAppCount,
        completedAppCount: completedAppCount,
        currentAppStoreID: currentAppStoreID
    )
}

private func makeSummary(
    runID: UUID,
    instant: Date,
    duration: TimeInterval = 1,
    disposition: HeadlessRefreshRunDisposition,
    plannedAppCount: Int,
    completedAppCount: Int,
    successfulAppCount: Int,
    partialFailureAppCount: Int,
    failedAppCount: Int,
    ratingsReviewsAttempted: Bool = false,
    ratingsReviewsFullySucceeded: Bool = false,
    issue: HeadlessRefreshIssue?
) -> HeadlessRefreshRunSummary {
    HeadlessRefreshRunSummary(
        runID: runID,
        activeRunID: nil,
        scheduledFor: instant,
        startedAt: instant,
        finishedAt: instant.addingTimeInterval(duration),
        disposition: disposition,
        plannedAppCount: plannedAppCount,
        completedAppCount: completedAppCount,
        successfulAppCount: successfulAppCount,
        partialFailureAppCount: partialFailureAppCount,
        failedAppCount: failedAppCount,
        ratingsReviewsAttempted: ratingsReviewsAttempted,
        ratingsReviewsFullySucceeded: ratingsReviewsFullySucceeded,
        issue: issue
    )
}
