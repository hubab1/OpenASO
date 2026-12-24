import Foundation
import SwiftData
import Synchronization

struct AppDetailRefreshAppSnapshot: Sendable {
    let appStoreID: Int64
    let bundleID: String?
    let name: String
    let subtitle: String?
    let sellerName: String?
    let defaultPlatform: AppPlatform
}

extension AppDetailRefreshAppSnapshot {
    init(_ trackedApp: TrackedApp) {
        self.init(
            appStoreID: trackedApp.appStoreID,
            bundleID: trackedApp.bundleID,
            name: trackedApp.name,
            subtitle: trackedApp.subtitle,
            sellerName: trackedApp.sellerName,
            defaultPlatform: trackedApp.defaultPlatform
        )
    }
}

enum AppDetailRefreshWorkspace: Sendable, Equatable {
    case keywords
    case ratings
}

enum AppDetailRefreshStorefrontSelection: Sendable {
    case all(codes: [String])
    case storefront(code: String)

    var codes: [String] {
        switch self {
        case .all(let codes):
            return codes
        case .storefront(let code):
            return [code]
        }
    }
}

struct AppDetailRefreshRequest: Sendable {
    let app: AppDetailRefreshAppSnapshot
    let workspace: AppDetailRefreshWorkspace
    /// The countries whose ratings and reviews are checked in any case.
    let storefrontSelection: AppDetailRefreshStorefrontSelection
    let trackIdentityKeys: [String]
    let trigger: String
    let refreshKeywords: Bool
    let refreshMetrics: Bool
    let refreshRatings: Bool
    let refreshReviews: Bool
    let recordsRatingsReviewsRefresh: Bool
    let popularityContextAppStoreID: Int64?
    let appleAdsWebSession: AppleAdsWebSession?
    let appStoreConnectCredentials: AppStoreConnectCredentials
    /// What it shares with the refreshes of other apps, or the countries it
    /// checks besides the chosen ones. Nil for one app in the chosen countries.
    let run: AppDetailRefreshRun?

    init(
        app: AppDetailRefreshAppSnapshot,
        workspace: AppDetailRefreshWorkspace,
        storefrontSelection: AppDetailRefreshStorefrontSelection,
        trackIdentityKeys: [String],
        trigger: String,
        refreshKeywords: Bool = true,
        refreshMetrics: Bool = true,
        refreshRatings: Bool = true,
        refreshReviews: Bool = true,
        recordsRatingsReviewsRefresh: Bool = true,
        popularityContextAppStoreID: Int64?,
        appleAdsWebSession: AppleAdsWebSession?,
        appStoreConnectCredentials: AppStoreConnectCredentials,
        run: AppDetailRefreshRun? = nil
    ) {
        self.app = app
        self.workspace = workspace
        self.storefrontSelection = storefrontSelection
        self.trackIdentityKeys = trackIdentityKeys
        self.trigger = trigger
        self.refreshKeywords = refreshKeywords
        self.refreshMetrics = refreshMetrics
        self.refreshRatings = refreshRatings
        self.refreshReviews = refreshReviews
        self.recordsRatingsReviewsRefresh = recordsRatingsReviewsRefresh
        self.popularityContextAppStoreID = popularityContextAppStoreID
        self.appleAdsWebSession = appleAdsWebSession
        self.appStoreConnectCredentials = appStoreConnectCredentials
        self.run = run
    }

    var priority: AppDetailRefreshPriority {
        if !refreshRatings, !refreshReviews { return .keywords }
        return run?.takesLong == true ? .manyCountries : .fewCountries
    }
}

struct KeywordBackgroundRefreshOutcome: Sendable {
    let trackIdentityKey: String
    let error: OpenASOError?
}

private struct KeywordRefreshResult: Sendable {
    let outcomes: [KeywordBackgroundRefreshOutcome]
    let metricsError: OpenASOError?
}

private struct RankingPersistenceBatchOutcome: Sendable {
    let outcomes: [KeywordBackgroundRefreshOutcome]
    let statsRebuildRequests: Set<RankingStatsRebuildRequest>
    let metadataEnrichmentPageResults: [RankingRefreshPageResult]
    let catalogEvidenceFingerprints: Set<RankingCatalogEvidenceFingerprint>

    var failureCount: Int {
        outcomes.filter { $0.error != nil }.count
    }
}

struct AppDetailRefreshResult: Sendable {
    let keywordOutcomes: [KeywordBackgroundRefreshOutcome]
    let ratingOutcomes: [AppStorefrontRatingRefreshOutcome]
    let reviewOutcomes: [AppStorefrontReviewRefreshOutcome]
    let firstError: OpenASOError?
    let wasCancelled: Bool

