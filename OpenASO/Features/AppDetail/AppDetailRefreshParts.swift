import Foundation
import SwiftData
import SwiftUI

/// Another try of what did not work, and parts of a refresh that do not go through `AppDetailRefreshService`.
extension AppDetailRefreshModel {
    /// Loads only what did not work for these apps.
    func tryAgain(_ appStoreIDs: [Int64], services: AppServices) {
        let failures = appStoreIDs.compactMap { id in problems[id].map { (id: id, problem: $0) } }
        let otherSteps = failures.flatMap { id, problem in
            problem.failedParts.compactMap(\.ownStep).map {
                RefreshJob.Step(appStoreID: id, appName: problem.appName, part: $0)
            }
        }
        startShownJob(of: appStoreIDs, services: services, otherSteps: otherSteps) { modelStore in
            try await modelStore.read { modelContext in
                try failures.flatMap { id, problem in
                    try AppDetailManualRefreshPlan.load(problem.failedParts, ofApp: id, in: modelContext)
                }
            }.map {
                services.refreshRequest(
                    for: $0, workspace: $0.trackIdentityKeys.isEmpty ? .ratings : .keywords, trigger: "manual_retry"
                )
            }
        } work: { [self] step, jobID in
            switch step.part {
            case .popularity: await refreshPopularity(of: step, in: jobID, services: services)
            case .information: await refreshInformation(ofApp: step.appStoreID, in: jobID, services: services)
            case .ranksAndRatings: break
            }
        }
    }

    /// Loads the popularity of all keywords that have none or an old one, after Apple Ads was connected.
    func refreshStalePopularity(services: AppServices) {
        guard let modelStore = services.backgroundModelStore else { return }
        Task {
            let keywordIDs: [String]
            let count: Int
            do {
                let preparation = try await services.keywordMetricsService.prepareStalePopularityRefresh(using: modelStore)
                if preparation.clearedStatusCount > 0 { services.markBackgroundModelStoreChanged() }
                keywordIDs = preparation.trackIdentityKeys
                count = preparation.refreshQueryCount
            } catch {
                showPopularityProblem(ErrorText(error), ofApp: nil)
                return
            }
            guard !keywordIDs.isEmpty else {
                showPopularityProblem(nil, ofApp: nil)
                return
            }
            let step = RefreshJob.Step(appStoreID: 0, appName: "Popularity", keywordCount: count)
            startJob(RefreshJob(.popularity(appName: nil), steps: [step]), priority: nil, services: services) { [self] jobID in
                let progressID = services.refreshProgressStore.beginPopularityRefresh(total: count)
                let problem = await refreshPopularity(keywordIDs, progressID: progressID, services: services)
                guard !Task.isCancelled else { return }
                showPopularityProblem(problem, ofApp: nil)
                if problem != nil { services.refreshProgressStore.update(jobID) { $0.hasFailed = true } }
            }
        }
    }

