import Foundation

/// A keyword that is ticked for the chart.
struct KeywordRankingChartSeries {
    /// With the checks of the chosen period.
    let row: KeywordWorkspaceRow
    /// Decides the colour of the line.
    let place: Int

    init(_ row: KeywordWorkspaceRow, place: Int) {
        self.row = row
        self.place = place
    }
}

/// Everything the ranking chart shows, worked out once for a set of keywords.
/// The chart draws itself, because Swift Charts needs 30 to 120 ms to replace
/// ten lines and the chart changes with every search, filter and app.
struct KeywordRankingChart: Equatable {
    /// One check of a keyword.
    struct Point: Equatable {
        /// Its place in `timeline.columns`.
        let column: Int
        /// Nil when the check didn't find the app.
        let rank: Int?
        let isFromSearchService: Bool
        /// False when the check before had another source, so that nobody can
        /// tell whether the app moved.
        let isComparable: Bool
    }

    struct Line: Identifiable, Equatable {
        let id: ExactText
        let keyword: String
        let country: StorefrontDefinition
        let platform: AppPlatform
        /// Decides the colour.
        let place: Int
        /// The checks of the period, oldest first.
        let points: [Point]
        /// Can be older than the period. Nil when the keyword was never checked.
        let latestCheck: KeywordRankingCrawlSummary?

        /// The keyword with everything that tells it from others with the same words.
        var fullName: String { "\(keyword), \(country.name), \(platform.displayName)" }
    }

    let lines: [Line]
    let timeline: HistoryTimeline
    /// Nil when no check found the app.
    let scale: RankScale?
    /// One sentence for people who can't see the lines.
    let summary: String

    init(series: [KeywordRankingChartSeries], now: Date = .now, calendar: Calendar = .current) {
        let (timeline, columns) = HistoryTimeline.arranging(
            series.map { $0.row.trendSnapshots.map(\.searchedAt) }, now: now, calendar: calendar
        )
        lines = zip(series, columns).map(Line.init)
        self.timeline = timeline
        let ranks = lines.flatMap { $0.points.compactMap(\.rank) }
        scale = ranks.min().flatMap { best in ranks.max().map { .logarithmic(for: best...$0) } }
        summary = Self.summary(of: series.map(\.row), timeline: timeline)
    }

    private static func summary(of rows: [KeywordWorkspaceRow], timeline: HistoryTimeline) -> String {
        let keywords = DisplayText.count(rows.count, "keyword")
        guard let start = timeline.columns.first?.date else { return "\(keywords), no checks in this period" }

        var up = 0, down = 0, unchanged = 0, droppedOut = 0
        for row in rows {
            switch row.movement {
            case .up, .new: up += 1
            case .down: down += 1
            case .same: unchanged += 1
            case .droppedOut: droppedOut += 1
            case nil: break
            }
        }
        let changes = [(up, "went up"), (down, "went down"), (droppedOut, "dropped out"), (unchanged, "unchanged")]
            .filter { count, _ in count > 0 }
            .map { count, change in "\(count) \(change)" }
        let period = "\(keywords) since \(timeline.dayText(for: start, today: "today"))"
        return changes.isEmpty ? period : "\(period): \(changes.joined(separator: ", "))"
    }
}

private extension KeywordRankingChart.Line {
    /// - Parameter columns: The place of each check in the timeline.
    init(_ series: KeywordRankingChartSeries, columns: [Int]) {
        let row = series.row
        var previous: CheckedRank?
        let points = zip(row.trendSnapshots, columns).map { check, column in
            let rank = CheckedRank(rank: check.rank, source: check.source)
            defer { previous = rank }
            return KeywordRankingChart.Point(
                column: column,
                rank: check.rank,
                isFromSearchService: check.isFromSearchService,
                isComparable: previous.map { RankChange.between($0, rank) != nil } ?? true
            )
        }
        self.init(
            id: ExactText(row.id),
            keyword: row.track.term,
            country: row.storefront ?? StorefrontCatalog.country(row.track.storefront),
            platform: row.track.platform,
            place: series.place,
            points: points,
            latestCheck: row.latestSnapshot
        )
    }
}

extension KeywordRankingCrawlSummary {
    /// The App Store's page can show the app at another place.
    var isFromSearchService: Bool {
        rank != nil && source.origin(ofRank: rank) == .iTunesFallback
    }
}
