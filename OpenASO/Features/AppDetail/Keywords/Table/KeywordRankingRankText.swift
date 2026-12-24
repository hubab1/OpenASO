import Foundation

/// What a check says about the open app, or else how many apps it found.
enum KeywordRankingRankText: Equatable {
    case rank(Int, of: Int)
    case notRanked
    case apps(Int)

    /// - Parameter isTracked: Whether the open app tracks the keyword. Otherwise nobody asked for its rank.
    init(check: KeywordRankingCrawlSummary, isTracked: Bool) {
        if let rank = check.rank {
            self = .rank(rank, of: check.resultCount)
        } else {
            self = isTracked ? .notRanked : .apps(check.resultCount)
        }
    }

    /// Shown in large type.
    var main: String {
        switch self {
        case .rank(let rank, _): "#\(rank)"
        case .notRanked: "Not ranked"
        case .apps(let count): count.formatted()
        }
    }

    /// Follows in small type.
    var addition: String {
        switch self {
        // A check that was saved without the number of its apps has a zero there.
        case .rank(let rank, let count): count >= rank ? "of \(count)" : ""
        case .notRanked: "in the first \(SearchRankingCrawl.fullKeywordRankingLimit)"
        case .apps(let count): count == 1 ? "app" : "apps"
        }
    }

    var full: String { addition.isEmpty ? main : "\(main) \(addition)" }

    /// For the menu of the checks.
    var short: String { self == .notRanked ? main : full }
}
