import Foundation
import Observation
import os
import Testing
@testable import OpenASO

@MainActor
struct KeywordWorkspaceModelTests {
    private let loads = ControlledLoads()
    private let model: KeywordWorkspaceModel

    init() {
        let loads = loads
        model = KeywordWorkspaceModel(appStoreID: 1) { try await loads.load(previous: $0) }
    }

    // MARK: - Loading

    @Test
    func rowsAreMissingUntilTheFirstLoadIsDone() async {
        #expect(model.rows == nil)
        let load = Task { await model.reload() }
        await loads.waitForRequests(1)
        #expect(model.rows == nil)

        await loads.finish(0, with: [makeKeywordRow("budget", ranks: [4])])
        #expect(await load.value)
        #expect(model.rows?.map(\.currentRank) == [4])
        #expect(model.loadError == nil)
    }

    @Test
    func keywordsStayVisibleWhileTheyAreReadAgain() async {
        await load([makeKeywordRow("budget", ranks: [9, 4])])

        let reload = Task { await model.reload() }
        await loads.waitForRequests(2)
        #expect(model.rows?.first?.trendSnapshots.map(\.rank) == [9, 4])

        await loads.finish(1, with: [makeKeywordRow("budget", ranks: [9, 4, 2])])
        _ = await reload.value
        #expect(model.rows?.first?.trendSnapshots.map(\.rank) == [9, 4, 2])
    }

    @Test
    func eachLoadGetsWhatWasReadBefore() async {
        await load([makeKeywordRow("budget", ranks: [9])])
        await load([makeKeywordRow("budget", ranks: [9, 4])])

        let previous = await loads.previousContents
        #expect(previous.map { $0?.rows.first?.currentRank } == [nil, 9])
    }

    @Test
    func aFailedReloadKeepsTheKeywordsAndReportsTheError() async {
        await load([makeKeywordRow("budget", ranks: [9, 4])])

        let reload = Task { await model.reload() }
        await loads.waitForRequests(2)
        await loads.fail(1, with: LoadError())
        #expect(await !reload.value)
        #expect(model.rows?.first?.trendSnapshots.map(\.rank) == [9, 4])
        #expect(model.loadError != nil)

        await load([makeKeywordRow("budget", ranks: [2])])
        #expect(model.loadError == nil)
    }

    @Test
    func aFailedFirstLoadReportsTheError() async {
        let load = Task { await model.reload() }
        await loads.waitForRequests(1)
        await loads.fail(0, with: LoadError())
        #expect(await !load.value)
        #expect(model.rows == nil)
        #expect(model.loadError != nil)
    }

    @Test
    func anOlderLoadCannotReplaceNewerKeywords() async {
        let stale = Task { await model.reload() }
        await loads.waitForRequests(1)
        let fresh = Task { await model.reload() }
        await loads.waitForRequests(2)

        await loads.finish(1, with: [makeKeywordRow("fresh")])
        _ = await fresh.value
        await loads.finish(0, with: [makeKeywordRow("stale")])
        _ = await stale.value
        #expect(model.rows?.map(\.track.term) == ["fresh"])
    }

    @Test
    func anOlderLoadCannotReportAnErrorOverNewerKeywords() async {
        let stale = Task { await model.reload() }
        await loads.waitForRequests(1)
        await loadNext([makeKeywordRow("fresh")], request: 1)

        await loads.fail(0, with: LoadError())
        _ = await stale.value
        #expect(model.rows?.map(\.track.term) == ["fresh"])
        #expect(model.loadError == nil)
    }

    @Test
    func anOlderLoadCannotHideANewerError() async {
        let older = Task { await model.reload() }
        await loads.waitForRequests(1)
        let newer = Task { await model.reload() }
        await loads.waitForRequests(2)

        await loads.fail(1, with: LoadError())
        _ = await newer.value
        await loads.finish(0, with: [makeKeywordRow("budget")])
        _ = await older.value
        #expect(model.rows?.map(\.track.term) == ["budget"])
        #expect(model.loadError != nil)

        await load([makeKeywordRow("budget")])
        #expect(model.loadError == nil)
    }

    @Test
    func aCancelledLoadIsNotAnError() async {
        let load = Task { await model.reload() }
        await loads.waitForRequests(1)
        await loads.fail(0, with: CancellationError())
        #expect(await !load.value)
        #expect(model.loadError == nil)
    }

