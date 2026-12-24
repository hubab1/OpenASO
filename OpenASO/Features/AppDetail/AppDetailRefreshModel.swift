import Foundation
import Observation
import SwiftData

/// Keywords that a person wants to track for an app in some countries.
struct KeywordAddRequest: Sendable {
    let app: AppDetailRefreshAppSnapshot
    let keywords: [String]
    let storefrontCodes: Set<String>
    let platform: AppPlatform

    fileprivate var candidates: [AddKeywordsQueryResolver.Candidate] {
        AddKeywordsQueryResolver.pendingCandidates(
            keywords: keywords,
            storefrontCodes: storefrontCodes,
            platform: platform,
            existingDuplicateKeys: []
        )
    }
}

/// Runs the refreshes that a person starts, and adds keywords to an app.
///
/// All windows share one. Each start is a job with one card in the sidebar.
@Observable
@MainActor
final class AppDetailRefreshModel {
    /// Whether a refresh runs that a person started for apps on screen.
    private(set) var isRefreshing = false
    private(set) var isStopping = false
    /// What did not work, for the cards, the signs in the sidebar and the pages.
    let problemStore: RefreshProblemStore
    /// The keywords whose ranks are being fetched, or wait for that.
    private(set) var checkingKeywordIDs: Set<String> = []
    /// Counts the finished refreshes, so that the ratings page reads its data again.
    private(set) var finishedCount = 0

    @ObservationIgnored private var cancelJob: [UUID: () -> Void] = [:]
    /// The request that a job is working on.
    @ObservationIgnored private var currentRequests: [UUID: Task<AppDetailRefreshResult, Never>] = [:]
    @ObservationIgnored private var progressStore: AppRefreshProgressStore?

    /// - Parameter settings: Keeps the result of the daily refresh. Nil in previews.
    init(settings: AppSettingsStore? = nil) {
        problemStore = RefreshProblemStore(settings: settings)
    }

    var problems: [Int64: AppRefreshProblem] { problemStore.problems }

    /// Whether any refresh runs, also one that was not started here.
    func isBusy(_ services: AppServices) -> Bool {
        isRefreshing || services.refreshProgressStore.hasJobs || services.refreshProgressStore.isRefreshRunning
    }

    // MARK: - Refreshing

    /// The page on screen is refreshed first.
    /// - Parameter storefrontCode: The country on screen, nil for all of them.
    func start(
        _ scope: AppDetailManualRefreshScope, appStoreID: Int64, storefrontCode: String? = nil,
        workspace: AppDetailWorkspaceView, services: AppServices
    ) {
        startShownJob(of: [appStoreID], services: services) { modelStore in
            let plans = try await modelStore.read {
                try AppDetailManualRefreshPlan.load(
                    scope: scope, appStoreID: appStoreID, shownStorefront: storefrontCode, in: $0
                )
            }
            OpenASOLog.appDetail.info(
                "Refresh started trigger=\(scope.trigger, privacy: .public) appStoreID=\(appStoreID, privacy: .public) view=\(workspace.title, privacy: .public) appCount=\(plans.count, privacy: .public)"
            )
            return plans.map {
                services.refreshRequest(
                    for: $0, workspace: workspace == .ratings ? .ratings : .keywords, trigger: scope.trigger
                )
            }
        }
    }

    /// Runs requests in the background as one job, one after the other.
    @discardableResult
    func run(_ requests: [AppDetailRefreshRequest], services: AppServices) -> Task<Void, Never> {
        checkingKeywordIDs.formUnion(requests.flatMap(\.trackIdentityKeys))
        return startJob(RefreshJob(steps: requests.map(RefreshJob.Step.init)), priority: .utility, services: services) { [self] jobID in
            _ = await refresh(requests, in: jobID, services: services)
            checkingKeywordIDs.subtract(requests.flatMap(\.trackIdentityKeys))
        }
    }

    /// Runs one request as a job and waits for its end.
    func refresh(_ request: AppDetailRefreshRequest, services: AppServices) async -> AppDetailRefreshResult {
        var result = AppDetailRefreshResult.cancelled
        let task = startJob(RefreshJob(steps: [RefreshJob.Step(request)]), priority: nil, services: services) { [self] jobID in
            result = await refresh([request], in: jobID, services: services).first ?? .cancelled
        }
        await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
        return result
    }

