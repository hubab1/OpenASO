import Foundation
import Observation

enum AppRefreshProgressScope {
    @TaskLocal static var refreshID: UUID?
}

enum AppRefreshPhase: Sendable {
    case preparing
    case refreshingKeywords
    case refreshingMetrics
    case refreshingRatings
    case refreshingReviews
    case finishing
    case completed
    case failed

    var isRunning: Bool {
        self != .completed && self != .failed
    }
}

enum AppRefreshStep: Sendable {
    case keywords
    case metrics
    case ratings
    case reviews
}

enum AppRefreshStepStatus: Sendable {
    case pending
    case running
    case completed
    case skipped
    case failed
}

struct AppRefreshStepProgress: Sendable {
    var status: AppRefreshStepStatus
    var completed: Int
    var total: Int
    var failureCount: Int

    static func pending(total: Int) -> AppRefreshStepProgress {
        AppRefreshStepProgress(status: total > 0 ? .pending : .skipped, completed: 0, total: total, failureCount: 0)
    }
}

struct AppRefreshProgress: Identifiable, Sendable {
    let id: UUID
    /// The card that shows it.
    let jobID: UUID?
    let appStoreID: Int64
    let appName: String
    let trigger: String
    let startedAt: Date

    var phase: AppRefreshPhase
    var keywordProgress: AppRefreshStepProgress
    var metricsProgress: AppRefreshStepProgress
    var ratingsProgress: AppRefreshStepProgress
    var reviewsProgress: AppRefreshStepProgress
    var completedAt: Date?
    var errorMessage: String?

    var completedUnits: Int {
        keywordProgress.completed + metricsProgress.completed + ratingsProgress.completed + reviewsProgress.completed
    }

    var totalUnits: Int {
        keywordProgress.total + metricsProgress.total + ratingsProgress.total + reviewsProgress.total
    }

    fileprivate var checkedAppID: Int64? {
        phase.isRunning && [.pending, .running].contains(keywordProgress.status) ? appStoreID : nil
    }
}

/// The refreshes that run or wait, and what they have done.
///
/// The numbers change many times a second. Only the small views that show them read
/// `activeRefresh` and `fraction`.
@MainActor
@Observable
final class AppRefreshProgressStore: Sendable {
    /// Changes with every step. Views that only need to know whether a refresh
    /// runs should read `isRefreshRunning`.
    private(set) var activeRefresh: AppRefreshProgress? {
        didSet {
            let isRunning = activeRefresh?.phase.isRunning == true
            if isRunning != isRefreshRunning { isRefreshRunning = isRunning }
            let checkedAppID = activeRefresh?.checkedAppID
            if checkedAppID != self.checkedAppID { self.checkedAppID = checkedAppID }
            if let jobID = activeRefresh?.jobID, jobID != activeJobID { activeJobID = jobID }
            updateFraction()
        }
    }
    private(set) var isRefreshRunning = false
    /// The app whose ranks are being fetched. Changes less often than `activeRefresh`.
    private(set) var checkedAppID: Int64?
    private(set) var pendingAppRefreshCount = 0

    /// In the order in which people started them.
    private(set) var jobs: [RefreshJob] = [] {
        didSet { if hasJobs == jobs.isEmpty { hasJobs = !jobs.isEmpty } }
    }
    /// Changes less often than `jobs`.
    private(set) var hasJobs = false
    /// What the last job has done, for a few seconds.
    private(set) var result: RefreshJobResult?
    /// How much of `currentJob` is done. Never goes back, although the number of steps can grow.
    private(set) var fraction: Double?

    private var activeJobID: UUID?
    @ObservationIgnored private var fractionJobID: UUID?
    @ObservationIgnored private var stoppedResult: RefreshJobResult?
    @ObservationIgnored private let resultTimer = ResultTimer()

    @ObservationIgnored
    private var clearTask: Task<Void, Never>?

    /// The job whose requests are being sent. A more important one can go first in between.
    var currentJob: RefreshJob? {
        jobs.first { $0.id == activeJobID } ?? jobs.first
    }

    var waitingJobs: [RefreshJob] {
        let currentID = currentJob?.id
        return jobs.filter { $0.id != currentID }
    }

    // MARK: - Jobs

    func begin(_ job: RefreshJob) {
        resultTimer.stop()
        result = nil
        stoppedResult = nil
        jobs.append(job)
        updateFraction()
    }

    func update(_ jobID: UUID, _ change: (inout RefreshJob) -> Void) {
        guard let index = jobs.firstIndex(where: { $0.id == jobID }) else { return }
        change(&jobs[index])
        updateFraction()
    }

    /// Takes the card away, or shows for a few seconds what was done.
    func end(_ jobID: UUID, result: RefreshJobResult?) {
        jobs.removeAll { $0.id == jobID }
        if activeJobID == jobID { activeJobID = nil }
        updateFraction()
        // "Stop" ends all jobs, and the running one first. Those that only waited have nothing to say.
        if result?.wasStopped == true, stoppedResult == nil { stoppedResult = result }
        guard jobs.isEmpty else { return }
        let shownResult = stoppedResult ?? result
        stoppedResult = nil
        guard let shownResult else { return }
        self.result = shownResult
        resultTimer.start { [weak self] in self?.result = nil }
    }

    func closeResult() {
        resultTimer.stop()
        result = nil
    }

    /// Keeps the result as long as the pointer is over it.
    func holdResult(_ isHeld: Bool) {
        resultTimer.hold(isHeld)
    }

    /// How far the daily refresh is, which plans its apps itself.
    func showDaily(_ snapshot: HeadlessRefreshSnapshot) {
        guard let activeRun = snapshot.activeRun, let job = jobs.first(where: { $0.kind == .daily }) else { return }
        update(job.id) { $0.daily = activeRun }
    }