    private func refreshPopularity(of step: RefreshJob.Step, in jobID: UUID, services: AppServices) async {
        let appStoreID = step.appStoreID
        let keywordIDs = try? await services.backgroundModelStore?.read { modelContext in
            try modelContext.fetch(FetchDescriptor<TrackedAppKeyword>(predicate: #Predicate { $0.appStoreID == appStoreID }))
                .map(\.identityKey)
        }
        guard let keywordIDs, !Task.isCancelled else { return }
        let progressID = services.refreshProgressStore.beginPopularityRefresh(
            appStoreID: appStoreID, appName: step.appName, total: keywordIDs.count
        )
        let problem = await refreshPopularity(keywordIDs, progressID: progressID, services: services)
        guard !Task.isCancelled else { return }
        showPopularityProblem(problem, ofApp: appStoreID)
        if problem != nil { services.refreshProgressStore.update(jobID) { $0.failedAppStoreIDs.insert(appStoreID) } }
    }

    private func refreshInformation(ofApp appStoreID: Int64, in jobID: UUID, services: AppServices) async {
        let result = try? await services.appMetadataRefreshService?.refresh(AppMetadataRefreshRequest(appStoreID: appStoreID))
        guard !Task.isCancelled else { return }
        if let result, result.status != .failed {
            problemStore.clearInformation(ofApp: appStoreID)
            services.markBackgroundModelStoreChanged()
        } else {
            services.refreshProgressStore.update(jobID) { $0.failedAppStoreIDs.insert(appStoreID) }
        }
    }

    /// - Returns: Why some keywords have no popularity. Nil when that is normal.
    private func refreshPopularity(
        _ keywordIDs: [String], progressID: UUID, services: AppServices
    ) async -> ErrorText? {
        guard let modelStore = services.backgroundModelStore else { return nil }
        let store = services.refreshProgressStore
        do {
            let result = try await services.keywordMetricsService.refreshMetricsBatch(for: keywordIDs, using: modelStore) {
                completed, total, failureCount in
                await store.updateStep(
                    .metrics,
                    status: completed < total ? .running : failureCount > 0 ? .failed : .completed,
                    completed: completed, total: total, failureCount: failureCount, refreshID: progressID
                )
            }
            if !result.outcomes.isEmpty { services.markBackgroundModelStoreChanged() }
            let error = result.firstErrorMessage.map(OpenASOError.providerUnavailable)
            store.finish(refreshID: progressID, error: error)
            return error.map { ErrorText($0) }
        } catch {
            guard !Task.isCancelled else {
                store.cancelRefresh(refreshID: progressID)
                return nil
            }
            store.finish(refreshID: progressID, error: .map(error))
            return ErrorText(error)
        }
    }

    private func showPopularityProblem(_ problem: ErrorText?, ofApp appStoreID: Int64?) {
        problemStore.keep(popularityProblem: problem, ofApp: appStoreID)
        if appStoreID == nil { Self.announce(RefreshProblemCard(problems: [:], popularityProblem: problem)) }
    }

    /// The card is not announced itself, because every window shows it.
    static func announce(_ card: RefreshProblemCard?) {
        guard let card else { return }
        AccessibilityNotification.Announcement(card.announcement).post()
    }

    // MARK: - Closing

    func closeProblem(ofApp appStoreID: Int64) {
        problemStore.close(ofApp: appStoreID)
    }

    func closeProblem(ofApp appStoreID: Int64, on page: AppDetailWorkspaceView) {
        problemStore.close(ofApp: appStoreID, on: page)
    }

    // MARK: - Daily refresh

    /// Shows the daily refresh as a job that can be stopped, too.
    func runDaily(
        services: AppServices, _ run: @escaping @Sendable () async -> HeadlessRefreshRunSummary
    ) async -> HeadlessRefreshRunSummary {
        var summary: HeadlessRefreshRunSummary?
        let task = startJob(RefreshJob(.daily), priority: nil, services: services) { _ in
            summary = await run()
        } result: { job in
            guard let summary else { return nil }
            return switch summary.disposition {
            case .cancelled: RefreshJobResult(stopped: job, updatedKeywordCount: 0)
            case .success where summary.plannedAppCount > 0: RefreshJobResult(finishedDailyWithAppCount: summary.plannedAppCount)
            default: nil
            }
        }
        await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
        // The job always sets it.
        return summary!
    }

    /// Reads what the daily refresh has done, also in the background item.
    /// - Parameter isRetry: Whether a person has just tried it again, and wants to hear the result.
    /// - Returns: Whether it runs in the background at the moment.
    @discardableResult
    func readDailyResult(services: AppServices, isRetry: Bool = false) async -> Bool {
        let settings = services.settingsStore
        settings.reloadBackgroundRefreshState()
        let runsHere = services.refreshProgressStore.jobs.contains { $0.kind == .daily }
        let runsElsewhere = runsHere ? false : await services.isDailyRefreshRunningElsewhere()
        let previousTitle = problemStore.dailyProblem?.title
        problemStore.readDailyRecord(lastClaimedAt: settings.lastAutomaticRefreshClaimedAt, isRunning: runsHere || runsElsewhere)
        if let daily = problemStore.dailyProblem, isRetry || daily.title != previousTitle {
            Self.announce(RefreshProblemCard(daily: daily, problems: problems))
        }
        return runsElsewhere
    }
}

private extension AppRefreshPart {
    /// Nil for those that go through `AppDetailRefreshService`.
    var ownStep: RefreshJob.Step.Part? {
        switch self {
        case .popularity: .popularity
        case .information: .information
        case .all, .keywords, .ratings: nil
        }
    }
}
