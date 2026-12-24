import SwiftUI

/// Everything the rating chart shows, worked out once. The chart draws itself,
/// because Swift Charts needs much longer to replace a line.
struct RatingsHistoryChart: Equatable {
    struct ValueTick: Equatable {
        let value: Double
        let label: String
    }

    let metric: RatingsMetric
    let points: [RatingHistoryPoint]
    let dates: ClosedRange<Date>
    let values: ClosedRange<Double>
    let dateTicks: [HistoryChartDateTick]
    let valueTicks: [ValueTick]

    /// Nil when the history, which begins with its oldest day, is empty.
    init?(_ history: [RatingHistoryPoint], metric: RatingsMetric, timeFrame: RatingsTimeFrame) {
        guard let first = history.first?.date, let last = history.last?.date else { return nil }
        let dates = max(first, timeFrame.cutoffDate(relativeTo: last))...last
        let points = history.filter { dates.contains($0.date) }
        let values = Self.values(of: metric, for: points.map(\.value))

        self.metric = metric
        self.points = points
        self.dates = dates
        self.values = values
        dateTicks = Self.dateTicks(in: dates, timeFrame: timeFrame)
        valueTicks = (0...4).map { index in
            let value = values.lowerBound + (values.upperBound - values.lowerBound) * Double(index) / 4
            return ValueTick(value: value, label: Self.label(of: metric, for: value))
        }
    }

    // MARK: Values

    private static func values(of metric: RatingsMetric, for values: [Double]) -> ClosedRange<Double> {
        let lowest = values.min() ?? 0
        let highest = values.max() ?? 0
        switch metric {
        case .ratingCount:
            return 0...(highest > 0 ? roundedUp(highest) : 100)
        case .averageRating:
            let lowerBound = min(max(lowest, 0), 5) - 1
            let upperBound = min(max(highest, 0), 5) + 1
            return max(lowerBound, 0)...min(upperBound, 5)
        }
    }

    /// The next 1, 2, 5 or 10 of the same size.
    private static func roundedUp(_ value: Double) -> Double {
        let magnitude = pow(10, floor(log10(value)))
        let digit = [1, 2, 5].first { value / magnitude <= $0 } ?? 10
        return digit * magnitude
    }

    private static func label(of metric: RatingsMetric, for value: Double) -> String {
        switch metric {
        case .ratingCount:
            value.formatted(.number.notation(.compactName).precision(.fractionLength(0...1)))
        case .averageRating:
            value.formatted(.number.precision(.fractionLength(0...1)))
        }
    }

    // MARK: Dates

    private static func dateTicks(in dates: ClosedRange<Date>, timeFrame: RatingsTimeFrame) -> [HistoryChartDateTick] {
        let calendar = Calendar.current
        let step: (unit: Calendar.Component, count: Int) = switch timeFrame {
        case .lastYear: (.month, 2)
        case .last6Months, .last3Months: (.month, 1)
        case .lastMonth: (.day, 7)
        case .last14Days: (.day, 2)
        case .last7Days: (.day, 1)
        }
        let format: Date.FormatStyle = switch timeFrame {
        case .lastYear, .last6Months: .dateTime.month(.abbreviated).year(.twoDigits)
        case .last3Months, .lastMonth: .dateTime.month(.abbreviated).day()
        case .last14Days, .last7Days: .dateTime.weekday(.abbreviated).day()
        }

        var ticks: [Date] = []
        var next: Date? = calendar.startOfDay(for: dates.lowerBound)
        while let date = next, date <= dates.upperBound {
            ticks.append(date)
            next = calendar.date(byAdding: step.unit, value: step.count, to: date)
        }
        if let last = ticks.last, !calendar.isDate(last, inSameDayAs: dates.upperBound) {
            ticks.append(dates.upperBound)
        }
        return ticks.map { HistoryChartDateTick(date: $0, label: $0.formatted(format)) }
    }
}

struct RatingsHistoryChartView: View, Equatable {
    /// Room for the upper half of the highest value's label.
    private static let verticalOverflow: CGFloat = 8
    /// The first date line marks the beginning of a day, the first value its noon.
    private static let leadingOverflow: CGFloat = 28

    let chart: RatingsHistoryChart

    var body: some View {
        Canvas { context, size in
            context.translateBy(x: Self.leadingOverflow, y: Self.verticalOverflow)
            let values = chart.valueTicks.map { (value: $0.value, label: HistoryChartAxes.label($0.label, in: context)) }
            let axes = HistoryChartAxes(
                size: CGSize(width: size.width - Self.leadingOverflow, height: size.height - 2 * Self.verticalOverflow),
                valueLabels: values.map(\.label)
            )
            axes.drawDates(chart.dateTicks, in: context) { x($0, in: axes.plot) }
            for (value, label) in values {
                axes.drawValueLine(at: y(value, in: axes.plot), in: context)
                axes.drawValue(label, at: y(value, in: axes.plot), in: context)
            }

            let points = chart.points.map { CGPoint(x: x($0.date, in: axes.plot), y: y($0.value, in: axes.plot)) }
            context.stroke(Path { $0.addLines(points) }, with: .color(.blue), lineWidth: 2)
            context.fill(.dots(at: points, area: 24), with: .color(.blue))
        }
        .padding(.vertical, -Self.verticalOverflow)
        .padding(.leading, -Self.leadingOverflow)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(chart.metric.title) over time")
        .accessibilityChartDescriptor(descriptor)
    }

    /// A single day is in the middle.
    private func x(_ date: Date, in plot: CGRect) -> CGFloat {
        let length = chart.dates.upperBound.timeIntervalSince(chart.dates.lowerBound)
        guard length > 0 else { return plot.midX }
        return plot.minX + plot.width * date.timeIntervalSince(chart.dates.lowerBound) / length
    }

    private func y(_ value: Double, in plot: CGRect) -> CGFloat {
        let share = (value - chart.values.lowerBound) / (chart.values.upperBound - chart.values.lowerBound)
        return plot.maxY - plot.height * share
    }

    private var descriptor: HistoryChartDescriptor {
        HistoryChartDescriptor(
            title: "\(chart.metric.title) over time",
            dates: chart.dates,
            dateTicks: chart.dateTicks,
            valueTitle: chart.metric.title,
            values: chart.values,
            valueTicks: chart.valueTicks.map(\.value),
            describeValue: { $0.formatted(.number.precision(.fractionLength(0...2))) },
            lines: [.init(name: chart.metric.title, points: chart.points.map { ($0.date, $0.value) })]
        )
    }
}
