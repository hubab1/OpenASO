import Foundation

/// What Ranking History shows of one keyword in one period.
struct KeywordRankingHistory: Equatable {
    struct Point: Equatable {
        /// Its place in `timeline.columns`.
        let column: Int
        /// Nil when the check didn't find the app.
        let rank: Int?
        let isFromSearchService: Bool
        /// Nobody can tell how the app got here from the check before: days
        /// without a check are between them, or the ranks have different sources.
        let isUncertain: Bool
    }

    /// One of the numbers above the chart.
    struct Figure: Equatable {
        /// "Now", "Best" or "30 days ago".
        let title: String
        /// "#5", "#18*" from the search service, or "Not ranked".
        let value: String
    }

    let timeline: HistoryTimeline
    /// The checks of the period, oldest first.
    let points: [Point]
    /// Nil when no check of the period found the app.
    let scale: RankScale?
    let figures: [Figure]
    /// "Not ranked since 15 Dec, was #22 before". Nil when the last check found the app.
    let loss: String?
    /// "Found in 20 of 30 checks".
    let summary: String
    /// Explains the ranks with a "*".
    let note: String?

    /// - Parameter row: With its complete history.
    init(_ row: KeywordWorkspaceRow, period: Period, now: Date = .now, calendar: Calendar = .current) {
        let start = period.start(endingAt: now, calendar: calendar)
        let checks = row.limitingTrend(to: start).trendSnapshots
        let (timeline, columns) = HistoryTimeline.arranging([checks.map(\.searchedAt)], now: now, calendar: calendar)
        self.timeline = timeline
        points = Self.points(for: checks, columns: columns.first ?? [], timeline: timeline)

        let ranks = checks.compactMap(\.rank)
        scale = ranks.min().flatMap { best in ranks.max().map { .even(for: best...$0) } }
        figures = Self.figures(for: checks, in: period, from: start, now: now, timeline: timeline)
        loss = Self.loss(in: row.trendSnapshots, timeline: timeline)
        summary = "Found in \(ranks.count.formatted()) of \(DisplayText.count(checks.count, "check"))"
        note = checks.contains(where: \.isFromSearchService)
            ? "* \(RankText.searchServiceNote(for: [row.track.platform]))" : nil
    }

    private static func points(
        for checks: [KeywordRankingCrawlSummary], columns: [Int], timeline: HistoryTimeline
    ) -> [Point] {
        var previous: (rank: CheckedRank, day: Int)?
        return zip(checks, columns).map { check, column in
            let current = (rank: CheckedRank(rank: check.rank, source: check.source), day: timeline.day(ofColumn: column))
            defer { previous = current }
            let isUncertain = previous.map { previous in
                current.day - previous.day > 1 || RankChange.between(previous.rank, current.rank) == nil
            }
            return Point(
                column: column, rank: check.rank, isFromSearchService: check.isFromSearchService,
                isUncertain: isUncertain ?? false
            )
        }
    }

    // MARK: - Texts

    private static func figures(
        for checks: [KeywordRankingCrawlSummary], in period: Period, from start: Date?, now: Date, timeline: HistoryTimeline
    ) -> [Figure] {
        guard let first = checks.first, let last = checks.last else { return [] }
        /// Checks run once a day, so one this close belongs to that moment.
        func isClose(_ check: KeywordRankingCrawlSummary, to date: Date) -> Bool {
            abs(check.searchedAt.timeIntervalSince(date)) < 36 * 3_600
        }

        var figures = [
            Figure(title: isClose(last, to: now) ? "Now" : timeline.dayText(for: last.searchedAt), value: RankText.marked(last))
        ]
        if let best = checks.filter({ $0.rank != nil }).min(by: { ($0.rank ?? 0) < ($1.rank ?? 0) }) {
            figures.append(Figure(title: "Best", value: RankText.marked(best)))
        }
        if checks.count > 1 {
            let title = start.flatMap { isClose(first, to: $0) ? "\(period.shortTitle.lowercased()) ago" : nil }
            figures.append(Figure(title: title ?? timeline.title(ofColumn: 0), value: RankText.marked(first)))
        }
        return figures
    }

    /// - Parameter checks: The complete history, because the app can be gone for longer than the period.
    private static func loss(in checks: [KeywordRankingCrawlSummary], timeline: HistoryTimeline) -> String? {
        guard
            let lastFound = checks.lastIndex(where: { $0.rank != nil }), lastFound + 1 < checks.count,
            let rank = checks[lastFound].rank
        else { return nil }
        let day = timeline.dayText(for: checks[lastFound + 1].searchedAt, today: "today")
        return "Not ranked since \(day), was #\(rank) before"
    }
}
