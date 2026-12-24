import Foundation
import Observation

/// Gets checks and popularity for the keywords of one project until all are
/// done or someone stops it. Keywords that come in meanwhile join the refresh.
///
/// It does not depend on the page, so it goes on while another page is open.
@MainActor
@Observable
final class KeywordResearchRefresher {
    struct Dependencies: Sendable {
        /// Asks the App Store which apps rank for a keyword and saves them.
        let check: @Sendable (KeywordResearchKeywordSnapshot) async throws -> Void
        /// Asks Apple Ads how popular keywords are and saves it.
        let fetchPopularity: @Sendable (
            [KeywordResearchKeywordSnapshot],
            KeywordResearchMetricsRefreshPolicy
        ) async throws -> [KeywordResearchMetricsOutcome]
    }

    /// As many as in the refresh of a tracked app.
    static let concurrentChecks = 4

    private(set) var isRunning = false
    /// What happens to the check of a keyword at the moment, by its ID.
    private(set) var checkStates: [UUID: KeywordResearchKeywordRow.CheckState] = [:]
    /// Keywords whose popularity is on its way.
    private(set) var popularityIDs: Set<UUID> = []
    /// Why a keyword has no popularity although Apple Ads was asked for it.
    private(set) var popularityNotes: [UUID: String] = [:]
    private(set) var failure = KeywordResearchRefreshFailure()

    private var finishedChecks = 0
    private var totalChecks = 0

    /// Called for keywords that have new saved results.
    @ObservationIgnored var onSave: @MainActor ([KeywordResearchKeywordSnapshot]) async -> Void = { _ in }
    /// Called when one of the states above has changed.
    @ObservationIgnored var onStateChange: () -> Void = {}
    /// Called at the end of a refresh that saved something.
    @ObservationIgnored var onFinish: () -> Void = {}

    @ObservationIgnored private let dependencies: Dependencies
    @ObservationIgnored private var waitingChecks: [KeywordResearchKeywordSnapshot] = []
    @ObservationIgnored private var waitingPopularity: [PopularityRequest] = []
    @ObservationIgnored private var checkTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var popularityTask: Task<Void, Never>?
    @ObservationIgnored private var hasSaved = false

    private struct PopularityRequest {
        var keywords: [KeywordResearchKeywordSnapshot]
        let policy: KeywordResearchMetricsRefreshPolicy
    }

    init(dependencies: Dependencies) {
        self.dependencies = dependencies
    }

    /// "Checking 7 of 20", and what it still waits for after the last check.
    var progressText: String {
        finishedChecks < totalChecks
            ? "Checking \((finishedChecks + 1).formatted()) of \(totalChecks.formatted())"
            : "Getting popularity"
    }

    /// - Parameter policy: Whether popularity from the last seven days is good enough.
    func start(
        checks: [KeywordResearchKeywordSnapshot],
        popularity: [KeywordResearchKeywordSnapshot],
        policy: KeywordResearchMetricsRefreshPolicy
    ) {
        let checks = checks.filter { checkTasks[$0.id] == nil && checkStates[$0.id] != .waiting }
        let popularity = popularity.filter { !popularityIDs.contains($0.id) }
        guard !checks.isEmpty || !popularity.isEmpty else { return }

        if !isRunning {
            isRunning = true
            finishedChecks = 0
            totalChecks = 0
            hasSaved = false
            failure = KeywordResearchRefreshFailure()
        }
        failure.forget(checks: Set(checks.map(\.id)), popularity: Set(popularity.map(\.id)))

        totalChecks += checks.count
        waitingChecks += checks
        for keyword in checks {
            checkStates[keyword.id] = .waiting
        }

        // One request for each country, so that its values appear as soon as they are there.
        popularityIDs.formUnion(popularity.map(\.id))
        let byCountry = Dictionary(grouping: popularity, by: \.storefront)
        waitingPopularity += byCountry.sorted { $0.key < $1.key }.map {
            PopularityRequest(keywords: $0.value, policy: policy)
        }
        startNext()
    }

    /// Ends the refresh. Everything that is saved already stays.
    func stop() {
        guard isRunning else { return }
        for task in checkTasks.values { task.cancel() }
        checkTasks = [:]
        popularityTask?.cancel()
        popularityTask = nil
        checkStates = checkStates.filter { $0.value.isFailure }
        finish()
    }

