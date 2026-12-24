import Foundation

struct HeadlessRefreshRunRequest: Hashable, Sendable {
    let id: UUID
    let scheduledFor: Date
    let refreshRatingsAndReviews: Bool
    /// The only apps to refresh. Nil stands for all apps.
    let appStoreIDs: Set<Int64>?
    /// The only parts of these apps to refresh. The others are refreshed completely.
    let parts: [Int64: FailedAppRefresh.Parts]

    init(
        id: UUID = UUID(),
        scheduledFor: Date,
        refreshRatingsAndReviews: Bool,
        appStoreIDs: Set<Int64>? = nil,
        parts: [Int64: FailedAppRefresh.Parts] = [:]
    ) {
        self.id = id
        self.scheduledFor = scheduledFor
        self.refreshRatingsAndReviews = refreshRatingsAndReviews
        self.appStoreIDs = appStoreIDs
        self.parts = parts
    }
}

enum HeadlessRefreshRunDisposition: String, Hashable, Sendable {
    case noWork
    case success
    case partialFailure
    case failure
    case cancelled
    case skippedAlreadyRunning
    case rejectedRequestConflict
}

enum HeadlessRefreshAppDisposition: String, Hashable, Sendable {
    case success
    case partialFailure
    case failure
    case cancelled
}

struct HeadlessRefreshIssue: Hashable, Sendable {
    enum Kind: String, Hashable, Sendable {
        case planUnavailable
        case appRefreshFailed
        case researchRefreshFailed
        case requestIdentityConflict
    }

    let kind: Kind

    var title: String {
        switch kind {
        case .planUnavailable:
            "Refresh plan unavailable"
        case .appRefreshFailed:
            "App refresh failed"
        case .researchRefreshFailed:
            "Research refresh failed"
        case .requestIdentityConflict:
            "Refresh request rejected"
        }
    }

    var message: String {
        switch kind {
        case .planUnavailable:
            "The automatic refresh plan could not be prepared."
        case .appRefreshFailed:
            "One app could not complete its automatic refresh."
        case .researchRefreshFailed:
            "Some keywords of your research projects could not be checked."
        case .requestIdentityConflict:
            "A refresh request reused an existing run identifier with different settings."
        }
    }
}

struct HeadlessRefreshAppExecutionResult: Hashable, Sendable {
    let disposition: HeadlessRefreshAppDisposition
    let ratingsReviewsAttempted: Bool
    let ratingsReviewsFullySucceeded: Bool
    let issue: HeadlessRefreshIssue?
    var failedApp: FailedAppRefresh?

    init(
        disposition: HeadlessRefreshAppDisposition,
        ratingsReviewsAttempted: Bool = false,
        ratingsReviewsFullySucceeded: Bool = false,
        issue: HeadlessRefreshIssue? = nil
    ) {
        precondition(!ratingsReviewsFullySucceeded || ratingsReviewsAttempted)
        self.disposition = disposition
        self.ratingsReviewsAttempted = ratingsReviewsAttempted
        self.ratingsReviewsFullySucceeded = ratingsReviewsFullySucceeded
        self.issue = issue
    }

    static func succeeded(
        ratingsReviewsAttempted: Bool = false
    ) -> Self {
        Self(
            disposition: .success,
            ratingsReviewsAttempted: ratingsReviewsAttempted,
            ratingsReviewsFullySucceeded: ratingsReviewsAttempted
        )
    }
}

enum HeadlessRefreshAppStageDisposition: Hashable, Sendable {
    case success
    case partialFailure
    case failure
}

