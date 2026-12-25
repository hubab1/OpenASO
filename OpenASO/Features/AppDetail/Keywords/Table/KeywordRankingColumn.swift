import Foundation

/// The columns of a ranking list. Which of them are shown depends on the view, on the width of the sheet and on
/// what people chose in the menu of the column titles.
enum KeywordRankingColumn: String, CaseIterable {
    case tick = ""
    case rank = "Rank"
    case app = "App"
    case screenshots = "Screenshots"
    case ratings = "Ratings"
    case averageRating = "Avg. Rating"
    case price = "Price"
    case newRatings = "New Ratings (30d)"
    case localized = "Localized"
    case released = "Released"
    case updated = "App Updated"

    typealias Row = KeywordRankingTableRow

    /// The two dates only fit into sheets that are at least this wide.
    static let wideWidth: CGFloat = 1_150

    static func available(showsScreenshots: Bool) -> [KeywordRankingColumn] {
        showsScreenshots
            ? [.tick, .rank, .app, .screenshots, .ratings, .averageRating, .price]
            : allCases.filter { $0 != .screenshots }
    }

    var canBeHidden: Bool {
        switch self {
        case .tick, .rank, .app, .screenshots: false
        default: true
        }
    }

    var needsWideSheet: Bool { self == .released || self == .updated }

    func tableColumn(showsScreenshots: Bool) -> RowTableColumn<Row> {
        switch self {
        case .tick:
            RowTableColumn(rawValue, min: 18, ideal: 18, max: 18, help: "Compare prices")
        case .rank:
            RowTableColumn(
                rawValue, sortedBy: KeyPathComparator(\.rank), min: 58, ideal: 58, max: 58, alignment: .trailing
            )
        case .app:
            showsScreenshots
                ? RowTableColumn(rawValue, sortedBy: Self.name, min: 200, ideal: 240, max: 320, fillsWidth: true)
                : RowTableColumn(rawValue, sortedBy: Self.name, min: 220, ideal: 360, fillsWidth: true)
        case .screenshots:
            RowTableColumn(rawValue, min: 280, ideal: 480, fillsWidth: true)
        case .ratings:
            number(\.ratingCount, min: 60, ideal: 66, max: 90, help: "All ratings in this country")
        case .averageRating:
            number(\.averageRating, min: 78, ideal: 82, max: 100)
        case .price:
            number(\.priceAmount, min: 60, ideal: 76, max: 110)
        case .newRatings:
            number(\.newRatingCount, min: 150, ideal: 150, max: 170, help: "New ratings in the last 30 days")
        case .localized:
            RowTableColumn(
                rawValue, sortedBy: Self.missingLast(\.languageSortValue), min: 70, ideal: 78, max: 100,
                help: "Whether the app is in the main language of this country"
            )
        case .released:
            number(\.releaseDate, min: 88, ideal: 94, max: 120, help: "First release of the app")
        case .updated:
            number(\.updateDate, min: 86, ideal: 92, max: 120, help: "Newest version of the app")
        }
    }

    private static let name = KeyPathComparator<Row>(\.name, comparator: .localizedStandard)

    private static func missingLast<Value: Comparable & Sendable>(
        _ keyPath: KeyPath<Row, Value?> & Sendable
    ) -> KeyPathComparator<Row> {
        KeyPathComparator(keyPath, comparator: MissingLastComparator<Value>())
    }

    private func number<Value: Comparable & Sendable>(
        _ keyPath: KeyPath<Row, Value?> & Sendable, min: CGFloat, ideal: CGFloat, max: CGFloat, help: String? = nil
    ) -> RowTableColumn<Row> {
        RowTableColumn(
            rawValue, sortedBy: Self.missingLast(keyPath), min: min, ideal: ideal, max: max,
            alignment: .trailing, help: help
        )
    }
}

/// What people chose in the menu of the column titles.
struct KeywordRankingColumnChoice: Equatable {
    /// Switched off by hand.
    var hidden: HiddenColumns
    /// Switched on by hand although the sheet is narrow.
    var kept: HiddenColumns

    func shows(_ column: KeywordRankingColumn, isWide: Bool) -> Bool {
        guard column.canBeHidden else { return true }
        return !hidden.contains(column.rawValue)
            && (isWide || !column.needsWideSheet || kept.contains(column.rawValue))
    }

    mutating func toggle(_ column: KeywordRankingColumn, isWide: Bool) {
        let title = column.rawValue
        if shows(column, isWide: isWide) {
            hidden.toggle(title)
            if kept.contains(title) { kept.toggle(title) }
        } else {
            if hidden.contains(title) { hidden.toggle(title) }
            if column.needsWideSheet, !isWide, !kept.contains(title) { kept.toggle(title) }
        }
    }
}
