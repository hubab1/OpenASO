import Foundation

/// Shows a refresh in the sidebar. Another refresh can go first in between, and
/// then this one comes back with the numbers it had.
@MainActor
final class AppDetailRefreshProgress {
    private struct Step {
        let status: AppRefreshStepStatus
        let completed: Int
        let total: Int
        let failureCount: Int
    }

    private let store: AppRefreshProgressStore
    private let request: AppDetailRefreshRequest
    private var refreshID: UUID
    private var phase = AppRefreshPhase.preparing
    private var steps: [AppRefreshStep: Step] = [:]

    init(_ request: AppDetailRefreshRequest, store: AppRefreshProgressStore) {
        self.store = store
        self.request = request
        refreshID = store.beginRefresh(request)
    }

    func updatePhase(_ phase: AppRefreshPhase) {
        self.phase = phase
        store.updatePhase(phase, refreshID: refreshID)
    }

    func updateStep(_ step: AppRefreshStep, status: AppRefreshStepStatus, completed: Int, total: Int, failureCount: Int) {
        steps[step] = Step(status: status, completed: completed, total: total, failureCount: failureCount)
        show(step)
    }

    /// The same for a step that ends when everything is done.
    func updateStep(_ step: AppRefreshStep, completed: Int, total: Int, failureCount: Int) {
        let status: AppRefreshStepStatus = completed < total ? .running : failureCount > 0 ? .failed : .completed
        updateStep(step, status: status, completed: completed, total: total, failureCount: failureCount)
    }

    func skip(_ step: AppRefreshStep) {
        updateStep(step, status: .skipped, completed: 0, total: 0, failureCount: 0)
    }

    func pause() {
        store.queuePendingAppRefresh()
    }

    func resume() {
        store.beginPendingAppRefresh()
        refreshID = store.beginRefresh(request)
        store.updatePhase(phase, refreshID: refreshID)
        steps.keys.forEach(show)
    }

    func stopWhilePaused() {
        store.cancelPendingAppRefresh()
    }

    func finish(error: OpenASOError?) {
        store.finish(refreshID: refreshID, error: error)
    }

    func cancel() {
        store.cancelRefresh(refreshID: refreshID)
    }

    private func show(_ step: AppRefreshStep) {
        guard let progress = steps[step] else { return }
        store.updateStep(
            step, status: progress.status, completed: progress.completed, total: progress.total,
            failureCount: progress.failureCount, refreshID: refreshID
        )
    }
}