enum HeadlessRefreshAppResultAdapter {
    static func map(
        metadataStatus: AppMetadataRefreshStatus,
        detailResult: AppDetailRefreshResult?,
        request: AppDetailRefreshRequest
    ) -> HeadlessRefreshAppExecutionResult {
        let ratingsAttempted = request.refreshRatings
            && !(detailResult?.ratingOutcomes.isEmpty ?? true)
        let reviewsAttempted = request.refreshReviews
            && !(detailResult?.reviewOutcomes.isEmpty ?? true)
        let ratingsReviewsAttempted = ratingsAttempted || reviewsAttempted
        let ratingsReviewsFullySucceeded = ratingsReviewsAttempted
            && (!request.refreshRatings || (
                ratingsAttempted
                    && detailResult?.ratingOutcomes.allSatisfy { $0.error == nil } == true
            ))
            && (!request.refreshReviews || (
                reviewsAttempted
                    && detailResult?.reviewOutcomes.allSatisfy { $0.error == nil } == true
            ))

        if detailResult?.wasCancelled == true {
            return HeadlessRefreshAppExecutionResult(
                disposition: .cancelled,
                ratingsReviewsAttempted: ratingsReviewsAttempted,
                ratingsReviewsFullySucceeded: false
            )
        }

        let metadataDisposition = switch metadataStatus {
        case .succeeded:
            HeadlessRefreshAppStageDisposition.success
        case .partial:
            HeadlessRefreshAppStageDisposition.partialFailure
        case .failed:
            HeadlessRefreshAppStageDisposition.failure
        }
        let detailDisposition: HeadlessRefreshAppStageDisposition = detailResult.map {
            Self.detailDisposition(for: $0, request: request)
        } ?? .failure
        let disposition: HeadlessRefreshAppDisposition
        switch (metadataDisposition, detailDisposition) {
        case (.success, .success):
            disposition = .success
        case (.failure, .failure):
            disposition = .failure
        default:
            disposition = .partialFailure
        }

        return HeadlessRefreshAppExecutionResult(
            disposition: disposition,
            ratingsReviewsAttempted: ratingsReviewsAttempted,
            ratingsReviewsFullySucceeded: ratingsReviewsFullySucceeded,
            issue: disposition == .success ? nil : HeadlessRefreshIssue(kind: .appRefreshFailed)
        )
    }

    private static func detailDisposition(
        for result: AppDetailRefreshResult,
        request: AppDetailRefreshRequest
    ) -> HeadlessRefreshAppStageDisposition {
        let isMissingRequestedOutcome =
            (request.refreshRatings && result.ratingOutcomes.isEmpty)
            || (request.refreshReviews && result.reviewOutcomes.isEmpty)
        guard result.firstError != nil || isMissingRequestedOutcome else {
            return .success
        }
        let hasSuccessfulOutcome = result.keywordOutcomes.contains { $0.error == nil }
            || result.ratingOutcomes.contains { $0.error == nil }
            || result.reviewOutcomes.contains { $0.error == nil }
        return hasSuccessfulOutcome ? .partialFailure : .failure
    }
}

struct HeadlessRefreshAppAdapter: Sendable {
    typealias MetadataRefresher = @Sendable (
        _ request: AppMetadataRefreshRequest
    ) async throws -> AppMetadataRefreshResult
    typealias DetailRefresher = @Sendable (
        _ request: AppDetailRefreshRequest
    ) async throws -> AppDetailRefreshResult

    private let refreshMetadata: MetadataRefresher
    private let refreshDetail: DetailRefresher

    init(
        refreshMetadata: @escaping MetadataRefresher,
        refreshDetail: @escaping DetailRefresher
    ) {
        self.refreshMetadata = refreshMetadata
        self.refreshDetail = refreshDetail
    }

    func refresh(
        _ plan: HeadlessRefreshAppPlan
    ) async throws -> HeadlessRefreshAppExecutionResult {
        try Task.checkCancellation()
        let metadata: Result<AppMetadataRefreshResult, OpenASOError>?
        do {
            metadata = plan.refreshesInformation ? .success(try await refreshMetadata(plan.metadataRequest)) : nil
        } catch {
            if error is CancellationError || Task.isCancelled {
                throw CancellationError()
            }
            metadata = .failure(.map(error))
        }

        try Task.checkCancellation()
        let detail: Result<AppDetailRefreshResult, OpenASOError>
        do {
            let result = try await refreshDetail(plan.appDetailRequest)
            if result.wasCancelled {
                throw CancellationError()
            }
            detail = .success(result)
        } catch {
            if error is CancellationError || Task.isCancelled {
                throw CancellationError()
            }
            detail = .failure(.map(error))
        }
        try Task.checkCancellation()

        var result = HeadlessRefreshAppResultAdapter.map(
            metadataStatus: metadata.map { (try? $0.get().status) ?? .failed } ?? .succeeded,
            detailResult: try? detail.get(),
            request: plan.appDetailRequest
        )
        result.failedApp = FailedAppRefresh(
            app: plan.appDetailRequest.app,
            metadata: metadata,
            detail: detail
        )
        return result
    }
}