    init(
        keywordOutcomes: [KeywordBackgroundRefreshOutcome],
        ratingOutcomes: [AppStorefrontRatingRefreshOutcome],
        reviewOutcomes: [AppStorefrontReviewRefreshOutcome],
        firstError: OpenASOError?,
        wasCancelled: Bool = false
    ) {
        self.keywordOutcomes = keywordOutcomes
        self.ratingOutcomes = ratingOutcomes
        self.reviewOutcomes = reviewOutcomes
        self.firstError = firstError
        self.wasCancelled = wasCancelled
    }

    static let cancelled = AppDetailRefreshResult(
        keywordOutcomes: [],
        ratingOutcomes: [],
        reviewOutcomes: [],
        firstError: nil,
        wasCancelled: true
    )
}

/// The refresh that runs in the current task.
private final class AppDetailRefreshContext: Sendable {
    @TaskLocal static var current: AppDetailRefreshContext?

    let job: AppDetailRefreshQueue.Job
    let progress: AppDetailRefreshProgress?
    let isCheckingKeywords = Atomic(false)

    init(job: AppDetailRefreshQueue.Job, progress: AppDetailRefreshProgress?) {
        self.job = job
        self.progress = progress
    }
}

final class AppDetailRefreshService: Sendable {
    private static let rankingFetchConcurrency = 4
    // Keep persistence bursts aligned with the number of concurrent fetches.
    // A ten-page transaction can contain 2,000 ranking rows (plus legacy
    // snapshot rows), retaining a large SwiftData graph and delaying visible
    // progress even though the HTTP work has already completed.
    private static let rankingPersistenceBatchSize = 4

    private let refreshQueue = AppDetailRefreshQueue()
    private let backgroundModelStore: BackgroundModelStore
    private let refreshCoordinator: RankingRefreshCoordinator
    private let keywordMetricsService: KeywordMetricsService
    private let appStorefrontRatingService: AppStorefrontRatingService
    private let appStorefrontReviewService: AppStorefrontReviewService
    private let appStoreConnectReviewService: AppStoreConnectReviewService
    private let progressStore: AppRefreshProgressStore?
    private let refreshMetricsRecorder: RefreshMetricsRecorder?
    private let ratingsReviewsRefreshRecorder: (@Sendable (Date) async -> Void)?
    private let ratingsDownloadLog: RatingsDownloadLog

    private var progress: AppDetailRefreshProgress? { AppDetailRefreshContext.current?.progress }

    init(
        backgroundModelStore: BackgroundModelStore,
        refreshCoordinator: RankingRefreshCoordinator,
        keywordMetricsService: KeywordMetricsService,
        appStorefrontRatingService: AppStorefrontRatingService,
        appStorefrontReviewService: AppStorefrontReviewService,
        appStoreConnectReviewService: AppStoreConnectReviewService,
        ratingsDownloadLog: RatingsDownloadLog,
        progressStore: AppRefreshProgressStore? = nil,
        refreshMetricsRecorder: RefreshMetricsRecorder? = nil,
        ratingsReviewsRefreshRecorder: (@Sendable (Date) async -> Void)? = nil
    ) {
        self.backgroundModelStore = backgroundModelStore
        self.refreshCoordinator = refreshCoordinator
        self.keywordMetricsService = keywordMetricsService
        self.appStorefrontRatingService = appStorefrontRatingService
        self.appStorefrontReviewService = appStorefrontReviewService
        self.appStoreConnectReviewService = appStoreConnectReviewService
        self.ratingsDownloadLog = ratingsDownloadLog
        self.progressStore = progressStore
        self.refreshMetricsRecorder = refreshMetricsRecorder
        self.ratingsReviewsRefreshRecorder = ratingsReviewsRefreshRecorder
    }

    func refresh(_ request: AppDetailRefreshRequest) async -> AppDetailRefreshResult {
        do {
            return try await refreshCancellable(request)
        } catch {
            if Task.isCancelled {
                return .cancelled
            }
            return AppDetailRefreshResult(
                keywordOutcomes: [],
                ratingOutcomes: [],
                reviewOutcomes: [],
                firstError: OpenASOError.map(error)
            )
        }
    }

