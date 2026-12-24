import SwiftUI

/// Draws the axes and the lines of the ranking chart.
struct KeywordRankingChartLines: View, Equatable {
    let chart: KeywordRankingChart
    let geometry: KeywordRankingChartGeometry
    /// The line that stands out. All others are pale then.
    let highlightedLineID: ExactText?

    var body: some View {
        Canvas { context, size in
            drawRanks(in: context)
            drawDates(in: context, width: size.width)
            // The highlighted line comes last, so that no other one covers it.
            for index in chart.lines.indices where !isHighlighted(index) { drawLine(index, in: context) }
            for index in chart.lines.indices where isHighlighted(index) { drawLine(index, in: context) }
            drawEndLabels(in: context)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isImage)
        .accessibilityLabel("Ranks over time")
        .accessibilityValue(chart.summary)
        .accessibilityChartDescriptor(HistoryChartDescriptor(chart))
    }

    private func isHighlighted(_ index: Int) -> Bool {
        chart.lines[index].id == highlightedLineID
    }

    private func isPale(_ index: Int) -> Bool {
        highlightedLineID != nil && !isHighlighted(index)
    }

    // MARK: - Axes

    private func drawRanks(in context: GraphicsContext) {
        let plot = geometry.plot
        let shape = Path(roundedRect: plot, cornerRadius: 6)
        context.fill(shape, with: .style(.tint.secondary.opacity(0.045)))
        if let band = geometry.band {
            var clipped = context
            clipped.clip(to: shape)
            clipped.fill(Path(band), with: .style(.primary.opacity(0.05)))
            drawRank(RankText.notRanked, at: band.midY, in: context)
        }
        for label in geometry.ranks?.labels ?? [] {
            let line = Path { path in
                path.move(to: CGPoint(x: plot.minX, y: label.y))
                path.addLine(to: CGPoint(x: plot.maxX + 4, y: label.y))
            }
            context.stroke(line, with: .style(.tertiary), lineWidth: 0.5)
            drawRank(RankText.short(label.rank), at: label.y, in: context)
        }
    }

    private func drawRank(_ text: String, at y: CGFloat, in context: GraphicsContext) {
        let label = HistoryChartAxes.label(text, in: context)
        context.draw(label, at: CGPoint(x: geometry.plot.maxX + 8, y: y), anchor: .leading)
    }

    /// Each date is below the middle of its line. The first and the last one stay inside the chart.
    private func drawDates(in context: GraphicsContext, width: CGFloat) {
        let plot = geometry.plot
        // Without ranks a text stands in the place of the lines.
        let top = geometry.ranks == nil ? geometry.band?.minY ?? plot.maxY : plot.minY
        for date in geometry.timeline.labels {
            let line = Path { path in
                path.move(to: CGPoint(x: date.x, y: top))
                path.addLine(to: CGPoint(x: date.x, y: plot.maxY + 4))
            }
            context.stroke(line, with: .style(.tertiary), style: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))

            let label = HistoryChartAxes.label(date.text, in: context)
            let half = label.measure(in: CGSize(width: width, height: 20)).width / 2
            let x = min(max(date.x, half), width - half)
            context.draw(label, at: CGPoint(x: x, y: plot.maxY + 6), anchor: .top)
        }
    }

    // MARK: - Lines

    private func drawLine(_ index: Int, in context: GraphicsContext) {
        let line = chart.lines[index]
        let path = RankLinePath(line.points.map { point in
            RankLinePath.Check(
                position: geometry.position(of: point, ofLine: index),
                isRanked: point.rank != nil,
                isUncertain: !point.isComparable
            )
        })
        let color = GraphicsContext.Shading.color(KeywordRankingChartPalette.color(ofPlace: line.place))
        let width: CGFloat = isHighlighted(index) ? 3 : 2
        let hasDots = geometry.timeline.hasRoomForDots
        var context = context
        context.opacity = isPale(index) ? 0.26 : 1

        context.stroke(path.connectors, with: color, lineWidth: width / 2)
        if hasDots {
            context.fill(.dots(at: path.unrankedDots, area: 16), with: color)
        } else {
            context.stroke(path.unranked, with: color, style: StrokeStyle(lineWidth: width, lineCap: .round))
        }

        let style = StrokeStyle(
            lineWidth: width, lineCap: .round, lineJoin: .round,
            dash: KeywordRankingChartPalette.dashes(ofPlace: line.place)
        )
        context.stroke(path.solid, with: color, style: style)
        context.stroke(path.dotted, with: color, style: RankLinePath.dottedStyle(lineWidth: width))
        context.fill(.dots(at: hasDots ? path.rankedDots : path.loneDots, area: width * 7), with: color)

        if let end = path.rankedDots.last {
            // The gap around the end keeps it visible where lines meet.
            context.fill(Path(ellipseIn: Path.dot(at: end, area: 95)), with: .style(.background))
            context.fill(Path(ellipseIn: Path.dot(at: end, area: 50)), with: color)
        }
    }

    private func drawEndLabels(in context: GraphicsContext) {
        for label in geometry.endLabels(highlighting: chart.lines.firstIndex { $0.id == highlightedLineID }) {
            let color = KeywordRankingChartPalette.textColor(ofPlace: chart.lines[label.line].place)
            var context = context
            context.opacity = isPale(label.line) ? 0.35 : 1

            // Axes and other lines can run behind it.
            let frame = label.frame.insetBy(dx: -4, dy: 0)
            context.fill(Path(roundedRect: frame, cornerRadius: frame.height / 2), with: .style(.background.opacity(0.86)))
            let text = context.resolve(
                Text(label.text).font(.subheadline.weight(.semibold)).foregroundStyle(color)
            )
            context.draw(text, at: label.origin, anchor: .leading)
        }
    }
}

extension HistoryChartDescriptor {
    init(_ chart: KeywordRankingChart) {
        let columns = chart.timeline.columns
        let ranks = chart.scale?.ranks ?? [1, 2]
        self.init(
            title: "Ranking chart",
            dates: (columns.first?.date ?? .now)...(columns.last?.date ?? .now),
            dateTicks: [],
            valueTitle: "Rank",
            // Below zero, so that a better rank is a higher value.
            values: -Double(ranks[ranks.count - 1])...(-Double(ranks[0])),
            valueTicks: ranks.reversed().map { -Double($0) },
            describeValue: { RankText.spoken(Int(-$0)) },
            lines: chart.lines.map { line in
                Line(name: line.fullName, points: line.points.map { point in
                    (columns[point.column].date, point.rank.map { -Double($0) })
                })
            },
            summary: chart.summary,
            missingValueText: RankText.notRanked
        )
    }
}
