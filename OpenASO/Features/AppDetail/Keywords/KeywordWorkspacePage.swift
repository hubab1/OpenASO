import Foundation

/// What the person chose for the keyword page.
struct KeywordWorkspaceOptions: Equatable {
    var storefront = StorefrontFilter.all
    var searchText = ""
    var state = KeywordWorkspaceState()
    /// The keywords in the chart. Nil stands for those that moved most.
    var chartSelection: KeywordChartSelection?
    var showsChart = true
    var sortOrder = [KeyPathComparator(\KeywordTablePresentationRow.positionSortValue)]
}

/// A keyword with the checks of the chosen period.
struct RangedKeyword {
    let row: KeywordWorkspaceRow
    let changes: KeywordChanges?

    func matches(_ filter: KeywordChangeFilter?) -> Bool {
        guard let filter else { return true }
        return changes?.matches(filter) == true
    }
}

/// The keywords of one app with the checks of the chosen period.
struct RangedKeywords {
    /// Best rank first.
    let all: [RangedKeyword]
    /// In the order of the table.
    let tableRows: [KeywordTablePresentationRow]
    private let cutoff: Date?
    private let oldestCheck: Date?

    init(
        _ rows: [KeywordWorkspaceRow], since cutoff: Date?,
        sortOrder: [KeyPathComparator<KeywordTablePresentationRow>]
    ) {
        all = rows.map { row in
            let rowInPeriod = row.limitingTrend(to: cutoff)
            return RangedKeyword(row: rowInPeriod, changes: KeywordChanges(of: row, inPeriod: rowInPeriod))
        }
        tableRows = all.map { KeywordTablePresentationRow(row: $0.row) }.sorted(using: sortOrder)
        self.cutoff = cutoff
        oldestCheck = all.lazy.compactMap { $0.row.trendSnapshots.first?.searchedAt }.min()
    }

    /// Whether a later cutoff leaves the same checks.
    func holds(since newCutoff: Date?) -> Bool {
        guard let cutoff, let newCutoff else { return cutoff == newCutoff }
        return newCutoff >= cutoff && oldestCheck.map { newCutoff <= $0 } != false
    }
}

/// Everything the keyword page shows for a set of options.
struct KeywordWorkspacePage {
    /// How many keywords the chosen country has, whatever the filters are.
    let keywordCount: Int
    /// The newest check of any of them.
    let lastCheckedAt: Date?
    let rows: [KeywordTablePresentationRow]
    let showsPlatforms: Bool
    let figures: KeywordFigures
    let chartSelection: KeywordChartSelection
    /// False until there are checks of two days, because one day makes no line.
    let canShowChart: Bool
    /// Nil while it is hidden.
    let chart: KeywordRankingChart?

    init(
        _ keywords: RangedKeywords, options: KeywordWorkspaceOptions,
        now: Date = .now, calendar: Calendar = .current
    ) {
        let state = options.state
        let searchText = options.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let country = keywords.all.filter { options.storefront.matches($0.row.track.storefront) }
        let matching = country.filter { keyword in
            KeywordWorkspaceProjection.matches(keyword.row, searchText: searchText, state: state)
        }
        let rows = matching.filter { state.rank.matches($0.row) && $0.matches(state.change) }.map(\.row)
        let chartSelection = options.chartSelection
            ?? KeywordChartSelection(initialFor: country.map(\.row), visible: rows)

        keywordCount = country.count
        lastCheckedAt = country.lazy.compactMap(\.row.latestSnapshot?.searchedAt).max()
        showsPlatforms = Set(rows.map(\.track.platform)).count > 1
        figures = KeywordFigures(all: country, matching: matching, state: state)
        self.chartSelection = chartSelection
        canShowChart = Self.haveChecksOfTwoDays(country, calendar: calendar)
        chart = canShowChart && options.showsChart ? KeywordRankingChart(series: rows.compactMap { row in
            chartSelection.place(of: row.id).map { KeywordRankingChartSeries(row, place: $0) }
        }, now: now, calendar: calendar) : nil

        if options.sortOrder.contains(where: { $0.keyPath == \KeywordTablePresentationRow.chartSelectionSortValue }) {
            self.rows = rows
                .map { KeywordTablePresentationRow(row: $0, chartPlace: chartSelection.place(of: $0.id)) }
                .sorted(using: options.sortOrder)
        } else {
            let ids = Set(rows.map { ExactText($0.id) })
            self.rows = keywords.tableRows.filter { ids.contains(ExactText($0.id)) }.map { row in
                var row = row
                row.chartPlace = chartSelection.place(of: row.id)
                return row
            }
        }
    }

    /// Counts only keywords with a rank, because the others have no line.
    private static func haveChecksOfTwoDays(_ keywords: [RangedKeyword], calendar: Calendar) -> Bool {
        let checks = keywords.lazy.map(\.row).filter { !$0.trendPoints.isEmpty }.map(\.trendSnapshots)
        guard let first = checks.compactMap(\.first?.searchedAt).min(),
              let last = checks.compactMap(\.last?.searchedAt).max()
        else { return false }
        return !calendar.isDate(first, inSameDayAs: last)
    }
}