    func refreshCancellable(
        _ request: AppDetailRefreshRequest
    ) async throws -> AppDetailRefreshResult {
        try Task.checkCancellation()
        let job = AppDetailRefreshQueue.Job(priority: request.priority)
        await progressStore?.queuePendingAppRefresh()

        do {
            try Task.checkCancellation()
            try await refreshQueue.acquire(job)
        } catch {
            await refreshQueue.release(job)
            await progressStore?.cancelPendingAppRefresh()
            if Task.isCancelled {
                throw CancellationError()
            }
            throw error
        }

        await progressStore?.beginPendingAppRefresh()
        do {
            try Task.checkCancellation()
            let result = try await performObservedRefresh(request, as: job)
            await refreshQueue.release(job)
            return result
        } catch {
            await refreshQueue.release(job)
            if Task.isCancelled {
                throw CancellationError()
            }
            throw error
        }
    }

    private func performObservedRefresh(
        _ request: AppDetailRefreshRequest, as job: AppDetailRefreshQueue.Job
    ) async throws -> AppDetailRefreshResult {
        guard let refreshMetricsRecorder else {
            return try await performRefresh(request, as: job)
        }

        let runID = await refreshMetricsRecorder.begin(
            trigger: RefreshObservationTrigger(rawValueForObservation: request.trigger),
            workspace: RefreshObservationWorkspace(request.workspace),
            requestedTrackCount: request.trackIdentityKeys.count,
            requestedStorefrontCount: Set(request.storefrontSelection.codes.map {
                $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            }.filter { !$0.isEmpty }).count
        )
        do {
            try Task.checkCancellation()
            let result = try await RefreshObservationScope.$runID.withValue(runID) {
                try await performRefresh(request, as: job)
            }
            await refreshMetricsRecorder.finish(runID: runID)
            return result
        } catch {
            if Task.isCancelled {
                await refreshMetricsRecorder.recordCancellation(runID: runID)
            }
            await refreshMetricsRecorder.finish(runID: runID)
            if Task.isCancelled {
                throw CancellationError()
            }
            throw error
        }
    }

    private func performRefresh(
        _ request: AppDetailRefreshRequest, as job: AppDetailRefreshQueue.Job
    ) async throws -> AppDetailRefreshResult {
        let progress: AppDetailRefreshProgress? = if let progressStore {
            await AppDetailRefreshProgress(request, store: progressStore)
        } else {
            nil
        }
        let context = AppDetailRefreshContext(job: job, progress: progress)
        return try await AppDetailRefreshContext.$current.withValue(context) {
            do {
                try Task.checkCancellation()
                let keywordRefreshResult: KeywordRefreshResult
                let ratingOutcomes: [AppStorefrontRatingRefreshOutcome]
                let reviewOutcomes: [AppStorefrontReviewRefreshOutcome]
                let hasKeywordWork = request.refreshKeywords && !request.trackIdentityKeys.isEmpty
                let hasRatingsReviewsWork = request.refreshRatings || request.refreshReviews
                context.isCheckingKeywords.store(hasKeywordWork, ordering: .relaxed)
                async let keywordTask = refreshKeywords(
                    request,
                    updatesPhase: hasKeywordWork
                        && (request.workspace == .keywords || !hasRatingsReviewsWork)
                )
                async let ratingsReviewsTask = refreshRatingsAndReviews(
                    request,
                    updatesPhase: hasRatingsReviewsWork
                        && (request.workspace == .ratings || !hasKeywordWork)
                )
                let (resolvedKeywordResult, ratingsReviewsResult) = try await (
                    keywordTask,
                    ratingsReviewsTask
                )
                keywordRefreshResult = resolvedKeywordResult
                ratingOutcomes = ratingsReviewsResult.0
                reviewOutcomes = ratingsReviewsResult.1

                try Task.checkCancellation()
                let firstError = firstRefreshError(
                    workspace: request.workspace,
                    keywordOutcomes: keywordRefreshResult.outcomes,
                    keywordMetricsError: keywordRefreshResult.metricsError,
                    ratingOutcomes: ratingOutcomes,
                    reviewOutcomes: reviewOutcomes
                )
                await progress?.updatePhase(.finishing)
                await progress?.finish(error: firstError)

                return AppDetailRefreshResult(
                    keywordOutcomes: keywordRefreshResult.outcomes,
                    ratingOutcomes: ratingOutcomes,
                    reviewOutcomes: reviewOutcomes,
                    firstError: firstError
                )
            } catch {
                if Task.isCancelled {
                    await progress?.cancel()
                    throw CancellationError()
                }

                let mappedError = OpenASOError.map(error)
                await progress?.finish(error: mappedError)
                return AppDetailRefreshResult(
                    keywordOutcomes: [],
                    ratingOutcomes: [],
                    reviewOutcomes: [],
                    firstError: mappedError
                )
            }
        }
    }