    /// Stops everything that runs or waits.
    func stop() {
        guard !cancelJob.isEmpty else { return }
        isStopping = true
        cancelJob.values.forEach { $0() }
        progressStore?.jobs.forEach { job in progressStore?.update(job.id) { $0.isStopping = true } }
    }

    /// Stops what runs or waits for this app, before the app is deleted. Other apps go on.
    func stop(ofApp appStoreID: Int64) {
        guard let progressStore else { return }
        for job in progressStore.jobs where job.covers(appStoreID) {
            guard let cancel = cancelJob[job.id] else { continue }
            let isWholeJob = job.coversOnly(appStoreID)
            let isCurrent = job.steps.indices.contains(job.currentStep)
                && job.steps[job.currentStep].appStoreID == appStoreID
            progressStore.update(job.id) {
                $0.deletedAppStoreIDs.insert(appStoreID)
                if isWholeJob { $0.isStopping = true }
            }
            if isWholeJob {
                cancel()
            } else if isCurrent {
                currentRequests[job.id]?.cancel()
            }
        }
    }

    /// A job that the toolbar shows, too. Only one of them runs at a time.
    /// - Parameters:
    ///   - otherSteps: What comes after the requests.
    ///   - work: Runs them.
    func startShownJob(
        of appStoreIDs: [Int64], services: AppServices, otherSteps: [RefreshJob.Step] = [],
        load: @escaping (BackgroundModelStore) async throws -> [AppDetailRefreshRequest],
        work: @escaping (RefreshJob.Step, UUID) async -> Void = { _, _ in }
    ) {
        guard !isRefreshing else { return }
        isRefreshing = true
        startJob(RefreshJob(of: appStoreIDs), priority: .userInitiated, services: services) { [self] jobID in
            do {
                guard let modelStore = services.backgroundModelStore else {
                    throw OpenASOError.providerUnavailable("The background model store is unavailable.")
                }
                let requests = try await load(modelStore)
                services.refreshProgressStore.update(jobID) { $0.steps = requests.map(RefreshJob.Step.init) + otherSteps }
                await refresh(requests, in: jobID, services: services) { [self] request in
                    if appStoreIDs.contains(request.app.appStoreID) { finishedCount += 1 }
                }
                for (index, step) in otherSteps.enumerated()
                where !Task.isCancelled && !isDeleted(step.appStoreID, in: jobID) {
                    services.refreshProgressStore.update(jobID) { $0.currentStep = requests.count + index }
                    await work(step, jobID)
                }
            } catch {
                if !Task.isCancelled {
                    problemStore.keep(error, ofApps: appStoreIDs)
                    services.refreshProgressStore.update(jobID) { $0.failedAppStoreIDs = Set(appStoreIDs) }
                }
            }
            finishedCount += 1
        } atEnd: { [self] in
            isRefreshing = false
        }
    }

    /// - Parameter result: What the card says at the end, if the job knows it better.
    @discardableResult
    func startJob(
        _ job: RefreshJob, priority: TaskPriority?, services: AppServices,
        work: @escaping (UUID) async -> Void,
        result ownResult: ((RefreshJob) -> RefreshJobResult?)? = nil,
        atEnd: @escaping () -> Void = {}
    ) -> Task<Void, Never> {
        let store = services.refreshProgressStore
        progressStore = store
        store.begin(job)
        let task = Task(priority: priority) { [self] in
            await RefreshJob.$currentID.withValue(job.id) { await work(job.id) }
            let result = if let ownResult {
                store.jobs.first { $0.id == job.id }.flatMap(ownResult)
            } else {
                await result(of: job.id, services: services)
            }
            cancelJob[job.id] = nil
            if cancelJob.isEmpty { isStopping = false }
            atEnd()
            store.end(job.id, result: result)
        }
        cancelJob[job.id] = { task.cancel() }
        return task
    }

