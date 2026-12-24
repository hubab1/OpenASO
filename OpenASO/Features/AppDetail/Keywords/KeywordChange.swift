import Foundation

/// What a keyword did between two checks, as the page counts and lists it.
enum KeywordChange: CaseIterable, Hashable, Sendable {
    case up
    case down
    /// Also when the app was not among the results before and still is not.
    case same
    case droppedOut
    case new
    /// There was only one check, or its rank comes from another list than the
    /// one before, see `RankChange`.
    case unknown

    /// - Parameter checks: In the order of their dates.
    init(_ checks: ArraySlice<KeywordRankingCrawlSummary>) {
        self.init(KeywordMovement(checks), of: checks)
    }

    fileprivate init(_ movement: KeywordMovement?, of checks: ArraySlice<KeywordRankingCrawlSummary>) {
        self = switch movement {
        case .up: .up
        case .down: .down
        case .same: .same
        case .droppedOut: .droppedOut
        case .new: .new
        case nil: checks.count > 1 && checks.allSatisfy { $0.rank == nil } ? .same : .unknown
        }
    }
}

/// Lists the keywords that did the same thing.
struct KeywordChangeFilter: Hashable, Sendable {
    enum Start: Hashable, Sendable {
        case lastCheck
        /// The first check of the chosen period.
        case period
    }

    let change: KeywordChange
    let since: Start
}

/// What a keyword did since the check before the last one, and in the chosen
/// period. A keyword always has both, so that both groups of numbers above the
/// table count the same keywords.
struct KeywordChanges: Equatable, Sendable {
    let sinceLastCheck: KeywordChange
    let inPeriod: KeywordChange

    /// Nil when there is nothing to compare: with fewer than two checks, or
    /// when the app was not among the results.
    /// - Parameters:
    ///   - row: With all checks.
    ///   - rowInPeriod: The same keyword with the checks of the period.
    init?(of row: KeywordWorkspaceRow, inPeriod rowInPeriod: KeywordWorkspaceRow) {
        let lastChecks = row.trendSnapshots.suffix(2)
        guard lastChecks.count == 2,
              !rowInPeriod.trendPoints.isEmpty || lastChecks.contains(where: { $0.rank != nil })
        else { return nil }
        sinceLastCheck = KeywordChange(row.lastMovement, of: lastChecks)
        inPeriod = KeywordChange(rowInPeriod.movement, of: rowInPeriod.trendSnapshots[...])
    }

    func matches(_ filter: KeywordChangeFilter) -> Bool {
        filter.change == (filter.since == .lastCheck ? sinceLastCheck : inPeriod)
    }
}