struct HeadlessRefreshRunSummary: Hashable, Sendable {
    let runID: UUID
    let activeRunID: UUID?
    let scheduledFor: Date
    let startedAt: Date
    let finishedAt: Date
    let disposition: HeadlessRefreshRunDisposition
    let plannedAppCount: Int
    let completedAppCount: Int
    let successfulAppCount: Int
    let partialFailureAppCount: Int
    let failedAppCount: Int
    let ratingsReviewsAttempted: Bool
    let ratingsReviewsFullySucceeded: Bool
    let issue: HeadlessRefreshIssue?
    var research = HeadlessRefreshResearchCounts()
    var failedApps: [FailedAppRefresh] = []

    var redactedLogMessage: String {
        let elapsedSeconds = finishedAt.timeIntervalSince(startedAt)
        let durationMilliseconds: Int
        if !elapsedSeconds.isFinite || elapsedSeconds <= 0 {
            durationMilliseconds = 0
        } else if elapsedSeconds >= TimeInterval(Int.max / 1_000) {
            durationMilliseconds = Int.max
        } else {
            durationMilliseconds = Int(elapsedSeconds * 1_000)
        }
        let unfinishedAppCount = max(0, plannedAppCount - completedAppCount)
        let issueKind = issue?.kind.rawValue ?? "none"
        let researchCounts = research.planned == 0
            ? ""
            : " researchPlanned=\(research.planned) researchCompleted=\(research.completed) researchFailure=\(research.failed)"
        return "Headless refresh completed runID=\(runID.uuidString) disposition=\(disposition.rawValue) durationMs=\(durationMilliseconds) planned=\(plannedAppCount) completed=\(completedAppCount) success=\(successfulAppCount) partialFailure=\(partialFailureAppCount) failure=\(failedAppCount) unfinished=\(unfinishedAppCount) ratingsReviewsAttempted=\(ratingsReviewsAttempted) ratingsReviewsFullySucceeded=\(ratingsReviewsFullySucceeded)\(researchCounts) issue=\(issueKind)"
    }
}

enum HeadlessRefreshRunPhase: String, Hashable, Sendable {
    case planning
    case refreshing
    case finishing
}

struct HeadlessRefreshActiveSnapshot: Hashable, Sendable {
    let runID: UUID
    let scheduledFor: Date
    let startedAt: Date
    let phase: HeadlessRefreshRunPhase
    let plannedAppCount: Int?
    let completedAppCount: Int
    let currentAppStoreID: Int64?
    var research = HeadlessRefreshResearchCounts()
}

struct HeadlessRefreshSnapshot: Hashable, Sendable {
    let activeRun: HeadlessRefreshActiveSnapshot?
    let recentRuns: [HeadlessRefreshRunSummary]

    static let empty = HeadlessRefreshSnapshot(activeRun: nil, recentRuns: [])
}

enum HeadlessRefreshEvent: Hashable, Sendable {
    case runStarted(runID: UUID, scheduledFor: Date, startedAt: Date)
    case planLoaded(runID: UUID, plannedAppCount: Int)
    case appStarted(
        runID: UUID,
        appStoreID: Int64,
        position: Int,
        total: Int
    )
    case appFinished(
        runID: UUID,
        appStoreID: Int64,
        position: Int,
        total: Int,
        disposition: HeadlessRefreshAppDisposition
    )
    case researchProgressed(runID: UUID, HeadlessRefreshResearchCounts)
    case runFinished(HeadlessRefreshRunSummary)
    case runSkipped(requestRunID: UUID, activeRunID: UUID, at: Date)
    case completedRunReused(
        requestRunID: UUID,
        priorDisposition: HeadlessRefreshRunDisposition,
        at: Date
    )
    case runRejected(requestRunID: UUID, at: Date)

