import Foundation

enum RatingsMetric: CaseIterable, Identifiable, Sendable {
    case ratingCount
    case averageRating

    var id: Self { self }

    var title: String {
        switch self {
        case .ratingCount: "Ratings Count"
        case .averageRating: "Average Rating"
        }
    }

    func value(of rating: AppRatings.Rating) -> Double? {
        switch self {
        case .ratingCount: rating.count.map(Double.init)
        case .averageRating: rating.average
        }
    }

    /// As the page writes it, so that a change fits the numbers on screen.
    func rounded(_ value: Double) -> Double {
        switch self {
        case .ratingCount: value.rounded()
        case .averageRating: (value * 100).rounded() / 100
        }
    }

    /// "22,992" or "4.95".
    func text(_ value: Double) -> String {
        rounded(value).formatted(.number.precision(.fractionLength(self == .ratingCount ? 0 : 2)))
    }
}

struct RatingHistoryPoint: Equatable, Sendable {
    let date: Date
    let value: Double
}

/// One number of an app's ratings over a period. The chart draws it, and the
/// change next to the number compares its two ends, so both always agree.
struct RatingsTrend: Equatable, Sendable {
    enum Change: Equatable, Sendable {
        /// 0 when nothing changed.
        case by(Double)
        /// There is only one day so far.
        case new
        /// The last check is older than the period.
        case notChecked
    }

    let metric: RatingsMetric
    let period: Period
    /// Oldest first. It begins with the last check until the period began, or with the first one of all.
    let points: [RatingHistoryPoint]
    /// Nil without any value.
    let change: Change?

    /// Whether the last point is from today.
    let endsToday: Bool
    private let today: Date
    /// Whether the first point is from the day on which the period began.
    private let coversPeriod: Bool

    init(
        _ metric: RatingsMetric, of checks: [AppRatings.Check], period: Period,
        today: Date = .now, calendar: Calendar = .current
    ) {
        let firstDay = period.start(endingAt: today, calendar: calendar).flatMap { calendar.dateInterval(of: .day, for: $0) }
        let first = firstDay.flatMap { day in checks.lastIndex { $0.date < day.end } } ?? 0
        let points = checks[first...].compactMap { check in
            metric.value(of: check.rating).map { RatingHistoryPoint(date: check.date, value: $0) }
        }

        self.metric = metric
        self.period = period
        self.points = points
        endsToday = points.last.map { calendar.isDate($0.date, inSameDayAs: today) } ?? false
        self.today = today
        coversPeriod = points.first.map { point in firstDay.map { point.date >= $0.start && point.date < $0.end } ?? false } ?? false
        change = if let oldest = points.first, let newest = points.last {
            if points.count > 1 {
                .by(metric.rounded(metric.rounded(newest.value) - metric.rounded(oldest.value)))
            } else {
                first == 0 ? .new : .notChecked
            }
        } else {
            nil
        }
    }

    var value: Double? { points.last?.value }

    /// When the value was found that the change counts from.
    var comparedWith: Date? {
        if case .by = change { points.first?.date } else { nil }
    }

    // MARK: Texts

    /// "in the last 12 months", or "since 26 Aug" when there is no check from the day the period began.
    var span: String { span(month: .abbreviated) }

    /// The change next to its arrow, such as "4,931 since 26 Aug". Nil when there is nothing to compare.
    var changeText: String? {
        switch change {
        case .by(0): "No change \(span)"
        case .by(let difference): "\(metric.text(abs(difference))) \(span)"
        case .new, .notChecked, nil: nil
        }
    }

    /// For VoiceOver, such as "22,992 ratings, 4,931 more since 26 August".
    /// - Parameter place: Such as "in Germany", nil for all countries.
    func spokenText(place: String? = nil) -> String {
        let place = place.map { " \($0)" } ?? ""
        guard let value else {
            return metric == .ratingCount ? "Number of ratings\(place) not known" : "Average rating\(place) not known"
        }
        let number = switch metric {
        case .ratingCount: "\(DisplayText.count(Int(value), "rating"))\(place)"
        case .averageRating: "Average rating\(place) \(metric.text(value))"
        }
        return [number, spokenChange].compactMap(\.self).joined(separator: ", ")
    }

    private var spokenChange: String? {
        guard case .by(let difference) = change else {
            return change == .notChecked ? "not checked \(inPeriod)" : nil
        }
        let span = span(month: .wide)
        guard difference != 0 else { return "no change \(span)" }
        let amount = metric.text(abs(difference))
        return switch metric {
        case .ratingCount: "\(amount) \(difference > 0 ? "more" : "fewer") \(span)"
        case .averageRating: "\(difference > 0 ? "up" : "down") \(amount) \(span)"
        }
    }

    private var inPeriod: String { "in the \(period.title.lowercased())" }

    private func span(month: Date.FormatStyle.Symbol.Month) -> String {
        guard !coversPeriod, let first = points.first?.date else { return inPeriod }
        let day = Date.FormatStyle.dateTime.day().month(month)
        let isThisYear = Calendar.current.isDate(first, equalTo: today, toGranularity: .year)
        return "since \(first.formatted(isThisYear ? day : day.year()))"
    }
}