    private func refreshKeywords(
        _ request: AppDetailRefreshRequest,
        updatesPhase: Bool
    ) async throws -> KeywordRefreshResult {
        try Task.checkCancellation()
        defer { AppDetailRefreshContext.current?.isCheckingKeywords.store(false, ordering: .relaxed) }
        guard request.refreshKeywords, !request.trackIdentityKeys.isEmpty else {
            await progress?.skip(.keywords)
            await progress?.skip(.metrics)
            await recordStage(.rankings, attemptedCount: 0, failureCount: 0, isSkipped: true)
            await recordStage(.keywordMetrics, attemptedCount: 0, failureCount: 0, isSkipped: true)
            try Task.checkCancellation()
            return KeywordRefreshResult(outcomes: [], metricsError: nil)
        }

        var didRecordRankingStage = false
        var didRecordMetricsStage = false
        do {
            if updatesPhase {
                await progress?.updatePhase(.refreshingKeywords)
            }
            let (rankingRequests, missingOutcomes) = try await backgroundModelStore.read { modelContext in
                try Task.checkCancellation()
                let targetIdentityKeys = request.trackIdentityKeys
                let descriptor = FetchDescriptor<TrackedAppKeyword>(
                    predicate: #Predicate { track in
                        targetIdentityKeys.contains(track.identityKey)
                    }
                )
                let tracks = try modelContext.fetch(descriptor)
                let foundIdentityKeys = Set(tracks.map { ExactText($0.identityKey) })
                let missingOutcomes = request.trackIdentityKeys
                    .filter { !foundIdentityKeys.contains(ExactText($0)) }
                    .map { KeywordBackgroundRefreshOutcome(trackIdentityKey: $0, error: .appNotFound) }
                return (tracks.map(RankingRefreshRequest.init), missingOutcomes)
            }
            try Task.checkCancellation()

            let missingFailureCount = missingOutcomes.count
            let rankingRequestGroups = RankingRequestGroup.normalizedGroups(for: rankingRequests)
            await recordRankingWork(
                resolvedCount: rankingRequests.count,
                uniqueQueryCount: rankingRequestGroups.count,
                missingCount: missingFailureCount
            )
            if rankingRequests.isEmpty {
                await progress?.updateStep(
                    .keywords,
                    status: missingFailureCount > 0 ? .failed : .skipped,
                    completed: missingFailureCount,
                    total: request.trackIdentityKeys.count,
                    failureCount: missingFailureCount
                )
            }

            let keywordOutcomes = try await refreshRankings(
                rankingRequestGroups,
                trigger: request.trigger,
                missingFailureCount: missingFailureCount,
                totalRequestedCount: request.trackIdentityKeys.count
            )
            let combinedKeywordOutcomes = missingOutcomes + keywordOutcomes
            await recordStage(
                .rankings,
                attemptedCount: combinedKeywordOutcomes.count,
                failureCount: combinedKeywordOutcomes.filter { $0.error != nil }.count
            )
            didRecordRankingStage = true
            try Task.checkCancellation()

            let metricsError: OpenASOError?
            if request.refreshMetrics {
                if updatesPhase {
                    await progress?.updatePhase(.refreshingMetrics)
                }
                do {
                    try Task.checkCancellation()
                    let metricResult = try await keywordMetricsService.refreshMetricsBatch(
                        for: rankingRequests.map(\.identityKey),
                        using: backgroundModelStore,
                        progress: { [progress] completed, total, failureCount in
                            await progress?.updateStep(
                                .metrics,
                                status: completed >= total ? (failureCount > 0 ? .failed : .completed) : .running,
                                completed: completed,
                                total: total,
                                failureCount: failureCount
                            )
                        }
                    )
                    await recordStage(
                        .keywordMetrics,
                        attemptedCount: metricResult.outcomes.count,
                        failureCount: metricResult.failureCount
                    )
                    try Task.checkCancellation()
                    if !metricResult.isConnected { await progress?.skip(.metrics) }
                    metricsError = await Self.error(of: metricResult, in: request.run)
                } catch {
                    if Task.isCancelled {
                        throw CancellationError()
                    }
                    let mappedError = OpenASOError.map(error)
                    let attemptedCount = rankingRequests.count
                    await progress?.updateStep(
                        .metrics,
                        status: .failed,
                        completed: attemptedCount,
                        total: attemptedCount,
                        failureCount: attemptedCount > 0 ? 1 : 0
                    )
                    await recordStage(
                        .keywordMetrics,
                        attemptedCount: attemptedCount,
                        failureCount: attemptedCount > 0 ? 1 : 0
                    )
                    metricsError = mappedError
                }
                didRecordMetricsStage = true
            } else {
                await progress?.skip(.metrics)
                await recordStage(.keywordMetrics, attemptedCount: 0, failureCount: 0, isSkipped: true)
                didRecordMetricsStage = true
                metricsError = nil
            }

            try Task.checkCancellation()
            return KeywordRefreshResult(
                outcomes: combinedKeywordOutcomes,
                metricsError: metricsError
            )
        } catch {
            if Task.isCancelled {
                throw CancellationError()
            }
            let mappedError = OpenASOError.map(error)
            await progress?.updateStep(
                .keywords,
                status: .failed,
                completed: request.trackIdentityKeys.count,
                total: request.trackIdentityKeys.count,
                failureCount: request.trackIdentityKeys.count
            )
            if !didRecordRankingStage {
                await recordStage(
                    .rankings,
                    attemptedCount: request.trackIdentityKeys.count,
                    failureCount: request.trackIdentityKeys.count
                )
            }
            if !didRecordMetricsStage {
                await recordStage(
                    .keywordMetrics,
                    attemptedCount: request.refreshMetrics ? request.trackIdentityKeys.count : 0,
                    failureCount: request.refreshMetrics ? request.trackIdentityKeys.count : 0,
                    isSkipped: !request.refreshMetrics
                )
            }
            return KeywordRefreshResult(
                outcomes: request.trackIdentityKeys.map {
                    KeywordBackgroundRefreshOutcome(trackIdentityKey: $0, error: mappedError)
                },
                metricsError: nil
            )
        }
    }

    private func refreshRankings(
        _ requestGroups: [RankingRequestGroup],
        trigger: String,
        missingFailureCount: Int,
        totalRequestedCount: Int
    ) async throws -> [KeywordBackgroundRefreshOutcome] {
        try Task.checkCancellation()
        guard !requestGroups.isEmpty else { return [] }

        let resolvedTrackCount = requestGroups.reduce(into: 0) { count, group in
            count += group.targetRequests.count
        }

        if trigger == "daily_refresh" {
            await refreshCoordinator.recordRefreshTriggered()
        }
        let rankingPageFetcher = await refreshCoordinator.makeRankingPageFetcher()
        await refreshCoordinator.captureKeywordRefreshStarted(trigger: trigger, trackCount: resolvedTrackCount)
        await progress?.updateStep(
            .keywords,
            status: .running,
            completed: missingFailureCount,
            total: totalRequestedCount,
            failureCount: missingFailureCount
        )

        var outcomes: [KeywordBackgroundRefreshOutcome] = []
        var statsRebuildRequests = Set<RankingStatsRebuildRequest>()
        var pendingPageResults: [RankingRefreshPageResult] = []
        var persistedCatalogEvidenceFingerprints = Set<RankingCatalogEvidenceFingerprint>()
        var completedCount = 0
        var failureCount = 0

        func flushPendingPageResults() async throws {
            guard !pendingPageResults.isEmpty else { return }

            try Task.checkCancellation()
            let pageResults = pendingPageResults
            pendingPageResults.removeAll(keepingCapacity: true)
            let batchOutcome = try await persistRankingPageBatch(
                pageResults,
                excludingCatalogEvidence: persistedCatalogEvidenceFingerprints
            )
            outcomes.append(contentsOf: batchOutcome.outcomes)
            statsRebuildRequests.formUnion(batchOutcome.statsRebuildRequests)
            persistedCatalogEvidenceFingerprints.formUnion(
                batchOutcome.catalogEvidenceFingerprints
            )
            failureCount += batchOutcome.failureCount
            for pageResult in batchOutcome.metadataEnrichmentPageResults {
                try Task.checkCancellation()
                refreshCoordinator.scheduleTopRankingMetadataEnrichment(for: pageResult)
            }
        }

        try await withThrowingTaskGroup(
            of: (RankingRequestGroup, Result<RankingRefreshPageResult, OpenASOError>).self
        ) { group in
            var nextRequestGroupIndex = 0
            var activeFetchCount = 0

            func enqueueNextFetchIfPossible() {
                guard activeFetchCount < Self.rankingFetchConcurrency,
                      nextRequestGroupIndex < requestGroups.count else {
                    return
                }

                let requestGroup = requestGroups[nextRequestGroupIndex]
                guard group.addTaskUnlessCancelled(operation: {
                    try Task.checkCancellation()
                    let result = await rankingPageFetcher(requestGroup.providerRequest)
                    try Task.checkCancellation()
                    return (requestGroup, result)
                }) else {
                    return
                }
                nextRequestGroupIndex += 1
                activeFetchCount += 1
            }

            for _ in 0..<min(Self.rankingFetchConcurrency, requestGroups.count) {
                enqueueNextFetchIfPossible()
            }

            while let (requestGroup, result) = try await group.next() {
                try Task.checkCancellation()
                activeFetchCount -= 1

                switch result {
                case .success(let pageResult):
                    for targetPageResult in requestGroup.pageResults(fanningOut: pageResult) {
                        pendingPageResults.append(targetPageResult)
                        if pendingPageResults.count >= Self.rankingPersistenceBatchSize {
                            try await flushPendingPageResults()
                        }
                    }
                case .failure(let error):
                    for targetRequest in requestGroup.targetRequests {
                        try Task.checkCancellation()
                        do {
                            try await backgroundModelStore.write { modelContext in
                                try Task.checkCancellation()
                                _ = try refreshCoordinator.recordRefreshFailure(
                                    identityKey: targetRequest.identityKey,
                                    error: error,
                                    in: modelContext,
                                    saveChanges: false
                                )
                            }
                            try Task.checkCancellation()
                        } catch {
                            if Task.isCancelled {
                                throw CancellationError()
                            }
                        }
                        outcomes.append(KeywordBackgroundRefreshOutcome(
                            trackIdentityKey: targetRequest.identityKey,
                            error: error
                        ))
                    }
                    failureCount += requestGroup.targetRequests.count
                }

                completedCount += requestGroup.targetRequests.count
                await progress?.updateStep(
                    .keywords,
                    status: completedCount >= resolvedTrackCount
                        ? (failureCount + missingFailureCount > 0 ? .failed : .completed)
                        : .running,
                    completed: completedCount + missingFailureCount,
                    total: totalRequestedCount,
                    failureCount: failureCount + missingFailureCount
                )
                try Task.checkCancellation()

                enqueueNextFetchIfPossible()
            }
        }

        try Task.checkCancellation()
        try await flushPendingPageResults()
        await progress?.updateStep(
            .keywords,
            status: failureCount + missingFailureCount > 0 ? .failed : .completed,
            completed: completedCount + missingFailureCount,
            total: totalRequestedCount,
            failureCount: failureCount + missingFailureCount
        )

        if !statsRebuildRequests.isEmpty {
            try Task.checkCancellation()
            let requests = statsRebuildRequests
            do {
                try await backgroundModelStore.write { modelContext in
                    try Task.checkCancellation()
                    try refreshCoordinator.rebuildDerivedStats(for: requests, in: modelContext)
                }
                try Task.checkCancellation()
            } catch {
                if Task.isCancelled {
                    throw CancellationError()
                }
                OpenASOLog.refresh.error(
                    "Failed to rebuild ranking statistics: \(String(reflecting: error), privacy: .private(mask: .hash))"
                )
            }
        }

        try Task.checkCancellation()
        await refreshCoordinator.captureKeywordRefreshCompleted(
            trigger: trigger,
            trackCount: resolvedTrackCount,
            failureCount: outcomes.filter { $0.error != nil }.count
        )
        try Task.checkCancellation()
        return outcomes
    }

    private func persistRankingPageBatch(
        _ pageResults: [RankingRefreshPageResult],
        excludingCatalogEvidence persistedCatalogEvidenceFingerprints: Set<RankingCatalogEvidenceFingerprint>
    ) async throws -> RankingPersistenceBatchOutcome {
        try Task.checkCancellation()
        // Compared before the write, which keeps every other writer waiting.
        var newCatalogEvidence = Set<RankingCatalogEvidenceFingerprint>()
        let catalogEvidenceByPage = pageResults.map { pageResult in
            Set(RankingCatalogEvidenceFingerprint.fingerprints(of: pageResult).compactMap { fingerprint in
                !persistedCatalogEvidenceFingerprints.contains(fingerprint)
                    && newCatalogEvidence.insert(fingerprint).inserted ? fingerprint.appStoreID : nil
            })
        }
        let newCatalogEvidenceFingerprints = newCatalogEvidence
        do {
            let outcome = try await backgroundModelStore.write { modelContext in
                try Task.checkCancellation()
                var outcomes: [KeywordBackgroundRefreshOutcome] = []
                var statsRebuildRequests = Set<RankingStatsRebuildRequest>()
                var metadataEnrichmentPageResults: [RankingRefreshPageResult] = []

                for (pageResult, catalogEvidenceAppStoreIDs) in zip(pageResults, catalogEvidenceByPage) {
                    let persistence = try refreshCoordinator.persistRankingPageTransaction(
                        pageResult,
                        in: modelContext,
                        rebuildDerivedStats: false,
                        catalogEvidenceAppStoreIDs: catalogEvidenceAppStoreIDs
                    )
                    if let statsRebuildRequest = RankingStatsRebuildRequest(pageRequest: pageResult.request) {
                        statsRebuildRequests.insert(statsRebuildRequest)
                    }
                    if persistence.appliedSharedObservation {
                        metadataEnrichmentPageResults.append(persistence.canonicalPageResult)
                    }
                    outcomes.append(KeywordBackgroundRefreshOutcome(
                        trackIdentityKey: pageResult.request.identityKey,
                        error: nil
                    ))
                }

                return RankingPersistenceBatchOutcome(
                    outcomes: outcomes,
                    statsRebuildRequests: statsRebuildRequests,
                    metadataEnrichmentPageResults: metadataEnrichmentPageResults,
                    catalogEvidenceFingerprints: newCatalogEvidenceFingerprints
                )
            }
            try Task.checkCancellation()
            return outcome
        } catch {
            if Task.isCancelled {
                throw CancellationError()
            }
            let mappedError = OpenASOError.map(error)
            do {
                try await backgroundModelStore.write { modelContext in
                    try Task.checkCancellation()
                    for pageResult in pageResults {
                        _ = try? refreshCoordinator.recordRefreshFailure(
                            identityKey: pageResult.request.identityKey,
                            error: mappedError,
                            in: modelContext,
                            saveChanges: false
                        )
                    }
                }
                try Task.checkCancellation()
            } catch {
                if Task.isCancelled {
                    throw CancellationError()
                }
            }
            return RankingPersistenceBatchOutcome(
                outcomes: pageResults.map {
                    KeywordBackgroundRefreshOutcome(trackIdentityKey: $0.request.identityKey, error: mappedError)
                },
                statsRebuildRequests: [],
                metadataEnrichmentPageResults: [],
                catalogEvidenceFingerprints: []
            )
        }
    }

    private func refreshRatingsAndReviews(
        _ request: AppDetailRefreshRequest,
        updatesPhase: Bool
    ) async throws -> ([AppStorefrontRatingRefreshOutcome], [AppStorefrontReviewRefreshOutcome]) {
        try Task.checkCancellation()
        guard request.refreshRatings || request.refreshReviews else {
            await progress?.skip(.ratings)
            await progress?.skip(.reviews)
            await recordStage(.ratings, attemptedCount: 0, failureCount: 0, isSkipped: true)
            await recordStage(.reviews, attemptedCount: 0, failureCount: 0, isSkipped: true)
            return ([], [])
        }

        var didRecordRatingsStage = false
        var didRecordReviewsStage = false
        do {
            let refresher = RatingsReviewsRefresher(
                modelStore: backgroundModelStore,
                ratingService: appStorefrontRatingService,
                reviewService: appStorefrontReviewService,
                appStoreConnectReviewService: appStoreConnectReviewService,
                log: ratingsDownloadLog,
                request: request,
                progress: progress,
                makeWay: { try await self.makeWay() }
            )
            var ratingOutcomes: [AppStorefrontRatingRefreshOutcome] = []
            if request.refreshRatings {
                if updatesPhase { await progress?.updatePhase(.refreshingRatings) }
                ratingOutcomes = try await refresher.refreshRatings()
                await recordStage(
                    .ratings,
                    attemptedCount: ratingOutcomes.count,
                    failureCount: ratingOutcomes.count { $0.error != nil }
                )
            } else {
                await progress?.skip(.ratings)
                await recordStage(.ratings, attemptedCount: 0, failureCount: 0, isSkipped: true)
            }
            didRecordRatingsStage = true
            try Task.checkCancellation()

            var reviewOutcomes: [AppStorefrontReviewRefreshOutcome] = []
            if request.refreshReviews {
                if updatesPhase { await progress?.updatePhase(.refreshingReviews) }
                reviewOutcomes = try await refresher.refreshReviews(after: ratingOutcomes)
                await recordStage(
                    .reviews,
                    attemptedCount: reviewOutcomes.count,
                    failureCount: reviewOutcomes.count { $0.error != nil }
                )
            } else {
                await progress?.skip(.reviews)
                await recordStage(.reviews, attemptedCount: 0, failureCount: 0, isSkipped: true)
            }
            didRecordReviewsStage = true
            let outcomes = (ratingOutcomes, reviewOutcomes)
            if request.recordsRatingsReviewsRefresh, didSuccessfullyRefreshRatingsOrReviews(outcomes) {
                try Task.checkCancellation()
                await ratingsReviewsRefreshRecorder?(.now)
                try Task.checkCancellation()
            }
            return outcomes
        } catch {
            if Task.isCancelled {
                throw CancellationError()
            }
            let mappedError = OpenASOError.map(error)
            let storefrontCount = Set(request.storefrontSelection.codes.map {
                $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            }.filter { !$0.isEmpty }).count
            await progress?.updateStep(
                .ratings,
                status: .failed,
                completed: request.storefrontSelection.codes.count,
                total: request.storefrontSelection.codes.count,
                failureCount: max(1, request.storefrontSelection.codes.count)
            )
            if !didRecordRatingsStage {
                let attemptedCount = request.refreshRatings ? max(1, storefrontCount) : 0
                await recordStage(
                    .ratings,
                    attemptedCount: attemptedCount,
                    failureCount: attemptedCount,
                    isSkipped: !request.refreshRatings
                )
            }
            if !didRecordReviewsStage {
                let attemptedCount = request.refreshReviews ? max(1, storefrontCount) : 0
                await recordStage(
                    .reviews,
                    attemptedCount: attemptedCount,
                    failureCount: attemptedCount,
                    isSkipped: !request.refreshReviews
                )
            }
            let ratingOutcome = AppStorefrontRatingRefreshOutcome(
                storefront: "all",
                result: nil,
                error: mappedError
            )
            return ([ratingOutcome], [])
        }
    }

    private func didSuccessfullyRefreshRatingsOrReviews(
        _ outcomes: ([AppStorefrontRatingRefreshOutcome], [AppStorefrontReviewRefreshOutcome])
    ) -> Bool {
        let attemptedAnyRefresh = !outcomes.0.isEmpty || !outcomes.1.isEmpty
        guard attemptedAnyRefresh else { return false }

        return outcomes.0.allSatisfy { $0.error == nil }
            && outcomes.1.allSatisfy { $0.error == nil }
    }

    /// Lets a more important refresh go first. The ranks of this one are finished before.
    private func makeWay() async throws {
        guard let context = AppDetailRefreshContext.current,
              !context.isCheckingKeywords.load(ordering: .relaxed),
              await refreshQueue.shouldMakeWay(context.job)
        else { return }
        await context.progress?.pause()
        do {
            try await refreshQueue.makeWay(context.job)
        } catch {
            await context.progress?.stopWhilePaused()
            throw error
        }
        await context.progress?.resume()
    }

    /// Why the popularity could not be updated. The apps of a run share an expired sign-in.
    private static func error(
        of result: KeywordMetricsRefreshBatchResult, in run: AppDetailRefreshRun?
    ) async -> OpenASOError? {
        if let run, result.batchErrors.contains(.appleAdsSessionExpired), await !run.reportExpiredSignIn() { return nil }
        return result.firstErrorMessage.map(OpenASOError.providerUnavailable)
    }

    private func recordRankingWork(
        resolvedCount: Int,
        uniqueQueryCount: Int,
        missingCount: Int
    ) async {
        guard let runID = RefreshObservationScope.runID, let refreshMetricsRecorder else { return }
        await refreshMetricsRecorder.recordRankingWork(
            runID: runID,
            resolvedCount: resolvedCount,
            uniqueQueryCount: uniqueQueryCount,
            missingCount: missingCount
        )
    }

    private func recordStage(
        _ stage: RefreshObservationStage,
        attemptedCount: Int,
        failureCount: Int,
        isSkipped: Bool = false
    ) async {
        guard let runID = RefreshObservationScope.runID, let refreshMetricsRecorder else { return }
        await refreshMetricsRecorder.recordStage(
            runID: runID,
            stage: stage,
            attemptedCount: attemptedCount,
            failureCount: failureCount,
            isSkipped: isSkipped
        )
    }

    private func firstRefreshError(
        workspace: AppDetailRefreshWorkspace,
        keywordOutcomes: [KeywordBackgroundRefreshOutcome],
        keywordMetricsError: OpenASOError?,
        ratingOutcomes: [AppStorefrontRatingRefreshOutcome],
        reviewOutcomes: [AppStorefrontReviewRefreshOutcome]
    ) -> OpenASOError? {
        let keywordError = keywordOutcomes.first(where: { $0.error != nil })?.error
        let ratingError = ratingOutcomes.first(where: { $0.error != nil })?.error
        let reviewError = reviewOutcomes.first(where: { $0.error != nil })?.error

        switch workspace {
        case .keywords:
            return keywordError ?? keywordMetricsError ?? ratingError ?? reviewError
        case .ratings:
            return ratingError ?? reviewError ?? keywordError ?? keywordMetricsError
        }
    }
}
