import Foundation

/// What a keyword did from one check to a later one.
enum KeywordMovement: Hashable, Sendable {
    /// The number of places. It is nil when the app moved for certain, but
    /// nobody can tell how far, see `RankChange`.
    case up(Int?)
    case down(Int?)
    case same
    /// The app was among the results and is not any more. With its last rank.
    case droppedOut(from: Int)
    /// The app is among the results and was not before.
    case new

    /// What happened over a period. Nil when there is nothing to compare.
    /// - Parameter checks: In the order of their dates.
    init?(_ checks: some BidirectionalCollection<KeywordRankingCrawlSummary>) {
        guard let last = checks.last, checks.count > 1 else { return nil }
        guard last.rank != nil else {
            guard let lastRank = checks.last(where: { $0.rank != nil })?.rank else { return nil }
            self = .droppedOut(from: lastRank)
            return
        }
        guard checks.first?.rank != nil else {
            self = .new
            return
        }
        switch RankChange.over(checks.lazy.map { CheckedRank(rank: $0.rank, source: $0.source) }) {
        case .places(0): self = .same
        case .places(let places): self = places > 0 ? .up(places) : .down(-places)
        case .up: self = .up(nil)
        case .down: self = .down(nil)
        case nil: return nil
        }
    }

    /// The number of places won, below zero for lost ones. Nil when nobody can tell it.
    var places: Int? {
        switch self {
        case .up(let places): places
        case .down(let places): places.map { -$0 }
        case .same: 0
        case .droppedOut, .new: nil
        }
    }

    /// For the order of a table: the biggest gain first when sorted backwards,
    /// keywords that dropped out at the other end.
    var sortValue: Int {
        switch self {
        case .up(let places): places ?? 1
        case .down(let places): -(places ?? 1)
        case .same: 0
        case .new: 1_000
        case .droppedOut(let rank): -1_000 - (1_000 - min(rank, 999))
        }
    }
}
