import Foundation

/// The rank of one app in one check, nil when it was not among the results.
struct CheckedRank: Equatable, Sendable {
    /// Only ranks of the same list can be subtracted from each other.
    fileprivate enum List {
        case page
        /// Apps of the search service that follow those of the page. The page
        /// can push them down by up to twelve places.
        case belowPage
        case searchService
    }

    let rank: Int?
    let source: RankingSource

    fileprivate var list: List {
        if source.isFromAppStorePage(rank: rank) {
            .page
        } else if source == .iTunesFallback {
            .searchService
        } else {
            .belowPage
        }
    }

    /// Whether the app is lower in the other check for certain, or not in it
    /// at all. This is only asked when the two ranks can't be subtracted.
    fileprivate func isAhead(of other: CheckedRank) -> Bool {
        guard let rank else { return false }
        return switch list {
        // The other page was long enough to show the app at this place.
        case .page: other.source.isFromAppStorePage(rank: rank)
        case .belowPage, .searchService: other.rank == nil && other.source != .appStoreWeb
        }
    }
}

/// How an app moved between two checks.
///
/// The App Store's page and Apple's search service order apps differently: the
/// app at 11 on the page can be at 18 in the service. Subtracting one from the
/// other would show a change although nothing moved. So places are counted only
/// between two ranks of the same list.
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
        guard earlier.source != .importedFile, later.source != .importedFile else { return nil }
        if earlier.list == later.list, let old = earlier.rank, let new = later.rank {
            return .places(old - new)
        }
        if earlier.isAhead(of: later) { return .down }
        if later.isAhead(of: earlier) { return .up }
        return nil
    }

    /// The change over a period: the last check against the first one that it
    /// can be compared with. The checks are in the order of their dates.
    static func over(_ checks: some BidirectionalCollection<CheckedRank>) -> RankChange? {
        guard let last = checks.last else { return nil }
        for check in checks.dropLast() where check.source != .importedFile {
            let change = between(check, last)
            // An app that is missing at both ends has no change, whatever
            // happened in between.
            if change != nil || (check.rank == nil && last.rank == nil) {
                return change
            }
        }
        return nil
    }
}