    /// Leaves out keywords that are no longer in the project.
    func forget(_ ids: Set<UUID>) {
        for id in ids {
            checkTasks.removeValue(forKey: id)?.cancel()
            popularityNotes[id] = nil
            if let state = checkStates.removeValue(forKey: id), !state.isFailure {
                totalChecks -= 1
            }
        }
        waitingChecks.removeAll { ids.contains($0.id) }
        for index in waitingPopularity.indices {
            waitingPopularity[index].keywords.removeAll { ids.contains($0.id) }
        }
        waitingPopularity.removeAll { $0.keywords.isEmpty }
        popularityIDs.subtract(ids)
        failure.forget(checks: ids, popularity: ids)
        if isRunning { startNext() }
    }

    func closeFailure() {
        failure = KeywordResearchRefreshFailure()
    }

    // MARK: Queue

    private func startNext() {
        while checkTasks.count < Self.concurrentChecks, !waitingChecks.isEmpty {
            let keyword = waitingChecks.removeFirst()
            checkStates[keyword.id] = .checking
            checkTasks[keyword.id] = Task { [weak self] in await self?.check(keyword) }
        }
        if popularityTask == nil, !waitingPopularity.isEmpty {
            let request = waitingPopularity.removeFirst()
            popularityTask = Task { [weak self] in await self?.fetchPopularity(request) }
        }
        if checkTasks.isEmpty, popularityTask == nil {
            finish()
        } else {
            onStateChange()
        }
    }

    private func finish() {
        waitingChecks = []
        waitingPopularity = []
        popularityIDs = []
        isRunning = false
        onStateChange()
        if hasSaved { onFinish() }
    }

    private func check(_ keyword: KeywordResearchKeywordSnapshot) async {
        var state: KeywordResearchKeywordRow.CheckState?
        do {
            try await dependencies.check(keyword)
            await didSave([keyword])
        } catch {
            guard !Task.isCancelled else { return }
            if !Self.meansGone(error) {
                state = .failed(ErrorText.research(error).message)
                failure.add(error, check: keyword)
            }
        }
        // After "Stop" this check no longer counts.
        guard !Task.isCancelled else { return }
        checkTasks[keyword.id] = nil
        checkStates[keyword.id] = state
        finishedChecks += 1
        if let reason = failure.reasonToEndChecks { skipWaitingChecks(because: reason) }
        startNext()
    }

    /// They count as failed, so that every row without a new check says so.
    private func skipWaitingChecks(because reason: String) {
        failure.addSkipped(checks: waitingChecks)
        for keyword in waitingChecks {
            checkStates[keyword.id] = .failed(reason)
        }
        totalChecks -= waitingChecks.count
        waitingChecks = []
    }

    private func fetchPopularity(_ request: PopularityRequest) async {
        do {
            let outcomes = try await dependencies.fetchPopularity(request.keywords, request.policy)
            if outcomes.contains(where: { $0.disposition == .refreshed }) {
                await didSave(request.keywords)
            }
            guard !Task.isCancelled else { return }
            note(outcomes, for: stillWanted(request))
        } catch {
            guard !Task.isCancelled else { return }
            if !Self.meansGone(error) { failure.add(error, popularity: stillWanted(request)) }
        }
        popularityTask = nil
        popularityIDs.subtract(request.keywords.map(\.id))
        if failure.endsPopularity {
            failure.addSkipped(popularity: waitingPopularity.flatMap(\.keywords))
            waitingPopularity = []
        }
        startNext()
    }

    /// The keywords of a request without those that were removed meanwhile.
    private func stillWanted(_ request: PopularityRequest) -> [KeywordResearchKeywordSnapshot] {
        request.keywords.filter { popularityIDs.contains($0.id) }
    }

    private func note(
        _ outcomes: [KeywordResearchMetricsOutcome],
        for keywords: [KeywordResearchKeywordSnapshot]
    ) {
        let outcomes = Dictionary(uniqueKeysWithValues: outcomes.map { ($0.keywordGeneration, $0) })
        for keyword in keywords {
            guard let outcome = outcomes[keyword.generation] else { continue }
            popularityNotes[keyword.id] = switch (outcome.disposition, outcome.issue?.code) {
            case (.notFound, _): "Apple Ads didn't send popularity for this keyword. The next refresh asks again."
            case (_, .unsupportedStorefront): outcome.issue?.message
            default: nil
            }
            if let issue = outcome.issue {
                failure.add(issue, popularity: keyword)
            }
        }
    }

    private func didSave(_ keywords: [KeywordResearchKeywordSnapshot]) async {
        hasSaved = true
        await onSave(keywords)
        // A check can come to its end after someone has stopped the refresh.
        if !isRunning { onFinish() }
    }

    /// Whether the keyword or its project was removed meanwhile, for example in another window.
    private static func meansGone(_ error: any Error) -> Bool {
        error is KeywordResearchProjectStoreError
    }
}

extension KeywordResearchKeywordRow.CheckState {
    var isFailure: Bool {
        if case .failed = self { true } else { false }
    }
}
