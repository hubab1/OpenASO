import Foundation

/// The columns of the keyword table, in their order. The first six fit next to
/// the sidebar in the smallest window.
enum KeywordTableColumn: String, CaseIterable {
    case chart = "Chart"
    case keyword = "Keyword"
    case country = "Country"
    case rank = "Rank"
    case change = "Change"
    case popularity = "Popularity"
    case apps = "Apps in Ranking"
    case notes = "Notes"
    case checked = "Checked"

    typealias Row = KeywordTablePresentationRow

    static let spacing: CGFloat = 12
    static let defaultSortOrder = [KeywordTableColumn.rank.comparator].compactMap { $0 }

    static func visible(without hiddenColumns: HiddenColumns) -> [KeywordTableColumn] {
        allCases.filter { !$0.canBeHidden || !hiddenColumns.contains($0.rawValue) }
    }

    var canBeHidden: Bool { self != .keyword && self != .rank }

    /// Its order is the one of the first click on the title.
    var comparator: KeyPathComparator<Row>? {
        switch self {
        case .chart: KeyPathComparator(\.chartSelectionSortValue)
        case .keyword: KeyPathComparator(\.keywordSortValue, comparator: .localizedStandard)
        case .country: KeyPathComparator(\.countrySortValue, comparator: .localizedStandard)
        case .rank: Self.missingLast(\.positionSortValue)
        case .change: Self.missingLast(\.changeSortValue, order: .reverse)
        case .popularity: Self.missingLast(\.popularitySortValue, order: .reverse)
        case .checked: Self.missingLast(\.checkedSortValue, order: .reverse)
        case .apps, .notes: nil
        }
    }

    private static func missingLast<Value: Comparable & Sendable>(
        _ keyPath: KeyPath<Row, Value?> & Sendable, order: SortOrder = .forward
    ) -> KeyPathComparator<Row> {
        KeyPathComparator(keyPath, comparator: MissingLastComparator<Value>(), order: order)
    }

    var tableColumn: RowTableColumn<Row> {
        switch self {
        case .chart:
            column(min: 24, ideal: 24, max: 24, symbol: "chart.xyaxis.line", help: "Keywords with a tick are in the chart")
        case .keyword:
            column(min: 142, ideal: 220, max: 420)
        case .country:
            column(min: 124, ideal: 150, max: 220)
        case .rank:
            column(min: 88, ideal: 92, max: 104, help: KeywordRankText.columnHelp)
        case .change:
            column(min: 112, ideal: 128, max: 140, help: "Places won or lost in the chosen period")
        case .popularity:
            column(min: 98, ideal: 104, max: 112, help: "How often people search for it, from 1 to 100")
        case .apps:
            column(min: 184, ideal: 190, max: 200, help: "The first apps for this keyword. The open app has a frame.")
        case .notes:
            column(min: 90, ideal: 150)
        case .checked:
            column(min: 72, ideal: 80, max: 96, help: "When the rank was last checked")
        }
    }

    private func column(
        min: CGFloat, ideal: CGFloat, max: CGFloat = .greatestFiniteMagnitude,
        symbol: String? = nil, help: String? = nil
    ) -> RowTableColumn<Row> {
        RowTableColumn(rawValue, symbol: symbol, sortedBy: comparator, min: min, ideal: ideal, max: max, help: help)
    }
}