    var redactedLogMessage: String? {
        switch self {
        case .runStarted(let runID, _, _):
            "Headless refresh started runID=\(runID.uuidString)"
        case .planLoaded, .appStarted, .appFinished, .researchProgressed:
            nil
        case .runFinished(let summary):
            summary.redactedLogMessage
        case .runSkipped(let requestRunID, let activeRunID, _):
            "Headless refresh skipped requestRunID=\(requestRunID.uuidString) activeRunID=\(activeRunID.uuidString)"
        case .completedRunReused(let requestRunID, let priorDisposition, _):
            "Headless refresh reused requestRunID=\(requestRunID.uuidString) priorDisposition=\(priorDisposition.rawValue)"
        case .runRejected(let requestRunID, _):
            "Headless refresh rejected requestRunID=\(requestRunID.uuidString)"
        }
    }
}

struct HeadlessRefreshObservation: Hashable, Sendable {
    let event: HeadlessRefreshEvent
    let snapshot: HeadlessRefreshSnapshot
}

struct HeadlessRefreshDependencies: Sendable {
    let loadPlan: @Sendable (
        _ request: HeadlessRefreshRunRequest
    ) async throws -> HeadlessRefreshPlan
    let refreshApp: @Sendable (
        _ plan: HeadlessRefreshAppPlan
    ) async throws -> HeadlessRefreshAppExecutionResult
    let refreshResearch: @Sendable (
        _ batch: HeadlessRefreshResearchBatch
    ) async throws -> HeadlessRefreshResearchResult
    let now: @Sendable () -> Date
    let recordObservation: @Sendable (
        _ observation: HeadlessRefreshObservation
    ) async -> Void

    init(
        loadPlan: @escaping @Sendable (
            _ request: HeadlessRefreshRunRequest
        ) async throws -> HeadlessRefreshPlan,
        refreshApp: @escaping @Sendable (
            _ plan: HeadlessRefreshAppPlan
        ) async throws -> HeadlessRefreshAppExecutionResult,
        refreshResearch: @escaping @Sendable (
            _ batch: HeadlessRefreshResearchBatch
        ) async throws -> HeadlessRefreshResearchResult = { batch in
            HeadlessRefreshResearchResult(completed: batch.keywords.count, failed: 0)
        },
        now: @escaping @Sendable () -> Date = { .now },
        recordEvent: @escaping @Sendable (
            _ event: HeadlessRefreshEvent
        ) async -> Void = { _ in }
    ) {
        self.init(
            loadPlan: loadPlan,
            refreshApp: refreshApp,
            refreshResearch: refreshResearch,
            now: now,
            recordObservation: { observation in
                await recordEvent(observation.event)
            }
        )
    }

    init(
        loadPlan: @escaping @Sendable (
            _ request: HeadlessRefreshRunRequest
        ) async throws -> HeadlessRefreshPlan,
        refreshApp: @escaping @Sendable (
            _ plan: HeadlessRefreshAppPlan
        ) async throws -> HeadlessRefreshAppExecutionResult,
        refreshResearch: @escaping @Sendable (
            _ batch: HeadlessRefreshResearchBatch
        ) async throws -> HeadlessRefreshResearchResult = { batch in
            HeadlessRefreshResearchResult(completed: batch.keywords.count, failed: 0)
        },
        now: @escaping @Sendable () -> Date = { .now },
        recordObservation: @escaping @Sendable (
            _ observation: HeadlessRefreshObservation
        ) async -> Void
    ) {
        self.loadPlan = loadPlan
        self.refreshApp = refreshApp
        self.refreshResearch = refreshResearch
        self.now = now
        self.recordObservation = recordObservation
    }
}

