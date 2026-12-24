import Observation

@Observable
@MainActor
final class KeywordRankingListModel {
    enum State: Sendable {
        case idle
        case loading(previous: KeywordRankingListLoader.Snapshot?)
        case loaded(KeywordRankingListLoader.Snapshot)
        case failed(ErrorText, previous: KeywordRankingListLoader.Snapshot?)
    }

    struct RequestID: Hashable, Sendable {
        let loadID: KeywordRankingListLoader.LoadID
        let tryCount: Int
        /// Grows when the App Store info of an app was refreshed.
        let infoRefreshCount: UInt64
    }

    private(set) var state: State = .idle
    @ObservationIgnored private var requestGeneration = 0

    var snapshot: KeywordRankingListLoader.Snapshot? {
        switch state {
        case .idle:
            nil
        case .loading(let previous), .failed(_, let previous):
            previous
        case .loaded(let snapshot):
            snapshot
        }
    }

    var error: ErrorText? {
        guard case let .failed(error, _) = state else { return nil }
        return error
    }

    var isLoading: Bool {
        guard case .loading = state else { return false }
        return true
    }

    var includesScreenshots: Bool {
        snapshot?.includesScreenshots == true
    }

    func load(
        request: KeywordRankingListLoader.LoadID,
        using dataSource: KeywordRankingListDataSource
    ) async {
        guard !Task.isCancelled else { return }

        requestGeneration &+= 1
        let generation = requestGeneration
        let previous = snapshot
        state = .loading(previous: previous)

        do {
            let snapshot = try await dataSource.load(
                crawlKey: request.crawlKey,
                storefrontCode: request.storefrontCode,
                includesScreenshots: request.includesScreenshots
            )
            try Task.checkCancellation()
            guard generation == requestGeneration else { return }
            state = .loaded(snapshot)
        } catch is CancellationError {
            guard generation == requestGeneration else { return }
            restore(previous)
        } catch {
            guard generation == requestGeneration else { return }
            guard !Task.isCancelled else {
                restore(previous)
                return
            }
            // The apps of another check would be wrong under the date of this one.
            state = .failed(ErrorText(error), previous: previous?.crawlKey == request.crawlKey ? previous : nil)
        }
    }

    private func restore(_ previous: KeywordRankingListLoader.Snapshot?) {
        if let previous {
            state = .loaded(previous)
        } else {
            state = .idle
        }
    }
}
