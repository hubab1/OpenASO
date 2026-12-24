import SwiftUI

/// The history of one number. It draws itself, because Swift Charts needs much
/// longer to replace a line.
struct RatingsChartView: View {
    let chart: RatingsChart

    /// Where the pointer is.
    @State private var pointerX: CGFloat?

    var body: some View {
        RatingsChartLine(chart: chart)
            .equatable()
            .id(chart.summary)
            .overlay {
                if let pointerX { RatingsChartPointer(chart: chart, x: pointerX) }
            }
            .contentShape(.rect)
            .onContinuousHover { phase in
                if case .active(let location) = phase { pointerX = location.x } else { pointerX = nil }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(chart.metric.title) over time")
            .accessibilityValue(chart.summary)
            .accessibilityChartDescriptor(descriptor)
    }

    private var descriptor: HistoryChartDescriptor {
        HistoryChartDescriptor(
            title: "\(chart.metric.title) over time",
            dates: chart.dates,
            dateTicks: [],
            valueTitle: chart.metric.title,
            values: chart.values,
            valueTicks: chart.valueTicks.map(\.value),
            describeValue: chart.metric.text,
            lines: [.init(name: chart.metric.title, points: chart.points.map { ($0.date, $0.value) })]
        )
    }
}

private struct RatingsChartLine: View, Equatable {
    /// How far apart round dates are at least.
    private static let dateWidth: CGFloat = 74

    let chart: RatingsChart

    var body: some View {
        Canvas { context, size in
            let layout = RatingsChartLayout(chart, size: size, in: &context)
            for (tick, label) in layout.valueLabels {
                layout.axes.drawValueLine(at: layout.y(tick.value), in: context)
                layout.axes.drawValue(label, at: layout.y(tick.value), in: context)
            }
            drawDates(layout, in: context)
            context.stroke(
                Path { $0.addLines(chart.points.map(layout.position)) },
                with: .color(.accentColor),
                style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
            )
        }
    }

    /// The labels of the first and the last day always have room. A round date
    /// that would touch its neighbours is left out.
    private func drawDates(_ layout: RatingsChartLayout, in context: GraphicsContext) {
        let ticks = chart.dateTicks(atMost: Int(layout.plot.width / Self.dateWidth))
        let labels = ticks.map { RatingsChartLayout.label($0.label, in: context) }
        let widths = labels.map { $0.measure(in: layout.plot.size).width }
        guard let lastWidth = widths.last else { return }
        let lastX = layout.plot.maxX - 4 - lastWidth

        var end = -CGFloat.infinity
        for index in ticks.indices {
            let isLast = index == ticks.count - 1
            let x = layout.x(ticks[index].date)
            let labelX = isLast ? lastX : x + 4
            guard isLast || index == 0 || (x > end + 6 && labelX + widths[index] < lastX - 10) else { continue }

            context.stroke(
                Path { $0.addLines([CGPoint(x: x, y: layout.plot.minY), CGPoint(x: x, y: layout.plot.maxY + 18)]) },
                with: .style(.tertiary),
                style: StrokeStyle(lineWidth: 0.5, dash: [3, 3])
            )
            context.draw(labels[index], at: CGPoint(x: labelX, y: layout.plot.maxY + 4), anchor: .topLeading)
            end = labelX + widths[index]
        }
    }
}

/// The value nearest to the pointer, with its day.
struct RatingsChartPointer: View {
    let chart: RatingsChart
    let x: CGFloat

    var body: some View {
        Canvas { context, size in
            let layout = RatingsChartLayout(chart, size: size, in: &context)
            guard let point = chart.point(nearestTo: layout.date(at: x)) else { return }
            let position = layout.position(point)

            context.stroke(
                Path { $0.addLines([CGPoint(x: position.x, y: layout.plot.minY), CGPoint(x: position.x, y: layout.plot.maxY)]) },
                with: .style(.secondary),
                lineWidth: 1
            )
            context.fill(.dots(at: [position], area: 60), with: .color(.accentColor))

            let value = Text(chart.metric.text(point.value)).font(.callout.weight(.semibold)).monospacedDigit()
            let day = Text(DisplayText.day(point.date)).font(.subheadline).foregroundStyle(.caption)
            let text = context.resolve(Text("\(value)  \(day)"))
            let width = text.measure(in: size).width
            let textX = min(max(position.x - width / 2, 0), size.width - width)
            context.draw(text, at: CGPoint(x: textX, y: layout.plot.minY - 6), anchor: .bottomLeading)
        }
        .allowsHitTesting(false)
    }
}

/// Where everything in the chart lies. The line and the pointer share it.
private struct RatingsChartLayout {
    /// Room above the lines for what the pointer shows.
    private static let top: CGFloat = 22

    let chart: RatingsChart
    let axes: HistoryChartAxes
    let valueLabels: [(tick: RatingsChart.ValueTick, label: GraphicsContext.ResolvedText)]

    var plot: CGRect { axes.plot }

    init(_ chart: RatingsChart, size: CGSize, in context: inout GraphicsContext) {
        context.translateBy(x: 0, y: Self.top)
        let context = context
        self.chart = chart
        valueLabels = chart.valueTicks.map { ($0, Self.label($0.label, in: context)) }
        axes = HistoryChartAxes(
            size: CGSize(width: size.width, height: size.height - Self.top), valueLabels: valueLabels.map(\.label)
        )
    }

    static func label(_ text: String, in context: GraphicsContext) -> GraphicsContext.ResolvedText {
        context.resolve(Text(text).font(.subheadline).monospacedDigit().foregroundStyle(.caption))
    }

    func x(_ date: Date) -> CGFloat {
        let length = chart.dates.upperBound.timeIntervalSince(chart.dates.lowerBound)
        return plot.minX + plot.width * date.timeIntervalSince(chart.dates.lowerBound) / length
    }

    func date(at x: CGFloat) -> Date {
        let length = chart.dates.upperBound.timeIntervalSince(chart.dates.lowerBound)
        return chart.dates.lowerBound.addingTimeInterval(length * (x - plot.minX) / plot.width)
    }

    func y(_ value: Double) -> CGFloat {
        plot.maxY - plot.height * (value - chart.values.lowerBound) / (chart.values.upperBound - chart.values.lowerBound)
    }

    func position(_ point: RatingHistoryPoint) -> CGPoint {
        CGPoint(x: x(point.date), y: y(point.value))
    }
}