    @Test
    func unchangedKeywordsDoNotUpdateTheViews() async {
        let row = makeKeywordRow("budget", ranks: [9, 4])
        await load([row])
        let didChange = OSAllocatedUnfairLock(initialState: false)
        withObservationTracking {
            _ = (model.rows, model.loadError)
            _ = model.page(for: .init())
        } onChange: {
            didChange.withLock { $0 = true }
        }

        await load([row])
        #expect(!didChange.withLock { $0 })
        await load([makeKeywordRow("budget", ranks: [9, 3])])
        #expect(didChange.withLock { $0 })
    }

    @Test
    func unloadedKeywordsAreReadFromTheStart() async {
        await load([makeKeywordRow("budget", ranks: [9, 4])])
        #expect(model.searchCount == 2)
        let running = Task { await model.reload() }
        await loads.waitForRequests(2)

        model.unload()
        #expect(model.rows == nil)
        #expect(model.searchCount == 0)
        await loads.finish(1, with: [makeKeywordRow("budget", ranks: [9, 4])])
        _ = await running.value
        #expect(model.rows == nil)

        await load([makeKeywordRow("budget", ranks: [9, 4])])
        #expect(model.rows?.count == 1)
        #expect(await loads.previousContents.last! == nil)
    }

    @Test
    func unloadedKeywordsLeaveNothingInMemory() async {
        func everythingInMemory() -> String {
            var description = ""
            dump(model, to: &description)
            return description
        }
        await load([makeKeywordRow("budget", ranks: [9, 4])])
        _ = model.page(for: .init())
        #expect(everythingInMemory().contains("budget"))
        model.unload()
        #expect(!everythingInMemory().contains("budget"))
    }

    // MARK: - Editing

    @Test
    func aDeletedKeywordDisappearsBeforeItIsSaved() async throws {
        let rows = [makeKeywordRow("budget"), makeKeywordRow("savings")]
        await load(rows)
        let save = ControlledSave()
        let deletion = Task {
            try await model.save(.deletion([rows[0].id])) { try await save.run() }
        }
        await save.waitUntilStarted()
        #expect(model.rows?.map(\.track.term) == ["savings"])
        #expect(model.pendingDeletions == [rows[0].id])

        // This load began before the deletion was saved, so it still finds the keyword.
        let early = Task { await model.reload() }
        await loads.waitForRequests(2)
        await save.finish()
        await loads.waitForRequests(3)
        #expect(model.pendingDeletions.isEmpty)
        await loads.finish(1, with: rows)
        _ = await early.value
        #expect(model.rows?.map(\.track.term) == ["savings"])

        await loads.finish(2, with: [rows[1]])
        try await deletion.value
        #expect(model.rows?.map(\.track.term) == ["savings"])
    }

    @Test
    func aChangeThatCannotBeSavedIsUndone() async throws {
        let row = makeKeywordRow("budget", notes: "old")
        await load([row])
        let save = ControlledSave()
        let change = Task {
            try await model.save(.notes("new", keywordID: row.id)) { try await save.run() }
        }
        await save.waitUntilStarted()
        #expect(model.rows?.first?.track.notes == "new")

        await save.fail()
        await #expect(throws: LoadError.self) { try await change.value }
        #expect(model.rows?.first?.track.notes == "old")
    }

    /// Until then, windows keep it selected.
    @Test
    func aKeywordThatCannotBeDeletedComesBack() async throws {
        let row = makeKeywordRow("budget")
        await load([row])
        let save = ControlledSave()
        let deletion = Task {
            try await model.save(.deletion([row.id])) { try await save.run() }
        }
        await save.waitUntilStarted()
        #expect(model.rows == [])
        #expect(model.pendingDeletions == [row.id])

        await save.fail()
        await #expect(throws: LoadError.self) { try await deletion.value }
        #expect(model.rows == [row])
        #expect(model.pendingDeletions.isEmpty)
    }

    @Test
    func savedNotesStayWhenTheNextLoadFails() async throws {
        let row = makeKeywordRow("budget", notes: "old")
        await load([row])
        let change = Task {
            try await model.save(.notes("new", keywordID: row.id)) {}
        }
        await loads.waitForRequests(2)
        await loads.fail(1, with: LoadError())
        try await change.value
        #expect(model.rows?.first?.track.notes == "new")

        // Notes that another process saved later win.
        await load([makeKeywordRow("budget", notes: "newer")])
        #expect(model.rows?.first?.track.notes == "newer")
    }

