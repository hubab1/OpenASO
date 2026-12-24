import Foundation

/// What the person chose for the keyword page.
struct KeywordWorkspaceOptions: Equatable {
    var storefront = StorefrontFilter.all
    var searchText = ""
    var state = KeywordWorkspaceState()
    /// The keywords in the chart. Nil stands for the ten best ones.
    var chartKeys: Set<ExactText>?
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

struct KeywordTablePresentationRow: Identifiable, Equatable {
    let row: KeywordWorkspaceRow
    var isSelectedForChart = false

    var id: String { row.id }
    var keywordSortValue: String { row.keywordSortValue }
    var lastUpdatedSortValue: Date { row.lastUpdatedSortValue }
    var storefrontSortValue: String { row.storefrontSortValue }
    var platformSortValue: Int { row.track.platform.tableSortValue }
    var popularitySortValue: Int { row.popularitySortValue }
    var positionSortValue: Int { row.positionSortValue }
    var trendSortValue: Int { row.trendSortValue }
    var chartSelectionSortValue: Int { isSelectedForChart ? 0 : 1 }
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

/// The keywords of one app with the searches of a date range as their trend.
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
    let chartKeys: Set<ExactText>
    let chart: KeywordRankingChart
    let summary: KeywordWorkspaceSummary

    init(_ keywords: RangedKeywords, options: KeywordWorkspaceOptions, now: Date = .now) {
        let storefrontRows = keywords.rows.filter { options.storefront.matches($0.track.storefront) }
        let rows = KeywordWorkspaceProjection.filteredRows(
            storefrontRows.filter { options.state.selectedPlatformFilter.matches($0.track.platform) },
            filters: options.filters
        )
        let chartKeys = options.chartKeys ?? Self.bestKeywords(in: rows)
        let series = rows.filter { chartKeys.contains(ExactText($0.id)) }.compactMap(KeywordRankingChartSeries.init)

        hasKeywords = !storefrontRows.isEmpty
        showsPlatforms = Set(rows.map(\.track.platform)).count > 1
        self.chartKeys = chartKeys
        chart = KeywordRankingChart(series: series, now: now)
        summary = KeywordWorkspaceSummary(rows: rows, charted: series)

        if options.sortOrder.contains(where: { $0.keyPath == \KeywordTablePresentationRow.chartSelectionSortValue }) {
            self.rows = rows
                .map { KeywordTablePresentationRow(row: $0, isSelectedForChart: chartKeys.contains(ExactText($0.id))) }
                .sorted(using: options.sortOrder)
        } else {
            let ids = Set(rows.map { ExactText($0.id) })
            self.rows = keywords.tableRows.filter { ids.contains(ExactText($0.id)) }.map { row in
                var row = row
                row.isSelectedForChart = chartKeys.contains(ExactText(row.id))
                return row
            }
        }
    }

    /// The ten best ranked keywords. Equal ranks go by popularity and then
    /// keep the order of `rows`, which is alphabetical.
    private static func bestKeywords(in rows: [KeywordWorkspaceRow]) -> Set<ExactText> {
        let candidates = rows.indices.filter { !rows[$0].trendPoints.isEmpty }.map { index in
            (rank: rows[index].positionSortValue, popularity: rows[index].popularitySortValue, index: index)
        }
        let best = candidates.sorted { ($0.rank, $1.popularity, $0.index) < ($1.rank, $0.popularity, $1.index) }
        return Set(best.prefix(10).map { ExactText(rows[$0.index].id) })
    }
}

private extension KeywordRankingChartSeries {
    /// Searches without a rank keep the last known one. Nil without any rank.
    init?(_ row: KeywordWorkspaceRow) {
        var lastRank: Int?
        let points = row.trendSnapshots.compactMap { search in
            lastRank = search.rank ?? lastRank
            return lastRank.map { Point(date: search.searchedAt, rank: $0) }
        }
        guard !points.isEmpty else { return nil }
        self.init(
            id: row.id,
            keyword: row.track.term,
            contextLabel: row.storefront?.flagEmoji ?? row.track.storefront.uppercased(),
            platform: row.track.platform,
            points: points
        )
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
