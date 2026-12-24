import Foundation

/// What a check says about the open app, or else how many apps it found.
enum KeywordRankingRankText: Equatable {
    case rank(Int, of: Int, isFromSearchService: Bool = false)
    case notRanked
    case apps(Int)

    /// - Parameter isTracked: Whether the open app tracks the keyword. Otherwise nobody asked for its rank.
    init(check: KeywordRankingCrawlSummary, isTracked: Bool) {
        if let rank = check.rank {
            self = .rank(rank, of: check.resultCount, isFromSearchService: check.isFromSearchService)
        } else {
            self = isTracked ? .notRanked : .apps(check.resultCount)
        }
    }

    /// Shown in large type. The star is explained by `RankText.searchServiceNote`.
    var main: String {
        switch self {
        case .rank(let rank, _, let isFromSearchService): RankText.marked(rank, isFromSearchService: isFromSearchService)
        case .notRanked: "Not ranked"
        case .apps(let count): count.formatted()
        }
    }

    /// Follows in small type.
    var addition: String {
        switch self {
        // A check that was saved without the number of its apps has a zero there.
        case .rank(let rank, let count, _): count >= rank ? "of \(count)" : ""
        case .notRanked: "in the first \(SearchRankingCrawl.fullKeywordRankingLimit)"
        case .apps(let count): count == 1 ? "app" : "apps"
        }
    }

    var full: String { addition.isEmpty ? main : "\(main) \(addition)" }

    var isFromSearchService: Bool {
        if case .rank(_, _, true) = self { true } else { false }
    }

    /// For the menu of the checks.
    var short: String { self == .notRanked ? main : full }
}
