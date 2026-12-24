import Foundation
import Testing
@testable import OpenASO

/// The numbers above the keyword table, and what a click on them lists.
@MainActor
struct KeywordFiguresTests {
    private let now = Date.now

    /// One keyword for everything that can happen, in the last 7 of 12 days.
    private var rows: [KeywordWorkspaceRow] {
        [
            row("up", [9, 8, 5], popularity: 80),
            row("down", [20, 22, 25], popularity: 60),
            row("same", [4, 4, 4], popularity: 40),
            row("back again", [10, 30, 10], popularity: 70, platform: .ipad),
            row("dropped out", [40, 40, nil], popularity: 90),
            row("new", [nil, nil, 30], popularity: 65),
            row("deep", [150, 140], popularity: 5),
            // Lost before the period began.
            row("lost for long", [50] + Array(repeating: nil, count: 11), popularity: 61),
            row("never ranked", [nil, nil]),
            row("checked once", [12]),
            row("not checked", []),
            // Checked twice, but once before the period.
            KeywordWorkspaceRow(rewriting: row("seldom", []), checks: [(7, -20, .appStoreWeb), (6, 0, .appStoreWeb)]),
            KeywordWorkspaceRow(rewriting: row("two sources", []), checks: [(20, -1, .appStoreWeb), (28, 0, .iTunesFallback)])
        ]
    }