    private func updateFraction() {
        let job = currentJob
        let isSameJob = job?.id == fractionJobID
        fractionJobID = job?.id
        let newFraction = job?.fraction(activeRefresh)
        let shownFraction = isSameJob ? [fraction, newFraction].compactMap(\.self).max() : newFraction
        if shownFraction != fraction { fraction = shownFraction }
    }

    // MARK: - Progress

    func queuePendingAppRefresh() {
        pendingAppRefreshCount += 1
    }

    func beginPendingAppRefresh() {
        pendingAppRefreshCount = max(0, pendingAppRefreshCount - 1)
    }

    func cancelPendingAppRefresh() {
        pendingAppRefreshCount = max(0, pendingAppRefreshCount - 1)
    }

    @discardableResult
    func beginRefresh(_ request: AppDetailRefreshRequest) -> UUID {
        clearTask?.cancel()
        clearTask = nil

        let refreshID = UUID()
        let storefrontCount = request.storefrontSelection.codes.count
        let usesAppStoreConnectReviews = request.appStoreConnectCredentials.isComplete
            && request.app.bundleID?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        activeRefresh = AppRefreshProgress(
            id: refreshID,
            jobID: RefreshJob.currentID,
            appStoreID: request.app.appStoreID,
            appName: request.app.name,
            trigger: request.trigger,
            startedAt: .now,
            phase: .preparing,
            keywordProgress: .pending(total: request.refreshKeywords ? request.trackIdentityKeys.count : 0),
            metricsProgress: .pending(total: request.refreshMetrics ? request.trackIdentityKeys.count : 0),
            ratingsProgress: .pending(total: request.refreshRatings ? storefrontCount : 0),
            reviewsProgress: .pending(total: request.refreshReviews ? (usesAppStoreConnectReviews ? 1 : storefrontCount) : 0),
            completedAt: nil,
            errorMessage: nil
        )
        return refreshID
    }

    /// Popularity alone does not wait for other refreshes. While one of them runs, the card keeps showing that one.
    func beginPopularityRefresh(appStoreID: Int64 = 0, appName: String = "", total: Int) -> UUID {
        let refreshID = UUID()
        guard !isRefreshRunning else { return refreshID }
        clearTask?.cancel()
        clearTask = nil

        activeRefresh = AppRefreshProgress(
            id: refreshID,
            jobID: RefreshJob.currentID,
            appStoreID: appStoreID,
            appName: appName,
            trigger: "apple_ads_connection",
            startedAt: .now,
            phase: .refreshingMetrics,
            keywordProgress: .pending(total: 0),
            metricsProgress: .pending(total: total),
            ratingsProgress: .pending(total: 0),
            reviewsProgress: .pending(total: 0),
            completedAt: nil,
            errorMessage: nil
        )
        return refreshID
    }

    func updatePhase(
        _ phase: AppRefreshPhase,
        refreshID: UUID? = AppRefreshProgressScope.refreshID
    ) {
        guard var refresh = activeRefresh else { return }
        guard let refreshID, refresh.id == refreshID else { return }
        refresh.phase = phase
        activeRefresh = refresh
    }

    func updateStep(
        _ step: AppRefreshStep,
        status: AppRefreshStepStatus,
        completed: Int,
        total: Int,
        failureCount: Int,
        refreshID: UUID? = AppRefreshProgressScope.refreshID
    ) {
        guard var refresh = activeRefresh else { return }
        guard let refreshID, refresh.id == refreshID else { return }
        let progress = AppRefreshStepProgress(
            status: status,
            completed: max(0, min(completed, total)),
            total: max(0, total),
            failureCount: max(0, failureCount)
        )
        switch step {
        case .keywords:
            refresh.keywordProgress = progress
        case .metrics:
            refresh.metricsProgress = progress
        case .ratings:
            refresh.ratingsProgress = progress
        case .reviews:
            refresh.reviewsProgress = progress
        }
        activeRefresh = refresh
    }

    func finish(refreshID: UUID, error: OpenASOError?) {
        guard var refresh = activeRefresh else { return }
        guard refresh.id == refreshID else { return }
        refresh.phase = error == nil ? .completed : .failed
        refresh.completedAt = .now
        refresh.errorMessage = error?.localizedDescription
        refresh.keywordProgress = finalized(refresh.keywordProgress)
        refresh.metricsProgress = finalized(refresh.metricsProgress)
        refresh.ratingsProgress = finalized(refresh.ratingsProgress)
        refresh.reviewsProgress = finalized(refresh.reviewsProgress)
        activeRefresh = refresh
        scheduleClear(refreshID: refresh.id)
    }

    func cancelRefresh(refreshID: UUID) {
        guard activeRefresh?.id == refreshID else { return }
        clearTask?.cancel()
        clearTask = nil
        activeRefresh = nil
    }

    private func finalized(_ progress: AppRefreshStepProgress) -> AppRefreshStepProgress {
        guard progress.total > 0 else {
            return AppRefreshStepProgress(status: .skipped, completed: 0, total: 0, failureCount: progress.failureCount)
        }
        if progress.failureCount > 0 {
            return AppRefreshStepProgress(
                status: progress.completed >= progress.total ? .failed : progress.status,
                completed: progress.completed,
                total: progress.total,
                failureCount: progress.failureCount
            )
        }
        return AppRefreshStepProgress(
            status: .completed,
            completed: progress.total,
            total: progress.total,
            failureCount: 0
        )
    }

    private func scheduleClear(refreshID: UUID) {
        clearTask?.cancel()
        clearTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1_500))
            await MainActor.run {
                guard self?.activeRefresh?.id == refreshID else { return }
                self?.activeRefresh = nil
                self?.clearTask = nil
            }
        }
    }
}