    /// Stops at the first request that was cancelled.
    @discardableResult
    private func refresh(
        _ requests: [AppDetailRefreshRequest], in jobID: UUID, services: AppServices,
        didFinish: (AppDetailRefreshRequest) -> Void = { _ in }
    ) async -> [AppDetailRefreshResult] {
        var results: [AppDetailRefreshResult] = []
        for (index, request) in requests.enumerated() {
            guard !Task.isCancelled, let refreshService = services.appDetailRefreshService else { break }
            let appStoreID = request.app.appStoreID
            guard !isDeleted(appStoreID, in: jobID) else { continue }
            services.refreshProgressStore.update(jobID) { $0.currentStep = index }
            checkingKeywordIDs.formUnion(request.trackIdentityKeys)
            // A task of its own, because deleting its app stops only this request.
            let task = Task { await refreshService.refresh(request) }
            currentRequests[jobID] = task
            let result = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
            currentRequests[jobID] = nil
            checkingKeywordIDs.subtract(request.trackIdentityKeys)
            guard !Task.isCancelled else { break }
            guard !isDeleted(appStoreID, in: jobID) else { continue }
            guard !result.wasCancelled else { break }
            keep(result, of: request, in: jobID, services: services)
            didFinish(request)
            Self.log(result, of: request)
            results.append(result)
        }
        return results
    }

    private func isDeleted(_ appStoreID: Int64, in jobID: UUID) -> Bool {
        progressStore?.jobs.first { $0.id == jobID }?.deletedAppStoreIDs.contains(appStoreID) == true
    }

    private func keep(
        _ result: AppDetailRefreshResult, of request: AppDetailRefreshRequest, in jobID: UUID, services: AppServices
    ) {
        problemStore.keep(result, of: request)
        if result.firstError != nil {
            services.refreshProgressStore.update(jobID) { $0.failedAppStoreIDs.insert(request.app.appStoreID) }
        }
    }

    /// Nil when something did not work, because then the card with the problems says so.
    private func result(of jobID: UUID, services: AppServices) async -> RefreshJobResult? {
        guard let job = services.refreshProgressStore.jobs.first(where: { $0.id == jobID }) else { return nil }
        // Nobody wants to hear about the apps that were just deleted.
        guard job.deletedAppStoreIDs.isEmpty || !job.appStoreIDs.isEmpty else { return nil }
        if Task.isCancelled {
            guard services.refreshProgressStore.currentJob?.id == jobID, !job.steps.isEmpty else { return nil }
            return RefreshJobResult(stopped: job, updatedKeywordCount: await Self.updatedKeywordCount(of: job, services: services))
        }
        guard job.kind == .apps else { return job.hasFailed ? nil : RefreshJobResult(finished: job) }
        problemStore.finishRun(appCount: job.appStoreIDs.count, failedAppStoreIDs: job.failedAppStoreIDs)
        guard job.failedAppStoreIDs.isEmpty else {
            Self.announce(RefreshProblemCard(
                problems: problems.filter { job.failedAppStoreIDs.contains($0.key) }, lastRun: problemStore.lastRun
            ))
            return nil
        }
        return job.steps.isEmpty ? nil : RefreshJobResult(finished: job)
    }

    /// Asks the database, because the last ranks that arrived are not saved when somebody presses "Stop".
    private static func updatedKeywordCount(of job: RefreshJob, services: AppServices) async -> Int {
        let ids = job.appStoreIDs
        let startedAt = job.startedAt
        // The task of the job is cancelled, and reading would end at once.
        return await Task {
            (try? await services.backgroundModelStore?.read { modelContext in
                let never = Date.distantPast
                return try modelContext.fetchCount(FetchDescriptor<TrackedAppKeyword>(
                    predicate: #Predicate { ids.contains($0.appStoreID) && ($0.lastRefreshAt ?? never) >= startedAt }
                ))
            }) ?? 0
        }.value
    }

    private static func log(_ result: AppDetailRefreshResult, of request: AppDetailRefreshRequest) {
        let ratingFailures = result.ratingOutcomes.count { $0.error != nil }
        let reviewFailures = result.reviewOutcomes.count { $0.error != nil }
        let keywordFailures = result.keywordOutcomes.count { $0.error != nil }
        OpenASOLog.appDetail.info(
            "Refresh finished appStoreID=\(request.app.appStoreID, privacy: .public) appName=\(request.app.name, privacy: .public) storefrontCount=\(request.storefrontSelection.codes.count, privacy: .public) keywords=\(request.trackIdentityKeys.count, privacy: .public) keywordFailures=\(keywordFailures, privacy: .public) ratingSuccesses=\(result.ratingOutcomes.count - ratingFailures, privacy: .public) ratingFailures=\(ratingFailures, privacy: .public) reviewSuccesses=\(result.reviewOutcomes.count - reviewFailures, privacy: .public) reviewFailures=\(reviewFailures, privacy: .public)"
        )
    }

