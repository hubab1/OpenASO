import Foundation

enum KeywordWorkspaceProjection {
    struct Filters: Hashable, Sendable {
        let searchText: String
        let popularityRange: ClosedRange<Double>
        let difficultyRange: ClosedRange<Double>
        let positionRange: ClosedRange<Double>
        let changeRange: ClosedRange<Double>
        let showsOnlyChangedKeywords: Bool
    }

    static func orderedRows(_ rows: [KeywordWorkspaceRow]) -> [KeywordWorkspaceRow] {
        rows.sorted { lhs, rhs in
            switch (lhs.currentRank, rhs.currentRank) {
            case let (left?, right?):
                if left != right {
                    return left < right
                }
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            case (nil, nil):
                break
            }

            let termComparison = lhs.track.term.localizedCaseInsensitiveCompare(rhs.track.term)
            if termComparison != .orderedSame {
                return termComparison == .orderedAscending
            }

            return lhs.track.identityKey < rhs.track.identityKey
        }
    }

    static func filteredRows(
        _ rows: [KeywordWorkspaceRow],
        filters: Filters
    ) -> [KeywordWorkspaceRow] {
        let searchText = filters.searchText.trimmingCharacters(in: .whitespacesAndNewlines)

        return rows.filter { row in
            matchesSearch(row, searchText: searchText)
                && MetricFilterRange.popularity.matches(row.displayedPopularityScore, in: filters.popularityRange)
                && MetricFilterRange.difficulty.matches(row.metrics?.difficultyScore, in: filters.difficultyRange)
                && MetricFilterRange.position.matches(row.currentRank, in: filters.positionRange)
                && MetricFilterRange.change.matches(row.trendDelta, in: filters.changeRange)
                && (!filters.showsOnlyChangedKeywords || row.trendDelta.map { $0 != 0 } == true)
        }
    }

    private static func matchesSearch(_ row: KeywordWorkspaceRow, searchText: String) -> Bool {
        searchText.isEmpty || row.track.term.localizedStandardContains(searchText)
    }
}