    @Test
    func theNumbersCountRealRanksAndChangesOnly() throws {
        let figures = makePage().figures
        #expect(counts(figures.sinceLastCheck) == [
            "Up": 4, "Down": 1, "Same": 1, "Dropped out": 1, "New": 1, "Can't compare": 1
        ])
        #expect(counts(figures.inPeriod) == [
            "Up": 2, "Down": 1, "Same": 2, "Dropped out": 1, "New": 1, "Can't compare": 2
        ])
        #expect(counts(figures.ranks) == [
            "1–5": 2, "6–25": 4, "26–100": 2, "101–200": 1, "Not ranked": 3, "Not checked yet": 1
        ])
        // 4, 5, 6, 10, 12, 25, 28, 30 and 140 are the ranks of the nine that have one.
        let median = try #require(figures.median)
        #expect(median.rank == 12)
        #expect(median.label == "9 of 12 rank")
        #expect(median.text == "Median rank 12, 9 of 12 keywords rank")
    }

    @Test
    func theNumbersOfAGroupAddUp() {
        for state in states {
            let page = makePage(state)
            let changes = page.figures.sinceLastCheck.map(\.count).reduce(0, +)
            #expect(page.figures.inPeriod.map(\.count).reduce(0, +) == changes, "\(state)")
        }
        let figures = makePage().figures
        #expect(figures.ranks.map(\.count).reduce(0, +) == rows.count)
        #expect(figures.ranks.map(\.total).reduce(0, +) == rows.count)
    }

    /// The number and the list have to be equal, whatever else is chosen.
    @Test
    func aClickOnANumberListsExactlyItsKeywords() {
        for state in states {
            let figures = makePage(state).figures
            for figure in all(figures) where figure.count > 0 && !figure.isActive {
                var clicked = state
                clicked.toggle(figure.subject)
                let list = makePage(clicked)
                #expect(list.rows.count == figure.count, "\(figure.subject) with \(state)")

                let active = all(list.figures).first { $0.subject == figure.subject }
                #expect(active?.isActive == true)
                #expect(active?.count == figure.count)

                clicked.toggle(figure.subject)
                #expect(all(makePage(clicked).figures).first { $0.subject == figure.subject }?.isActive == false)
            }
        }
    }

    @Test
    func aClickOnTheMedianListsTheKeywordsWithARank() throws {
        for state in states {
            let median = try #require(makePage(state).figures.median)
            guard median.rankedCount > 0, !median.isActive else { continue }
            var clicked = state
            clicked.toggle(.rank(.allRanks))
            let list = makePage(clicked)
            #expect(list.rows.count == median.rankedCount, "\(state)")
            #expect(list.figures.median?.isActive == true)
            #expect(list.figures.median?.rank == median.rank)
        }
    }

    @Test
    func onlyOneChangeAndOneRankAreActive() {
        var state = KeywordWorkspaceState()
        state.toggle(.change(.init(change: .up, since: .lastCheck)))
        state.toggle(.rank(.range(NumberRange(1...5))))
        let both = makePage(state)
        #expect(both.rows.map(\.row.track.term) == ["up"])
        #expect(all(both.figures).filter(\.isActive).map(\.subject.label) == ["Up", "1–5"])

        // Another number of the same kind replaces the first one.
        state.toggle(.change(.init(change: .same, since: .period)))
        state.toggle(.rank(.range(NumberRange(6...25))))
        let others = makePage(state)
        #expect(others.rows.map(\.row.track.term) == ["back again"])
        #expect(all(others.figures).filter(\.isActive).map(\.subject.label) == ["Same", "6–25"])
        #expect(others.figures.median?.isActive == false)
    }

    /// Otherwise the numbers would jump to another place while people type.
    @Test
    func theSameNumbersStayWhateverTheFiltersAre() {
        let subjects = all(makePage().figures).map(\.subject)
        let totals = all(makePage().figures).map(\.total)
        for state in states {
            #expect(all(makePage(state).figures).map(\.subject) == subjects)
            #expect(all(makePage(state).figures).map(\.total) == totals)
        }
        let nothing = makePage(search: "xyz")
        #expect(nothing.rows.isEmpty)
        #expect(all(nothing.figures).map(\.subject) == subjects)
        #expect(all(nothing.figures).allSatisfy { $0.count == 0 })
        #expect(nothing.figures.median?.rankText == nil)
        #expect(nothing.figures.median?.text == "No median rank, 0 keywords checked")
        #expect(nothing.figures.median?.label == "0 checked")
    }

    @Test
    func theFirstDayHasRanksButNoChanges() {
        let figures = makePage(rows: [row("budget", [3]), row("savings", [nil]), row("diary", [])]).figures
        #expect(figures.sinceLastCheck.isEmpty)
        #expect(figures.inPeriod.isEmpty)
        #expect(counts(figures.ranks) == ["1–5": 1, "6–25": 0, "26–100": 0, "Not ranked": 1, "Not checked yet": 1])
        #expect(figures.median?.label == "1 of 2 rank")
    }

    @Test
    func rareNumbersOnlyShowWhenThereAreAny() {
        let figures = makePage(rows: [row("budget", [3, 3]), row("savings", [40, 30])]).figures
        #expect(counts(figures.sinceLastCheck) == ["Up": 1, "Down": 0, "Same": 1])
        #expect(counts(figures.ranks) == ["1–5": 1, "6–25": 0, "26–100": 1, "Not ranked": 0])
        #expect(figures.median?.rank == 16.5)
    }

    @Test
    func aNarrowWindowLeavesOutTheLessImportantNumbersFirst() {
        let versions = makePage().figures.versions
        #expect(versions.first?.figures == makePage().figures)
        func labels(_ version: KeywordFigures.Version) -> Set<String> {
            Set(all(version.figures).map(\.subject.label) + (version.figures.median == nil ? [] : ["Median"]))
        }
        let leftOut = zip(versions, versions.dropFirst()).map { before, after in
            before.showsChartTitle == after.showsChartTitle
                ? labels(before).subtracting(labels(after)).sorted().joined() : "Title of the chart button"
        }
        #expect(leftOut == [
            "Can't compare", "Same", "Not checked yet", "Median", "Title of the chart button", "New", "101–200", "Dropped out"
        ])
        // What is left is always there.
        #expect(versions.last.map(labels) == ["Up", "Down", "1–5", "6–25", "26–100", "Not ranked"])

        // Versions that would look the same are left out.
        let short = makePage(rows: [row("budget", [3, 3])]).figures.versions
        #expect(short.count == 4)
    }

    // MARK: - Helpers

    /// Filters of all kinds, alone and together.
    private var states: [KeywordWorkspaceState] {
        let changes: [KeywordChangeFilter?] = [
            nil, .init(change: .up, since: .lastCheck), .init(change: .same, since: .period),
            .init(change: .droppedOut, since: .period), .init(change: .unknown, since: .period)
        ]
        let ranks: [RankFilter] = [
            .any, .range(NumberRange(6...25)), .allRanks, .range(NumberRange(from: 2, to: 29)),
            .range(NumberRange(from: 8)), .notRanked, .notChecked
        ]
        return changes.flatMap { change in
            ranks.flatMap { rank in
                [NumberRange(), NumberRange(from: 60)].map { popularity in
                    var state = KeywordWorkspaceState()
                    state.change = change
                    state.rank = rank
                    state.popularity = popularity
                    return state
                }
            }
        }
    }

    private func row(
        _ term: String, _ ranks: [Int?], popularity: Int? = nil, platform: AppPlatform = .iphone
    ) -> KeywordWorkspaceRow {
        makeKeywordRow(term, platform: platform, ranks: ranks, latestSearch: now, popularity: popularity)
    }

    private func makePage(
        _ state: KeywordWorkspaceState = .init(), search: String = "", rows: [KeywordWorkspaceRow]? = nil
    ) -> KeywordWorkspacePage {
        let keywords = RangedKeywords(
            rows ?? self.rows, since: state.period.start(endingAt: now), sortOrder: [.init(\.positionSortValue)]
        )
        return KeywordWorkspacePage(keywords, options: KeywordWorkspaceOptions(searchText: search, state: state))
    }

    private func all(_ figures: KeywordFigures) -> [KeywordFigures.Figure] {
        figures.sinceLastCheck + figures.inPeriod + figures.ranks
    }

    private func counts(_ figures: [KeywordFigures.Figure]) -> [String: Int] {
        Dictionary(uniqueKeysWithValues: figures.map { ($0.subject.label, $0.count) })
    }
}

private extension KeywordWorkspaceRow {
    /// - Parameter checks: Rank, day before today and source of each check.
    init(rewriting row: KeywordWorkspaceRow, checks: [(rank: Int?, day: Double, source: RankingSource)]) {
        self.init(
            track: row.track, storefront: row.storefront, metrics: row.metrics,
            history: checks.enumerated().map { index, check in
                KeywordRankingCrawlSummary(
                    id: "\(row.id)-\(index)", rank: check.rank,
                    searchedAt: .now.addingTimeInterval(check.day * 86_400), source: check.source, resultCount: 200
                )
            },
            rankingApps: []
        )
    }
}
