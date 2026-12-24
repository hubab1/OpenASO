import SwiftUI

struct HistoryChartDateTick: Equatable {
    let date: Date
    let label: String
}

/// The axes of a chart that draws itself. They look like those of Swift Charts.
struct HistoryChartAxes {
    /// Where the lines go. Values are to the right of it, dates below.
    let plot: CGRect
    private let size: CGSize

    init(size: CGSize, valueLabels: [GraphicsContext.ResolvedText]) {
        let labelWidth = (valueLabels.map { $0.measure(in: size).width }.max() ?? 0).rounded(.up)
        plot = CGRect(x: 0, y: 0, width: max(size.width - labelWidth - 8, 1), height: max(size.height - 18, 1))
        self.size = size
    }

    static func label(_ text: String, in context: GraphicsContext) -> GraphicsContext.ResolvedText {
        context.resolve(Text(text).font(.subheadline).foregroundStyle(.secondary))
    }

    /// The width of a label, for charts that arrange everything before they draw.
    static func width(
        of text: String, style: NSFont.TextStyle = .subheadline, weight: NSFont.Weight = .regular
    ) -> CGFloat {
        let font = NSFont.systemFont(ofSize: NSFont.preferredFont(forTextStyle: style).pointSize, weight: weight)
        return (text as NSString).size(withAttributes: [.font: font]).width.rounded(.up)
    }

    func drawValueLine(at y: CGFloat, in context: GraphicsContext) {
        var line = Path()
        line.move(to: CGPoint(x: plot.minX, y: y))
        line.addLine(to: CGPoint(x: plot.maxX + 4, y: y))
        context.stroke(line, with: .style(.tertiary), lineWidth: 0.5)
    }

    func drawValue(_ label: GraphicsContext.ResolvedText, at y: CGFloat, in context: GraphicsContext) {
        context.draw(label, at: CGPoint(x: plot.maxX + 4, y: y), anchor: .leading)
    }

    /// A date without enough room before the next line gets no label.
    func drawDates(_ ticks: [HistoryChartDateTick], in context: GraphicsContext, x position: (Date) -> CGFloat) {
        let lines = ticks.map { position($0.date) }
        for (index, x) in lines.enumerated() {
            var line = Path()
            line.move(to: CGPoint(x: x, y: plot.minY))
            line.addLine(to: CGPoint(x: x, y: size.height))
            context.stroke(line, with: .style(.tertiary), style: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))

            let label = Self.label(ticks[index].label, in: context)
            let end = index + 1 < lines.count ? lines[index + 1] : size.width
            guard x + 4 + label.measure(in: size).width <= end else { continue }
            context.draw(label, at: CGPoint(x: x + 4, y: plot.maxY + 4), anchor: .topLeading)
        }
    }
}

extension Path {
    /// Dots of the size that Swift Charts calls `symbolSize`.
    static func dots(at points: [CGPoint], area: CGFloat) -> Path {
        var path = Path()
        for point in points { path.addEllipse(in: dot(at: point, area: area)) }
        return path
    }

    static func dot(at point: CGPoint, area: CGFloat) -> CGRect {
        let radius = (area / .pi).squareRoot()
        return CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)
    }
}

/// Lets VoiceOver read the values of a chart that draws itself.
struct HistoryChartDescriptor: AXChartDescriptorRepresentable {
    struct Line {
        let name: String
        /// Nil for a check that found no value.
        let points: [(date: Date, value: Double?)]
    }

    let title: String
    let dates: ClosedRange<Date>
    let dateTicks: [HistoryChartDateTick]
    let valueTitle: String
    let values: ClosedRange<Double>
    let valueTicks: [Double]
    let describeValue: (Double) -> String
    let lines: [Line]
    /// One sentence about the whole chart.
    var summary: String?
    /// Read for a point without a value.
    var missingValueText: String?

    func makeChartDescriptor() -> AXChartDescriptor {
        let dateAxis = AXNumericDataAxisDescriptor(
            title: "Date",
            range: dates.lowerBound.timeIntervalSinceReferenceDate...dates.upperBound.timeIntervalSinceReferenceDate,
            gridlinePositions: dateTicks.map(\.date.timeIntervalSinceReferenceDate),
            valueDescriptionProvider: {
                Date(timeIntervalSinceReferenceDate: $0).formatted(date: .abbreviated, time: .omitted)
            }
        )
        let valueAxis = AXNumericDataAxisDescriptor(
            title: valueTitle, range: values, gridlinePositions: valueTicks, valueDescriptionProvider: describeValue
        )
        let series = lines.map { line in
            AXDataSeriesDescriptor(
                name: line.name,
                isContinuous: true,
                dataPoints: line.points.map { point in
                    .init(
                        x: point.date.timeIntervalSinceReferenceDate, y: point.value,
                        label: point.value == nil ? missingValueText : nil
                    )
                }
            )
        }
        return AXChartDescriptor(
            title: title, summary: summary, xAxis: dateAxis, yAxis: valueAxis, additionalAxes: [], series: series
        )
    }

    func updateChartDescriptor(_ descriptor: AXChartDescriptor) {
        let current = makeChartDescriptor()
        descriptor.summary = current.summary
        descriptor.xAxis = current.xAxis
        descriptor.yAxis = current.yAxis
        descriptor.series = current.series
    }
}
