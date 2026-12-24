import Foundation

/// The rank of one app in one check, nil when it was not among the results.
struct CheckedRank: Equatable, Sendable {
    let rank: Int?
    let source: RankingSource

    fileprivate var isFromAppStorePage: Bool { source.isFromAppStorePage(rank: rank) }
}

/// How an app moved between two checks.
///
/// The App Store's page and Apple's search service order apps differently: the
/// app at 11 on the page can be at 18 in the service. Subtracting one from the
/// other would show a change although nothing moved. So places are counted only
/// between two ranks of the same kind.
enum RankChange: Equatable, Sendable {
    /// Places gained, below zero when the app went down.
    case places(Int)
    /// The app moved for certain, but nobody can tell how far: it joined or
    /// left the results or the first apps of the App Store's page.
    case up
    case down

    /// The number of places, nil when only the direction is known.
    var places: Int? {
        if case .places(let places) = self { places } else { nil }
    }

    /// The change between two checks, nil when they can't be compared.
    static func between(_ earlier: CheckedRank, _ later: CheckedRank) -> RankChange? {
        if earlier.isFromAppStorePage == later.isFromAppStorePage {
            return switch (earlier.rank, later.rank) {
            case (let old?, let new?): .places(old - new)
            case (_?, nil): .down
            case (nil, _?): .up
            case (nil, nil): nil
            }
        }
        // One rank is from the page and the other is not. The app moved for
        // certain only if the other page was long enough to show it at the
        // same place.
        if let old = earlier.rank, earlier.isFromAppStorePage, later.source.isFromAppStorePage(rank: old) {
            return .down
        }
        if let new = later.rank, later.isFromAppStorePage, earlier.source.isFromAppStorePage(rank: new) {
            return .up
        }
        return nil
    }

    /// The change over a period: the last check against the first one that it
    /// can be compared with. The checks are in the order of their dates.
    static func over(_ checks: some BidirectionalCollection<CheckedRank>) -> RankChange? {
        guard let last = checks.last else { return nil }
        for check in checks.dropLast() {
            let change = between(check, last)
            if change != nil || check.isFromAppStorePage == last.isFromAppStorePage {
                return change
            }
        }
        return nil
    }
}
