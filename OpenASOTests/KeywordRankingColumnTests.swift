import CoreGraphics
import Testing
@testable import OpenASO

struct KeywordRankingColumnTests {
    private func shownColumns(
        _ choice: KeywordRankingColumnChoice, showsScreenshots: Bool = false, isWide: Bool
    ) -> [KeywordRankingColumn] {
        KeywordRankingColumn.available(showsScreenshots: showsScreenshots).filter { choice.shows($0, isWide: isWide) }
    }

    @Test
    func narrowSheetsLeaveOutTheDates() {
        let choice = KeywordRankingColumnChoice(hidden: HiddenColumns(), kept: HiddenColumns())

        #expect(shownColumns(choice, isWide: true) == [
            .tick, .rank, .app, .ratings, .averageRating, .price, .newRatings, .localized, .released, .updated,
        ])
        #expect(shownColumns(choice, isWide: false) == [
            .tick, .rank, .app, .ratings, .averageRating, .price, .newRatings, .localized,
        ])
        #expect(shownColumns(choice, showsScreenshots: true, isWide: true) == [
            .tick, .rank, .app, .screenshots, .ratings, .averageRating, .price,
        ])
    }

    @Test
    func aHiddenColumnStaysHiddenInEverySheet() {
        var choice = KeywordRankingColumnChoice(hidden: HiddenColumns(), kept: HiddenColumns())

        choice.toggle(.price, isWide: false)
        #expect(!shownColumns(choice, isWide: false).contains(.price))
        #expect(!shownColumns(choice, isWide: true).contains(.price))
        choice.toggle(.price, isWide: true)
        #expect(shownColumns(choice, isWide: false).contains(.price))
    }

    @Test
    func aDateThatWasSwitchedOnStaysInNarrowSheets() {
        var choice = KeywordRankingColumnChoice(hidden: HiddenColumns(), kept: HiddenColumns())

        choice.toggle(.released, isWide: false)
        #expect(shownColumns(choice, isWide: false).contains(.released))
        #expect(!shownColumns(choice, isWide: false).contains(.updated))

        // Switching it off counts for every width, and switching it on in a wide sheet does not crowd narrow ones.
        choice.toggle(.released, isWide: false)
        #expect(!shownColumns(choice, isWide: true).contains(.released))
        choice.toggle(.released, isWide: true)
        #expect(shownColumns(choice, isWide: true).contains(.released))
        #expect(!shownColumns(choice, isWide: false).contains(.released))
    }

    @Test
    func theColumnsWithoutAChoiceNeverHide() {
        var hidden = HiddenColumns()
        KeywordRankingColumn.allCases.forEach { hidden.toggle($0.rawValue) }
        let choice = KeywordRankingColumnChoice(hidden: hidden, kept: HiddenColumns())

        #expect(shownColumns(choice, isWide: true) == [.tick, .rank, .app])
        #expect(shownColumns(choice, showsScreenshots: true, isWide: true) == [.tick, .rank, .app, .screenshots])
    }

    @Test
    func theNarrowestSheetHasRoomForItsColumns() {
        // The sheet is at least 940 points wide. The table needs 16 points on each side and 17 between two columns.
        for showsScreenshots in [false, true] {
            let columns = KeywordRankingColumn.available(showsScreenshots: showsScreenshots)
                .filter { !$0.needsWideSheet }
                .map { $0.tableColumn(showsScreenshots: showsScreenshots) }
            let width = columns.map(\.minWidth).reduce(0, +) + CGFloat(columns.count) * 17 + 32
            #expect(width <= 940)
        }
    }
}