    // MARK: - Page

    @Test
    func newRanksKeepTheChosenOrder() async {
        var rows = (0..<338).map { makeKeywordRow("keyword \($0)", ranks: [$0 + 1], popularity: $0 % 100) }
        await load(rows)
        let options = KeywordWorkspaceOptions(sortOrder: [KeyPathComparator(\.popularitySortValue, order: .reverse)])
        #expect(model.page(for: options).rows.first?.popularitySortValue == 99)

        rows[0] = makeKeywordRow("keyword 0", ranks: [1], popularity: 100)
        await load(rows)
        let page = model.page(for: options)
        #expect(page.rows.first?.id == rows[0].id)
        #expect(page.rows.count == 338)
        #expect(page.rows.map(\.popularitySortValue) == page.rows.map(\.popularitySortValue).sorted(by: >))
    }

    @Test
    func aPageUsesTheCurrentFiltersForKeywordsThatArriveLater() async {
        var options = KeywordWorkspaceOptions()
        options.searchText = "budg"
        #expect(model.page(for: options).rows.isEmpty)
        let load = Task { await model.reload() }
        await loads.waitForRequests(1)
        options.searchText = "sav"
        await loads.finish(0, with: [makeKeywordRow("budget"), makeKeywordRow("savings")])
        _ = await load.value

        #expect(model.page(for: options).rows.map(\.row.track.term) == ["savings"])
        options.searchText = ""
        #expect(model.page(for: options).rows.count == 2)
    }

    /// A window can stay open for days without any new search.
    @Test
    func aSearchLeavesTheDateRangeWhenItGetsTooOld() async throws {
        let now = Date.now
        let cutoff = try #require(TrendDateRange.last7Days.cutoffDate(relativeTo: now, calendar: .current))
        await load([makeKeywordRow("budget", ranks: [9, 4], latestSearch: cutoff.addingTimeInterval(86_400 + 60))])
        var options = KeywordWorkspaceOptions()
        options.state.selectedDateRange = .last7Days
        func ranks(after seconds: TimeInterval) -> [Int?]? {
            model.page(for: options, now: now.addingTimeInterval(seconds)).rows.first?.row.trendSnapshots.map(\.rank)
        }
        #expect(ranks(after: 0) == [9, 4])
        #expect(ranks(after: 120) == [4])
    }

    // MARK: - Helpers

    private func load(_ rows: [KeywordWorkspaceRow]) async {
        await loadNext(rows, request: await loads.previousContents.count)
    }

    private func loadNext(_ rows: [KeywordWorkspaceRow], request: Int) async {
        let load = Task { await model.reload() }
        await loads.waitForRequests(request + 1)
        await loads.finish(request, with: rows)
        _ = await load.value
    }
}

private struct LoadError: Error {}

/// Loads that end when the test says so.
private actor ControlledLoads {
    private(set) var previousContents: [KeywordWorkspaceContent?] = []
    private var requests: [CheckedContinuation<KeywordWorkspaceContent, any Error>] = []
    private var waiters: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []

    func load(previous: KeywordWorkspaceContent?) async throws -> KeywordWorkspaceContent {
        try await withCheckedThrowingContinuation { continuation in
            previousContents.append(previous)
            requests.append(continuation)
            for waiter in waiters where waiter.count <= requests.count { waiter.continuation.resume() }
            waiters.removeAll { $0.count <= requests.count }
        }
    }

    func waitForRequests(_ count: Int) async {
        guard requests.count < count else { return }
        await withCheckedContinuation { waiters.append((count, $0)) }
    }

    func finish(_ index: Int, with rows: [KeywordWorkspaceRow]) {
        requests[index].resume(returning: KeywordWorkspaceContent(rows: rows))
    }

    func fail(_ index: Int, with error: any Error) {
        requests[index].resume(throwing: error)
    }
}

/// A save that ends when the test says so.
private actor ControlledSave {
    private var save: CheckedContinuation<Void, any Error>?
    private var waiter: CheckedContinuation<Void, Never>?

    func run() async throws {
        try await withCheckedThrowingContinuation {
            save = $0
            waiter?.resume()
            waiter = nil
        }
    }

    func waitUntilStarted() async {
        guard save == nil else { return }
        await withCheckedContinuation { waiter = $0 }
    }

    func finish() { save?.resume() }

    func fail() { save?.resume(throwing: LoadError()) }
}
