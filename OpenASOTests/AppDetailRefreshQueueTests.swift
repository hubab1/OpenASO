import Testing
@testable import OpenASO

@MainActor
struct AppDetailRefreshQueueTests {
    private let queue = AppDetailRefreshQueue()
    private let order = Order()

    /// Collects who had a turn.
    private actor Order {
        private(set) var names: [String] = []
        func add(_ name: String) { names.append(name) }
    }

    /// Starts a job that ends at once when it has its turn.
    private func run(_ name: String, _ priority: AppDetailRefreshPriority) -> Task<Void, any Error> {
        Task {
            let job = AppDetailRefreshQueue.Job(priority: priority)
            do {
                try await queue.acquire(job)
                await order.add(name)
                await queue.release(job)
            } catch {
                await queue.release(job)
                throw error
            }
        }
    }

    private func waitUntilWaiting(_ count: Int) async throws {
        for _ in 0..<2_000 {
            if await queue.waitingCount == count { return }
            try await Task.sleep(for: .milliseconds(2))
        }
        Issue.record("\(await queue.waitingCount) jobs wait instead of \(count).")
    }

    @Test
    func keywordsGoBeforeEveryOtherWaitingRefresh() async throws {
        let first = AppDetailRefreshQueue.Job(priority: .fewCountries)
        try await queue.acquire(first)
        var tasks: [Task<Void, any Error>] = []
        for (name, priority) in [
            ("many 1", AppDetailRefreshPriority.manyCountries), ("few 1", .fewCountries), ("many 2", .manyCountries),
            ("keywords 1", .keywords), ("few 2", .fewCountries), ("keywords 2", .keywords),
        ] {
            tasks.append(run(name, priority))
            try await waitUntilWaiting(tasks.count)
        }
        await queue.release(first)
        for task in tasks { try await task.value }
        #expect(await order.names == ["keywords 1", "keywords 2", "few 1", "few 2", "many 1", "many 2"])
    }

    @Test
    func aLongRefreshMakesWayAndGoesOnBeforeLaterOnes() async throws {
        let long = AppDetailRefreshQueue.Job(priority: .manyCountries)
        try await queue.acquire(long)
        #expect(await !queue.shouldMakeWay(long))
        let laterLong = run("later long", .manyCountries)
        try await waitUntilWaiting(1)
        #expect(await !queue.shouldMakeWay(long))
        let keywords = run("keywords", .keywords)
        try await waitUntilWaiting(2)
        #expect(await queue.shouldMakeWay(long))

        try await queue.makeWay(long)
        #expect(await order.names == ["keywords"])
        await queue.release(long)
        try await laterLong.value
        try await keywords.value
        #expect(await order.names == ["keywords", "later long"])
    }

    @Test
    func aRefreshThatIsStoppedWhileItMadeWayBlocksNobody() async throws {
        let queue = queue
        let long = AppDetailRefreshQueue.Job(priority: .manyCountries)
        let keywords = AppDetailRefreshQueue.Job(priority: .keywords)
        try await queue.acquire(long)
        let waiting = Task { try await queue.acquire(keywords) }
        try await waitUntilWaiting(1)
        let paused = Task {
            do { try await queue.makeWay(long) } catch {
                await queue.release(long)
                throw error
            }
        }
        try await waiting.value
        try await waitUntilWaiting(1)
        paused.cancel()
        await #expect(throws: CancellationError.self) { try await paused.value }
        #expect(await queue.waitingCount == 0)

        // The keywords still have their turn.
        let next = run("next", .keywords)
        try await waitUntilWaiting(1)
        #expect(await order.names.isEmpty)
        await queue.release(keywords)
        try await next.value
        #expect(await order.names == ["next"])
    }

    @Test
    func whatARefreshIsAboutDecidesItsPlace() {
        #expect(AppDetailRefreshPriority.keywords < .fewCountries)
        #expect(AppDetailRefreshPriority.fewCountries < .manyCountries)
    }
}