    // MARK: - Adding keywords

    /// Saves the keywords at once and returns those that the app did not track
    /// yet. Their ranks are fetched in the background. If a refresh is running,
    /// that waits for its end.
    func add(_ request: KeywordAddRequest, services: AppServices) async throws -> [KeywordTrackSnapshot] {
        let tracks = try await services.keywordWorkspaces.add(request.candidates, toApp: request.app.appStoreID)
        guard !tracks.isEmpty else { return [] }
        services.analyticsService.capture(.keywordAdded(
            keywordCount: request.keywords.count, storefrontCount: request.storefrontCodes.count
        ))
        check(tracks, of: request.app, services: services)
        return tracks
    }

    /// Fetches the ranks of new keywords in the background.
    func check(_ tracks: [KeywordTrackSnapshot], of app: AppDetailRefreshAppSnapshot, services: AppServices) {
        guard !tracks.isEmpty else { return }
        run([services.refreshRequest(
            for: app,
            workspace: .keywords,
            storefronts: .all(codes: Set(tracks.map(\.storefront)).sorted()),
            trackIdentityKeys: tracks.map(\.identityKey),
            trigger: "after_add_keyword",
            includesRatingsAndReviews: false
        )], services: services)
    }

    /// Fetches the ranks of keywords from a file, `appStoreID` first. Cancel
    /// the task when the keywords are taken back.
    func refreshImportedKeywords(
        _ added: [KeywordImportRecord.AddedKeywords], first appStoreID: Int64, services: AppServices
    ) -> Task<Void, Never>? {
        guard !added.isEmpty else { return nil }
        let requests = added
            .sorted { ($0.app.appStoreID == appStoreID ? 0 : 1, $0.app.appStoreID) < ($1.app.appStoreID == appStoreID ? 0 : 1, $1.app.appStoreID) }
            .map { keywords in
                services.refreshRequest(
                    for: keywords.app,
                    workspace: .keywords,
                    storefronts: .all(codes: StorefrontCatalog.definitions.map(\.code).sorted()),
                    trackIdentityKeys: keywords.identityKeys,
                    trigger: "after_import_keywords",
                    includesRatingsAndReviews: false
                )
            }
        let task = run(requests, services: services)
        Task {
            await task.value
            finishedCount += 1
        }
        return task
    }
}

extension AppServices {
    func refreshRequest(
        for plan: AppDetailManualRefreshPlan, workspace: AppDetailRefreshWorkspace, trigger: String
    ) -> AppDetailRefreshRequest {
        refreshRequest(
            for: plan.app,
            workspace: workspace,
            storefronts: plan.storefrontSelection,
            trackIdentityKeys: plan.trackIdentityKeys,
            trigger: trigger,
            includesRatingsAndReviews: plan.includesRatingsAndReviews,
            coversAllApps: plan.isLastOfAllApps,
            run: plan.run
        )
    }
}

extension AppServices {
    /// A refresh that uses the accounts connected in the settings.
    func refreshRequest(
        for app: AppDetailRefreshAppSnapshot,
        workspace: AppDetailRefreshWorkspace,
        storefronts: AppDetailRefreshStorefrontSelection,
        trackIdentityKeys: [String],
        trigger: String,
        includesRatingsAndReviews: Bool = true,
        coversAllApps: Bool = false,
        run: AppDetailRefreshRun? = nil
    ) -> AppDetailRefreshRequest {
        AppDetailRefreshRequest(
            app: app,
            workspace: workspace,
            storefrontSelection: storefronts,
            trackIdentityKeys: trackIdentityKeys,
            trigger: trigger,
            // Without Apple Ads there is no popularity to fetch, which is no failure.
            refreshMetrics: hasAppleAdsPopularityConnection,
            refreshRatings: includesRatingsAndReviews,
            refreshReviews: includesRatingsAndReviews,
            // The nightly refresh leaves out ratings only when all apps have new ones.
            recordsRatingsReviewsRefresh: coversAllApps,
            popularityContextAppStoreID: settingsStore.popularityContextAppStoreID,
            appleAdsWebSession: appleAdsWebSessionStore.recoverSessionIfNeeded(),
            appStoreConnectCredentials: appStoreConnectCredentialStore.credentials,
            run: run
        )
    }
}
