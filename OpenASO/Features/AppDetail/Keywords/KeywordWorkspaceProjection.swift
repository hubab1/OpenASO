import Foundation

enum KeywordWorkspaceProjection {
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

    /// Checks the search and those filters that no number above the table
    /// stands for. `KeywordFigures` needs the ranks and changes apart from them.
    static func matches(_ row: KeywordWorkspaceRow, searchText: String, state: KeywordWorkspaceState) -> Bool {
        state.selectedPlatformFilter.matches(row.track.platform)
            && state.popularity.contains(row.displayedPopularityScore)
            && (!state.showsOnlyFailedChecks || KeywordFailedCheck(row) != nil)
            && (searchText.isEmpty || row.track.term.localizedStandardContains(searchText))
    }
}
