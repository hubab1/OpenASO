import Foundation

/// One row of the keyword table.
struct KeywordTablePresentationRow: Identifiable, Equatable {
    let row: KeywordWorkspaceRow
    /// The place in the chart, which decides the colour. Nil when it is not shown there.
    var chartPlace: Int?

    var id: String { row.id }

    // What the columns are sorted by. Rows without a value come last, see
    // `MissingLastComparator`.
    var chartSelectionSortValue: Int { chartPlace ?? .max }
    var keywordSortValue: String { row.track.term }
    var countrySortValue: String { row.storefront?.name ?? row.track.storefront }
    var positionSortValue: Int? { row.currentRank }
    var changeSortValue: Int? { row.movement?.sortValue }
    var popularitySortValue: Int? { row.displayedPopularityScore }
    var checkedSortValue: Date? { row.latestSnapshot?.searchedAt }
}