actor HeadlessRefreshService {
    private struct ActiveRun {
        let request: HeadlessRefreshRunRequest
        let startedAt: Date
        var phase: HeadlessRefreshRunPhase
        var plannedAppCount: Int?
        var appResults: [HeadlessRefreshAppExecutionResult]
        var currentAppStoreID: Int64?
        var research = HeadlessRefreshResearchCounts()

        var snapshot: HeadlessRefreshActiveSnapshot {
            HeadlessRefreshActiveSnapshot(
                runID: request.id,
                scheduledFor: request.scheduledFor,
                startedAt: startedAt,
                phase: phase,
                plannedAppCount: plannedAppCount,
                completedAppCount: appResults.count,
                currentAppStoreID: currentAppStoreID,
                research: research
            )
        }
    }

    private struct CompletedRun {
        let request: HeadlessRefreshRunRequest
        let summary: HeadlessRefreshRunSummary
    }

    private let dependencies: HeadlessRefreshDependencies
    private let recentRunLimit: Int
    private var activeRun: ActiveRun?
    private var recentRuns: [HeadlessRefreshRunSummary] = []
    private var completedRunsByID: [UUID: CompletedRun] = [:]

    init(
        recentRunLimit: Int = 10,
        dependencies: HeadlessRefreshDependencies
    ) {
        precondition(recentRunLimit > 0)
        self.recentRunLimit = recentRunLimit
        self.dependencies = dependencies
    }

    func snapshot() -> HeadlessRefreshSnapshot {
        HeadlessRefreshSnapshot(
            activeRun: activeRun?.snapshot,
            recentRuns: recentRuns
        )
    }

    func run(_ request: HeadlessRefreshRunRequest) async -> HeadlessRefreshRunSummary {
        if let completedRun = completedRunsByID[request.id] {
            guard completedRun.request == request else {
                return await rejectConflictingRequest(request)
            }
            await publish(.completedRunReused(
                requestRunID: request.id,
                priorDisposition: completedRun.summary.disposition,
                at: dependencies.now()
            ))
            return completedRun.summary
        }

        if let activeRun {
            guard activeRun.request.id != request.id || activeRun.request == request else {
                return await rejectConflictingRequest(request)
            }
            let now = dependencies.now()
            let summary = HeadlessRefreshRunSummary(
                runID: request.id,
                activeRunID: activeRun.request.id,
                scheduledFor: request.scheduledFor,
                startedAt: now,
                finishedAt: now,
                disposition: .skippedAlreadyRunning,
                plannedAppCount: 0,
                completedAppCount: 0,
                successfulAppCount: 0,
                partialFailureAppCount: 0,
                failedAppCount: 0,
                ratingsReviewsAttempted: false,
                ratingsReviewsFullySucceeded: false,
                issue: nil
            )
            await publish(.runSkipped(
                requestRunID: request.id,
                activeRunID: activeRun.request.id,
                at: now
            ))
            return summary
        }

        let startedAt = dependencies.now()
        activeRun = ActiveRun(
            request: request,
            startedAt: startedAt,
            phase: .planning,
            plannedAppCount: nil,
            appResults: [],
            currentAppStoreID: nil
        )
        await publish(.runStarted(
            runID: request.id,
            scheduledFor: request.scheduledFor,
            startedAt: startedAt
        ))

        do {
            try Task.checkCancellation()
            var plan = try await dependencies.loadPlan(request)
            if let appStoreIDs = request.appStoreIDs {
                plan = HeadlessRefreshPlan(
                    apps: plan.apps.filter { appStoreIDs.contains($0.appStoreID) }
                        .map { app in request.parts[app.appStoreID].map(app.only) ?? app }
                )
            }
            try Task.checkCancellation()
            updateActiveRun(id: request.id) { activeRun in
                activeRun.phase = .refreshing
                activeRun.plannedAppCount = plan.apps.count
                activeRun.research.planned = plan.researchKeywordCount
            }
            await publish(.planLoaded(
                runID: request.id,
                plannedAppCount: plan.apps.count
            ))
            try Task.checkCancellation()

            for (offset, appPlan) in plan.apps.enumerated() {
                try Task.checkCancellation()
                let position = offset + 1
                updateActiveRun(id: request.id) { activeRun in
                    activeRun.currentAppStoreID = appPlan.appStoreID
                }
                await publish(.appStarted(
                    runID: request.id,
                    appStoreID: appPlan.appStoreID,
                    position: position,
                    total: plan.apps.count
                ))
                do {
                    try Task.checkCancellation()
                } catch {
                    await publish(.appFinished(
                        runID: request.id,
                        appStoreID: appPlan.appStoreID,
                        position: position,
                        total: plan.apps.count,
                        disposition: .cancelled
                    ))
                    throw error
                }

                var result: HeadlessRefreshAppExecutionResult
                do {
                    result = try await dependencies.refreshApp(appPlan)
                } catch {
                    if Self.isCancellation(error) {
                        await publish(.appFinished(
                            runID: request.id,
                            appStoreID: appPlan.appStoreID,
                            position: position,
                            total: plan.apps.count,
                            disposition: .cancelled
                        ))
                        throw CancellationError()
                    }
                    result = HeadlessRefreshAppExecutionResult(
                        disposition: .failure,
                        issue: HeadlessRefreshIssue(kind: .appRefreshFailed)
                    )
                    result.failedApp = FailedAppRefresh(
                        appStoreID: appPlan.appStoreID,
                        name: appPlan.appDetailRequest.app.name,
                        error: .map(error)
                    )
                }

                if result.disposition == .cancelled {
                    await publish(.appFinished(
                        runID: request.id,
                        appStoreID: appPlan.appStoreID,
                        position: position,
                        total: plan.apps.count,
                        disposition: .cancelled
                    ))
                    throw CancellationError()
                }

                updateActiveRun(id: request.id) { activeRun in
                    activeRun.appResults.append(result)
                    activeRun.currentAppStoreID = nil
                }
                await publish(.appFinished(
                    runID: request.id,
                    appStoreID: appPlan.appStoreID,
                    position: position,
                    total: plan.apps.count,
                    disposition: result.disposition
                ))
                try Task.checkCancellation()
            }
            try await refreshResearch(plan.research, runID: request.id)

            let research = activeRun?.research ?? HeadlessRefreshResearchCounts()
            return await finish(
                request: request,
                startedAt: startedAt,
                plannedAppCount: plan.apps.count,
                disposition: Self.completedDisposition(
                    plannedAppCount: plan.apps.count,
                    results: activeRun?.appResults ?? [],
                    research: research
                ),
                issue: activeRun?.appResults.compactMap(\.issue).first
                    ?? (research.failed > 0 ? HeadlessRefreshIssue(kind: .researchRefreshFailed) : nil)
            )
        } catch {
            let cancelled = Self.isCancellation(error)
            return await finish(
                request: request,
                startedAt: startedAt,
                plannedAppCount: activeRun?.plannedAppCount ?? 0,
                disposition: cancelled ? .cancelled : .failure,
                issue: cancelled ? nil : HeadlessRefreshIssue(kind: .planUnavailable)
            )
        }
    }

    private func refreshResearch(_ batches: [HeadlessRefreshResearchBatch], runID: UUID) async throws {
        for batch in batches {
            try Task.checkCancellation()
            let result: HeadlessRefreshResearchResult
            do {
                result = try await dependencies.refreshResearch(batch)
            } catch {
                if Self.isCancellation(error) { throw CancellationError() }
                result = HeadlessRefreshResearchResult(
                    completed: batch.keywords.count,
                    failed: batch.keywords.count
                )
            }
            updateActiveRun(id: runID) { activeRun in
                activeRun.research.completed += result.completed
                activeRun.research.failed += result.failed
            }
            if let research = activeRun?.research {
                await publish(.researchProgressed(runID: runID, research))
            }
        }
        try Task.checkCancellation()
    }

    private func publish(_ event: HeadlessRefreshEvent) async {
        await dependencies.recordObservation(HeadlessRefreshObservation(
            event: event,
            snapshot: snapshot()
        ))
    }

    private func updateActiveRun(
        id: UUID,
        _ update: (inout ActiveRun) -> Void
    ) {
        guard var run = activeRun, run.request.id == id else { return }
        update(&run)
        activeRun = run
    }

    private func finish(
        request: HeadlessRefreshRunRequest,
        startedAt: Date,
        plannedAppCount: Int,
        disposition: HeadlessRefreshRunDisposition,
        issue: HeadlessRefreshIssue?
    ) async -> HeadlessRefreshRunSummary {
        let results = activeRun?.request.id == request.id
            ? activeRun?.appResults ?? []
            : []
        updateActiveRun(id: request.id) { activeRun in
            activeRun.phase = .finishing
            activeRun.currentAppStoreID = nil
        }
        // A throwing adapter result is treated as failing before ratings/reviews
        // began. Once that stage starts, adapters return an explicit result so
        // aggregate facts remain truthful even when another provider fails.
        let ratingsReviewsResults = request.refreshRatingsAndReviews
            ? results.filter(\.ratingsReviewsAttempted)
            : []
        let summary = HeadlessRefreshRunSummary(
            runID: request.id,
            activeRunID: nil,
            scheduledFor: request.scheduledFor,
            startedAt: startedAt,
            finishedAt: dependencies.now(),
            disposition: disposition,
            plannedAppCount: plannedAppCount,
            completedAppCount: results.count,
            successfulAppCount: results.count { $0.disposition == .success },
            partialFailureAppCount: results.count { $0.disposition == .partialFailure },
            failedAppCount: results.count { $0.disposition == .failure },
            ratingsReviewsAttempted: !ratingsReviewsResults.isEmpty,
            ratingsReviewsFullySucceeded: !ratingsReviewsResults.isEmpty
                && request.appStoreIDs == nil
                && ratingsReviewsResults.count == plannedAppCount
                && ratingsReviewsResults.allSatisfy(\.ratingsReviewsFullySucceeded),
            issue: issue,
            research: activeRun?.research ?? HeadlessRefreshResearchCounts(),
            failedApps: results.compactMap(\.failedApp)
        )
        recentRuns.insert(summary, at: 0)
        completedRunsByID[request.id] = CompletedRun(
            request: request,
            summary: summary
        )
        if recentRuns.count > recentRunLimit {
            recentRuns.removeLast(recentRuns.count - recentRunLimit)
        }
        if activeRun?.request.id == request.id {
            activeRun = nil
        }
        await publish(.runFinished(summary))
        return summary
    }

    private func rejectConflictingRequest(
        _ request: HeadlessRefreshRunRequest
    ) async -> HeadlessRefreshRunSummary {
        let now = dependencies.now()
        let summary = HeadlessRefreshRunSummary(
            runID: request.id,
            activeRunID: activeRun?.request.id,
            scheduledFor: request.scheduledFor,
            startedAt: now,
            finishedAt: now,
            disposition: .rejectedRequestConflict,
            plannedAppCount: 0,
            completedAppCount: 0,
            successfulAppCount: 0,
            partialFailureAppCount: 0,
            failedAppCount: 0,
            ratingsReviewsAttempted: false,
            ratingsReviewsFullySucceeded: false,
            issue: HeadlessRefreshIssue(kind: .requestIdentityConflict)
        )
        await publish(.runRejected(
            requestRunID: request.id,
            at: now
        ))
        return summary
    }

    private static func completedDisposition(
        plannedAppCount: Int,
        results: [HeadlessRefreshAppExecutionResult],
        research: HeadlessRefreshResearchCounts
    ) -> HeadlessRefreshRunDisposition {
        guard plannedAppCount > 0 || research.planned > 0 else { return .noWork }
        let failureCount = results.count { $0.disposition == .failure }
        let partialFailureCount = results.count { $0.disposition == .partialFailure }
        if failureCount == plannedAppCount, research.failed == research.planned {
            return .failure
        }
        if failureCount > 0 || partialFailureCount > 0 || research.failed > 0 {
            return .partialFailure
        }
        return .success
    }

    private static func isCancellation(_ error: Error) -> Bool {
        error is CancellationError
            || (error as? URLError)?.code == .cancelled
            || Task.isCancelled
    }
}
