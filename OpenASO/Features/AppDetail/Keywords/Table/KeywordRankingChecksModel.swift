import Foundation
import Observation

/// The saved checks of a keyword and the one that is shown. It can also check the keyword again.
@MainActor
@Observable
final class KeywordRankingChecksModel {
    struct Source {
        /// Reads the saved checks in any order.
        let load: @MainActor () async throws -> [KeywordRankingCrawlSummary]
        /// Asks the App Store and saves the answer.
        let check: @MainActor () async throws -> Void
    }

    /// The newest first. Nil until they are read from the store.
    private(set) var checks: [KeywordRankingCrawlSummary]?
    /// Nil while the newest check is shown.
    private(set) var olderCheck: KeywordRankingCrawlSummary?
    private(set) var isChecking = false
    private(set) var error: ErrorText?

    /// What the keyword table showed when the sheet opened.
    @ObservationIgnored private let knownCheck: KeywordRankingCrawlSummary?
    @ObservationIgnored private var hasOpened = false
    @ObservationIgnored private var checkTask: Task<Void, Never>?

    init(knownCheck: KeywordRankingCrawlSummary? = nil) {
        self.knownCheck = knownCheck
        checks = knownCheck.map { [$0] }
    }

    var newest: KeywordRankingCrawlSummary? { checks?.first }
    var shown: KeywordRankingCrawlSummary? { olderCheck ?? newest }

    /// Reads the saved checks. When the sheet opens for a keyword without one, it checks the keyword right away.
    func load(from source: Source) async {
        await readChecks(from: source)
        guard !Task.isCancelled, !hasOpened else { return }
        hasOpened = true
        if checks?.isEmpty == true { check(with: source) }
    }

    /// - Parameter id: Of a saved check.
    func show(checkWithID id: String) {
        olderCheck = id == newest?.id ? nil : checks?.first { $0.id == id }
    }

    func showNewest() {
        olderCheck = nil
    }

    func check(with source: Source) {
        guard !isChecking else { return }
        isChecking = true
        error = nil
        checkTask = Task {
            do {
                try await source.check()
                await readChecks(from: source)
                olderCheck = nil
            } catch {
                if !Task.isCancelled, !(error is CancellationError) { self.error = ErrorText(error) }
            }
            isChecking = false
        }
    }

    func stopChecking() {
        checkTask?.cancel()
    }

    func closeError() {
        error = nil
    }

    private func readChecks(from source: Source) async {
        do {
            let saved = try await source.load()
            // The known check is not among them when its list was saved for one app only.
            let known = knownCheck.map { known in saved.contains { $0.id == known.id } ? [] : [known] } ?? []
            checks = (saved + known).sorted { $0.searchedAt > $1.searchedAt }
        } catch {
            if !Task.isCancelled, !(error is CancellationError) { self.error = ErrorText(error) }
        }
    }
}
