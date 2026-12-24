import Foundation

/// What the person chose for the keyword page.
struct KeywordWorkspaceOptions: Equatable {
    var storefront = StorefrontFilter.all
    var searchText = ""
    var state = KeywordWorkspaceState()
    /// The keywords in the chart. Nil stands for the ten best ones.
    var chartSelection: KeywordChartSelection?
    var sortOrder = [KeyPathComparator(\KeywordTablePresentationRow.positionSortValue)]

    fileprivate var filters: KeywordWorkspaceProjection.Filters {
        KeywordWorkspaceProjection.Filters(
            searchText: searchText,
            popularityRange: state.popularityFilterRange,
            difficultyRange: state.difficultyFilterRange,
            positionRange: state.positionFilterRange,
            changeRange: state.changeFilterRange,
            showsOnlyChangedKeywords: state.showsOnlyChangedKeywords
        )
    }
}

/// The keywords of one app with the checks of the chosen period.
struct RangedKeywords {
    /// Best rank first.
    let rows: [KeywordWorkspaceRow]
    /// In the order of the table.
    let tableRows: [KeywordTablePresentationRow]
    private let cutoff: Date?
    private let oldestSearch: Date?

    init(
        _ rows: [KeywordWorkspaceRow], since cutoff: Date?,
        sortOrder: [KeyPathComparator<KeywordTablePresentationRow>]
    ) {
        let rows = rows.map { $0.limitingTrend(to: cutoff) }
        self.rows = rows
        tableRows = rows.map { KeywordTablePresentationRow(row: $0) }.sorted(using: sortOrder)
        self.cutoff = cutoff
        oldestSearch = rows.lazy.compactMap { $0.trendSnapshots.first?.searchedAt }.min()
    }

    /// Whether a later cutoff leaves the same searches.
    func holds(since newCutoff: Date?) -> Bool {
        guard let cutoff, let newCutoff else { return cutoff == newCutoff }
        return newCutoff >= cutoff && oldestSearch.map { newCutoff <= $0 } != false
    }
}

/// Everything the keyword page shows for a set of options.
struct KeywordWorkspacePage {
    /// False when the app tracks nothing in the chosen country.
    let hasKeywords: Bool
    let rows: [KeywordTablePresentationRow]
    let showsPlatforms: Bool
    let chartSelection: KeywordChartSelection
    let chart: KeywordRankingChart
    let summary: KeywordWorkspaceSummary

    init(_ keywords: RangedKeywords, options: KeywordWorkspaceOptions, now: Date = .now) {
        let storefrontRows = keywords.rows.filter { options.storefront.matches($0.track.storefront) }
        let rows = KeywordWorkspaceProjection.filteredRows(
            storefrontRows.filter { options.state.selectedPlatformFilter.matches($0.track.platform) },
            filters: options.filters
        )
        let chartSelection = options.chartSelection ?? KeywordChartSelection(initialFor: rows)
        let series = rows.compactMap { row in
            chartSelection.place(of: row.id).flatMap { KeywordRankingChartSeries(row, place: $0) }
        }

        hasKeywords = !storefrontRows.isEmpty
        showsPlatforms = Set(rows.map(\.track.platform)).count > 1
        self.chartSelection = chartSelection
        chart = KeywordRankingChart(series: series, now: now)
        summary = KeywordWorkspaceSummary(rows: rows, charted: series)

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
}

/// The numbers next to the chart.
struct KeywordWorkspaceSummary: Equatable {
    // The keywords in the chart.
    var bestRank: Int?
    var bestKeyword: String?
    var medianRank: Double?
    var chartedCount = 0
    /// Keywords with another rank than in the search before.
    var changedCount = 0

    // All keywords in the table.
    var top5Count = 0
    var top25Count = 0
    var top100Count = 0
    var outsideTop100Count = 0
    var improvedCount = 0
    var declinedCount = 0
    var unchangedCount = 0

    init(rows: [KeywordWorkspaceRow], charted: [KeywordRankingChartSeries]) {
        let latest = charted.compactMap { series in series.points.last.map { (series.keyword, $0.rank) } }
        let best = latest.min { lhs, rhs in
            lhs.1 == rhs.1 ? lhs.0.localizedCaseInsensitiveCompare(rhs.0) == .orderedAscending : lhs.1 < rhs.1
        }
        bestRank = best?.1
        bestKeyword = best?.0
        medianRank = Self.median(latest.map(\.1))
        chartedCount = latest.count
        changedCount = charted.count { $0.points.count > 1 && $0.points[$0.points.count - 2].rank != $0.points.last?.rank }

        for row in rows {
            guard let last = row.trendSnapshots.last?.countedRank else { continue }
            switch last {
            case ...5: top5Count += 1
            case ...25: top25Count += 1
            case ...100: top100Count += 1
            default: outsideTop100Count += 1
            }
            guard row.trendSnapshots.count > 1, let first = row.trendSnapshots.first?.countedRank else { continue }
            if last < first {
                improvedCount += 1
            } else if last > first {
                declinedCount += 1
            } else {
                unchangedCount += 1
            }
        }
    }

    private static func median(_ values: [Int]) -> Double? {
        guard !values.isEmpty else { return nil }
        let values = values.sorted()
        let middle = values.count / 2
        return values.count.isMultiple(of: 2) ? Double(values[middle - 1] + values[middle]) / 2 : Double(values[middle])
    }
}

private extension KeywordRankingCrawlSummary {
    var countedRank: Int {
        KeywordInsightsSummary.normalizedRank(rank, resultCount: resultCount)
    }
}
