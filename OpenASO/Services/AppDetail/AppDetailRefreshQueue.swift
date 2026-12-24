import Foundation

/// What a refresh is about decides who goes first.
enum AppDetailRefreshPriority: Int, Comparable, Sendable {
    /// Only ranks and popularity. Somebody waits for the first rank of a new keyword.
    case keywords
    /// One app in a few countries.
    case fewCountries
    /// Many countries or several apps, which takes minutes.
    case manyCountries

    static func < (left: Self, right: Self) -> Bool { left.rawValue < right.rawValue }
}

/// Runs one refresh at a time. A long one lets the more important ones in
/// between two countries and goes on afterwards.
actor AppDetailRefreshQueue {
    struct Job: Sendable {
        let id = UUID()
        let priority: AppDetailRefreshPriority
    }

    private struct Waiter {
        let job: Job
        /// The place in the order of arrival. A job that makes way keeps it.
        let number: Int
        let continuation: CheckedContinuation<Void, any Error>
    }

    private var active: Job?
    private var waiters: [Waiter] = []
    private var numbers: [UUID: Int] = [:]
    private var lastNumber = 0

    var waitingCount: Int { waiters.count }

    func acquire(_ job: Job) async throws {
        try Task.checkCancellation()
        lastNumber += 1
        numbers[job.id] = lastNumber
        guard active != nil else {
            active = job
            return
        }
        try await wait(job)
    }

    /// Whether a more important refresh waits for this one to make way.
    func shouldMakeWay(_ job: Job) -> Bool {
        active?.id == job.id && waiters.contains { $0.job.priority < job.priority }
    }

    /// Lets the more important ones go first and returns when it is this job's turn again.
    func makeWay(_ job: Job) async throws {
        guard shouldMakeWay(job) else { return }
        startNext()
        try await wait(job)
    }

    /// Does nothing for a job that was stopped while it had made way.
    func release(_ job: Job) {
        numbers[job.id] = nil
        if active?.id == job.id { startNext() }
    }

    private func startNext() {
        let next = waiters.indices.min {
            (waiters[$0].job.priority, waiters[$0].number) < (waiters[$1].job.priority, waiters[$1].number)
        }
        guard let next else {
            active = nil
            return
        }
        let waiter = waiters.remove(at: next)
        active = waiter.job
        waiter.continuation.resume()
    }

    private func wait(_ job: Job) async throws {
        let number = numbers[job.id] ?? 0
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                guard !Task.isCancelled else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                waiters.append(Waiter(job: job, number: number, continuation: continuation))
            }
        } onCancel: {
            Task { await self.stopWaiting(job) }
        }
    }

    private func stopWaiting(_ job: Job) {
        guard let index = waiters.firstIndex(where: { $0.job.id == job.id }) else { return }
        waiters.remove(at: index).continuation.resume(throwing: CancellationError())
    }
}
