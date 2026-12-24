import Foundation

/// Everything the overview shows for one country or all of them, worked out once per change.
struct RatingsOverview: Equatable, Sendable {
    /// A country in the table.
    struct Row: Identifiable, Equatable, Sendable {
        /// The country code.
        let id: String
        let name: String
        let count: Int?
        let change: RatingsTrend.Change?
        /// The day that the change counts from.
        let comparedWith: Date?
        let average: Double?
        let checkedAt: Date

        /// For sorting. Nil when there is nothing to compare.
        var changeOfCount: Double? {
            if case .by(let difference) = change { difference } else { nil }
        }
    }

    /// Why there is no line to draw.
    enum MissingChart: Equatable {
        /// A line needs a second day.
        case oneDay
        /// The last check is older than the period.
        case notChecked
        case noRatings
        /// Nothing is saved for the chosen country. That is also so when the
        /// App Store has no page for the app there.
        case unknownCountry(StorefrontDefinition)
    }

    /// Every country with ratings, the one with the most first. They stay when a single one is chosen.
    let rows: [Row]
    /// Nil for all countries.
    let countryCode: String?
    let count: RatingsTrend
    let average: RatingsTrend
    let charts: [RatingsMetric: RatingsChart]
    /// The check that the numbers have waited for the longest, nil when
    /// all countries were checked together or a single one is chosen.
    let oldestCheck: Date?
    /// The last check of the chosen country, or of any.
    let lastCheck: Date?

    init(
        _ ratings: AppRatings, countryCode: String? = nil, period: Period,
        today: Date = .now, calendar: Calendar = .current
    ) {
        func trend(_ metric: RatingsMetric, of checks: [AppRatings.Check]) -> RatingsTrend {
            RatingsTrend(metric, of: checks, period: period, today: today, calendar: calendar)
        }

        rows = ratings.countries.compactMap { code, checks -> Row? in
            // A country that lost all its ratings stays, because the total lost them, too.
            guard let last = checks.last, checks.contains(where: \.rating.hasRatings) else { return nil }
            let trend = trend(.ratingCount, of: checks)
            return Row(
                id: code,
                name: StorefrontCatalog.country(code).name,
                count: last.rating.count,
                change: trend.change,
                comparedWith: trend.comparedWith,
                average: last.rating.average,
                checkedAt: last.date
            )
        }
        .sorted {
            let (count, otherCount) = ($0.count ?? 0, $1.count ?? 0)
            return count == otherCount ? $0.name.localizedStandardCompare($1.name) == .orderedAscending : count > otherCount
        }

        let checks = ratings.checks(in: countryCode)
        self.countryCode = countryCode
        count = trend(.ratingCount, of: checks)
        average = trend(.averageRating, of: checks)
        charts = [.ratingCount: RatingsChart(count), .averageRating: RatingsChart(average)].compactMapValues(\.self)
        lastCheck = checks.last?.date

        // A refresh of all countries takes some minutes.
        let checkDates = rows.map(\.checkedAt)
        oldestCheck = if countryCode == nil, let oldest = checkDates.min(), let newest = checkDates.max(),
            newest.timeIntervalSince(oldest) > 3_600 { oldest } else { nil }
    }

    func trend(of metric: RatingsMetric) -> RatingsTrend {
        metric == .ratingCount ? count : average
    }

    /// What the page says when `charts` has none for the metric.
    func missingChart(of metric: RatingsMetric) -> MissingChart {
        if let countryCode, lastCheck == nil { return .unknownCountry(StorefrontCatalog.country(countryCode)) }
        let trend = trend(of: metric)
        return switch trend.change {
        case .notChecked: .notChecked
        case .new where trend.value != 0: .oneDay
        case .new, .by, nil: .noRatings
        }
    }
}

private extension AppRatings.Rating {
    /// The App Store sometimes tells the average without the number.
    var hasRatings: Bool {
        count.map { $0 > 0 } ?? (average != nil)
    }
}
