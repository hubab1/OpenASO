import Foundation

/// One row of the keyword table.
struct KeywordTablePresentationRow: Identifiable, Equatable {
    let row: KeywordWorkspaceRow
    /// The place in the chart, which decides the colour. Nil when it is not shown there.
    var chartPlace: Int?

    var id: String { row.id }
    var keywordSortValue: String { row.keywordSortValue }
    var lastUpdatedSortValue: Date { row.lastUpdatedSortValue }
    var storefrontSortValue: String { row.storefrontSortValue }
    var platformSortValue: Int { row.track.platform.tableSortValue }
    var popularitySortValue: Int { row.popularitySortValue }
    var positionSortValue: Int { row.positionSortValue }
    var trendSortValue: Int { row.trendSortValue }
    var chartSelectionSortValue: Int { chartPlace ?? .max }
}

private extension AppPlatform {
    var tableSortValue: Int {
        switch self {
        case .iphone:
            return 0
        case .ipad:
            return 1
        case .mac:
            return 2
        }
    }
}
