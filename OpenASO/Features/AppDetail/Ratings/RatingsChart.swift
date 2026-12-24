import Foundation

/// Everything the rating chart draws, worked out once.
struct RatingsChart: Equatable, Sendable {
    struct ValueTick: Equatable, Sendable {
        let value: Double
        let label: String
    }

    struct DateTick: Equatable, Sendable {
        let date: Date
        let label: String
    }

    let metric: RatingsMetric
    let points: [RatingHistoryPoint]
    let dates: ClosedRange<Date>
    /// Fits the points, with a little space above and below.
    let values: ClosedRange<Double>
    let valueTicks: [ValueTick]
    private let endsToday: Bool

    /// Nil before the second day, because one point makes no line.
    init?(_ trend: RatingsTrend) {
        guard trend.points.count > 1, let first = trend.points.first, let last = trend.points.last else { return nil }
        let lowest = trend.points.map(\.value).min() ?? 0
        let highest = trend.points.map(\.value).max() ?? 0
        let ticks = Self.roundValues(from: lowest, to: highest, metric: trend.metric)
        let space = ((ticks.last ?? 0) - (ticks.first ?? 0)) * 0.05

        metric = trend.metric
        points = trend.points
        dates = first.date...last.date
        values = min(ticks.first ?? 0, lowest - space)...max(ticks.last ?? 1, highest + space)
        valueTicks = zip(ticks, Self.labels(for: ticks, metric: trend.metric)).map(ValueTick.init)
        endsToday = trend.endsToday
    }

    func point(nearestTo date: Date) -> RatingHistoryPoint? {
        points.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
    }

    /// For VoiceOver, such as "From 18,061 on 26 Aug 2026 to 22,992 on 24 Dec 2026".
    var summary: String {
        guard let first = points.first, let last = points.last else { return "" }
        return "From \(metric.text(first.value)) on \(DisplayText.day(first.date))"
            + " to \(metric.text(last.value)) on \(DisplayText.day(last.date))"
    }

    // MARK: Values

    /// Two to five round numbers around the values. Neighbours are at least one
    /// rating or 0.01 stars apart, because nothing lies between them on the page.
    private static func roundValues(from lowest: Double, to highest: Double, metric: RatingsMetric) -> [Double] {
        let highestPossible = metric == .ratingCount ? Double.infinity : 5
        var magnitude = metric == .ratingCount ? 1 : 0.01
        while true {
            for step in [magnitude, 2 * magnitude, 5 * magnitude] {
                // 4.9 / 0.02 is a little less than 245.
                var first = (lowest / step + 1e-9).rounded(.down)
                var last = (highest / step - 1e-9).rounded(.up)
                guard last - first <= 4 else { continue }
                if first == last {
                    // A line that stays the same runs through the middle.
                    first = max(first - 1, 0)
                    last += 1
                }
                return stride(from: first, through: last, by: 1).map { metric.rounded($0 * step) }.filter { $0 <= highestPossible }
            }
            magnitude *= 10
        }
    }

    /// "24K" or "2.56M" when no digit gets lost, otherwise "24,150".
    private static func labels(for ticks: [Double], metric: RatingsMetric) -> [String] {
        let million = 1_000_000.0
        guard metric == .ratingCount, let highest = ticks.last, highest >= 10_000,
              let digitsOfThousands = commonDigits(of: ticks.filter { $0 < million }, in: 1_000, atMost: 1),
              let digitsOfMillions = commonDigits(of: ticks.filter { $0 >= million }, in: 1_000_000, atMost: 2)
        else { return ticks.map(metric.text) }

        return ticks.map { tick in
            let digits = tick == 0 ? 0 : tick < million ? digitsOfThousands : digitsOfMillions
            return tick.formatted(.number.notation(.compactName).precision(.fractionLength(digits)))
        }
    }

    /// How many digits all these numbers have after the point when they are
    /// written in thousands or millions. Nil when that is more than `most`.
    private static func commonDigits(of ticks: [Double], in unit: Int, atMost most: Int) -> Int? {
        var step = unit
        for digits in 0...most {
            if ticks.allSatisfy({ Int($0) % step == 0 }) { return digits }
            step /= 10
        }
        return nil
    }

    // MARK: Dates

    /// The first and the last day, and round dates between them.
    /// - Parameter count: How many round dates there is room for.
    func dateTicks(atMost count: Int, calendar: Calendar = .current) -> [DateTick] {
        var year = calendar.component(.year, from: dates.lowerBound)
        /// Names the year when it is another one than before.
        func label(_ date: Date) -> String {
            let labelYear = calendar.component(.year, from: date)
            defer { year = labelYear }
            let day = Date.FormatStyle.dateTime.day().month(.abbreviated)
            return date.formatted(labelYear == year ? day : day.year())
        }

        let first = DateTick(date: dates.lowerBound, label: DisplayText.day(dates.lowerBound))
        let between = roundDates(atMost: count, calendar: calendar).map { DateTick(date: $0, label: label($0)) }
        let last = DateTick(date: dates.upperBound, label: endsToday ? "Today" : label(dates.upperBound))
        return [first] + between + [last]
    }

    /// The beginnings of days, weeks, months or years.
    private func roundDates(atMost count: Int, calendar: Calendar) -> [Date] {
        let days = dates.upperBound.timeIntervalSince(dates.lowerBound) / 86_400
        let steps: [(unit: Calendar.Component, length: Int, days: Double)] = [
            (.day, 1, 1), (.day, 2, 2), (.weekOfYear, 1, 7), (.weekOfYear, 2, 14)
        ] + [1, 2, 3, 6, 12, 24, 60, 120].map { (.month, $0, Double($0) * 30.44) }
        guard count > 0, let step = steps.first(where: { days / $0.days <= Double(count) }),
              let start = calendar.dateInterval(of: step.unit, for: dates.lowerBound)?.start
        else { return [] }

        // Two, three or six months begin with January.
        let month = calendar.dateComponents([.year, .month], from: start)
        let monthNumber = (month.year ?? 0) * 12 + (month.month ?? 1) - 1
        let offset = step.unit == .month ? step.length - monthNumber % step.length : step.length

        var result: [Date] = []
        var next = calendar.date(byAdding: step.unit, value: offset, to: start)
        while let date = next, date < dates.upperBound {
            result.append(date)
            next = calendar.date(byAdding: step.unit, value: step.length, to: date)
        }
        return result
    }
}
