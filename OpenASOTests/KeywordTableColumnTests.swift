import Foundation
import Testing
@testable import OpenASO

@MainActor
struct KeywordTableColumnTests {
    private let rows = [
        KeywordTablePresentationRow(row: makeKeywordRow("b", storefront: "de", ranks: [9, 5], popularity: 20)),
        KeywordTablePresentationRow(row: makeKeywordRow("a", storefront: "us", ranks: [nil], popularity: nil), chartPlace: 1),
        KeywordTablePresentationRow(row: makeKeywordRow("d", storefront: "ca", ranks: [1, 2], popularity: 90), chartPlace: 0),
        KeywordTablePresentationRow(row: makeKeywordRow("c", storefront: "br", ranks: [7, nil], popularity: 1)),
        KeywordTablePresentationRow(row: makeKeywordRow("e", storefront: "fr"))
    ]

    private func terms(sortedBy column: KeywordTableColumn, reversed: Bool = false) throws -> String {
        var comparator = try #require(column.comparator)
        if reversed { comparator.order = comparator.order == .forward ? .reverse : .forward }
        return rows.sorted(using: comparator).map(\.row.track.term).joined()
    }

    /// The first click on a title, and the second one.
    @Test(arguments: [
        (KeywordTableColumn.chart, "dabce", "bcead"),
        (.keyword, "abcde", "edcba"),
        (.country, "cdeba", "abedc"),
        (.rank, "dbace", "bdace"),
        (.change, "bdcae", "cdbae"),
        (.popularity, "dbcae", "cbdae")
    ])
    func rowsWithoutAValueAreLastInBothDirections(column: KeywordTableColumn, first: String, second: String) throws {
        #expect(try terms(sortedBy: column) == first)
        #expect(try terms(sortedBy: column, reversed: true) == second)
    }

    @Test
    func theNewestCheckIsFirst() {
        let old = KeywordTablePresentationRow(row: makeKeywordRow("old", ranks: [1], latestSearch: .distantPast))
        let new = KeywordTablePresentationRow(row: makeKeywordRow("new", ranks: [1], latestSearch: .now))
        let sorted = [rows[4], old, new].sorted(using: KeywordTableColumn.checked.comparator.map { [$0] } ?? [])
        #expect(sorted.map(\.row.track.term) == ["new", "old", "e"])
    }

    @Test
    func theTableStartsWithTheBestRank() {
        #expect(rows.sorted(using: KeywordWorkspaceOptions().sortOrder).map(\.row.track.term) == ["d", "b", "a", "c", "e"])
    }

    @Test
    func keywordAndRankStayInTheTable() {
        #expect(KeywordTableColumn.visible(without: HiddenColumns()) == KeywordTableColumn.allCases)
        let hiddenColumns = HiddenColumns(Set(KeywordTableColumn.allCases.map(\.rawValue)))
        #expect(KeywordTableColumn.visible(without: hiddenColumns) == [.keyword, .rank])
        #expect(KeywordTableColumn.visible(without: HiddenColumns(["Notes", "Chart"])).map(\.rawValue) == [
            "Keyword", "Country", "Rank", "Change", "Popularity", "Apps in Ranking", "Checked"
        ])
    }

    /// The page is 680 points wide in the smallest window, next to the sidebar.
    @Test
    func theFirstSixColumnsFitTheSmallestWindow() {
        let columns = KeywordTableColumn.allCases.prefix(6)
        #expect(columns.last == .popularity)
        let margins: CGFloat = 2 * 16
        let gaps = CGFloat(columns.count - 1) * KeywordTableColumn.spacing
        #expect(columns.map(\.tableColumn.minWidth).reduce(margins + gaps, +) <= 680)
    }
}
