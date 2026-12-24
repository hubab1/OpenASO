import SwiftUI

/// Draws the ranks of one keyword. Checks that didn't find the app are grey
/// dots in a band below the ranks.
struct KeywordRankingHistoryChartView: View {
    let history: KeywordRankingHistory

    var body: some View {
        GeometryReader { proxy in
            let geometry = KeywordRankingHistoryGeometry(history, size: proxy.size)
            KeywordRankingHistoryLine(history: history, geometry: geometry)
                .overlay {
                    KeywordRankingHistoryPointer(history: history, geometry: geometry)
                }
                .overlay {
                    if history.scale == nil {
                        Text("Not ranked in this period")
                            .foregroundStyle(.secondary)
                            .position(x: geometry.plot.midX, y: (geometry.plot.minY + (geometry.band?.minY ?? 0)) / 2)
                    }
                }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Ranks over time")
        .accessibilityValue(history.summary)
        .accessibilityChildren {
            // One element for each check, instead of a line that nobody can hear.
            HStack {
                ForEach(history.points.indices, id: \.self) { index in
                    let point = history.points[index]
                    Text(history.timeline.title(ofColumn: point.column))
                        .accessibilityValue(RankText.spoken(point.rank))
                }
            }
        }
    }
}

/// Where everything in the chart lies.
struct KeywordRankingHistoryGeometry: Equatable {
    /// Room for the text at the pointer.
    private static let topHeight: CGFloat = 22
    private static let datesHeight: CGFloat = 22
    private static let bandHeight: CGFloat = 44

    let plot: CGRect
    /// The place of the checks that didn't find the app, at the bottom of `plot`.
    let band: CGRect?
    let ranks: RankScale.Layout?
    let timeline: HistoryTimeline.Layout

    init(_ history: KeywordRankingHistory, size: CGSize) {
        let hasBand = history.points.contains { $0.rank == nil }
        let axisLabels = (history.scale?.ranks ?? []).map(RankText.short) + (hasBand ? [RankText.notRanked] : [])
        let axisWidth = (axisLabels.map { HistoryChartAxes.width(of: $0) }.max() ?? 0) + 8
        let height = max(size.height - Self.topHeight - Self.datesHeight, 1)
        let plot = CGRect(x: axisWidth, y: Self.topHeight, width: max(size.width - axisWidth, 1), height: height)

        self.plot = plot
        band = hasBand
            ? CGRect(x: plot.minX, y: plot.maxY - Self.bandHeight, width: plot.width, height: Self.bandHeight) : nil
        let top = plot.minY + 8
        let bottom = hasBand ? plot.maxY - Self.bandHeight - 22 : plot.maxY - 8
        ranks = history.scale?.layout(between: top...max(bottom, top + 1))
        let left = plot.minX + 18
        timeline = history.timeline.layout(between: left...max(plot.maxX - 18, left + 1))
    }

    func position(of point: KeywordRankingHistory.Point) -> CGPoint {
        let y = if let rank = point.rank { ranks?.y(of: rank) } else { band?.midY }
        return CGPoint(x: timeline.columns[point.column], y: y ?? plot.midY)
    }

    /// Where a label about a column begins: in the middle above it, but inside of the plot.
    func left(ofLabel width: CGFloat, at column: Int) -> CGFloat {
        max(min(timeline.columns[column] - width / 2, plot.maxX - width), plot.minX)
    }

    /// The top of a label that stands above the line without covering it.
    func top(ofLabel size: CGSize, at column: Int, above points: [KeywordRankingHistory.Point]) -> CGFloat {
        let left = left(ofLabel: size.width, at: column)
        let positions = points.map(position)
        let heights = zip(positions, positions.dropFirst()).compactMap { start, end in
            RankLineStep(start: start, end: end).heights(from: left, to: left + size.width)?.lowerBound
        }
        return max((heights.min() ?? plot.maxY) - size.height - 9, 0)
    }
}

private struct KeywordRankingHistoryLine: View {
    let history: KeywordRankingHistory
    let geometry: KeywordRankingHistoryGeometry

    var body: some View {
        Canvas { context, size in
            drawAxes(in: context, size: size)
            drawLine(in: context)
        }
    }

    private func drawAxes(in context: GraphicsContext, size: CGSize) {
        let plot = geometry.plot
        func drawRank(_ text: String, at y: CGFloat) {
            let label = HistoryChartAxes.label(text, in: context)
            context.draw(label, at: CGPoint(x: plot.minX - 8, y: y), anchor: .trailing)
        }

        if let band = geometry.band {
            context.fill(Path(band), with: .style(.primary.opacity(0.05)))
            drawRank(RankText.notRanked, at: band.midY)
        }
        for label in geometry.ranks?.labels ?? [] {
            let line = Path { path in
                path.move(to: CGPoint(x: plot.minX, y: label.y))
                path.addLine(to: CGPoint(x: plot.maxX, y: label.y))
            }
            context.stroke(line, with: .style(.quaternary), lineWidth: 1)
            drawRank(RankText.short(label.rank), at: label.y)
        }
        for date in geometry.timeline.labels {
            let label = HistoryChartAxes.label(date.text, in: context)
            let half = label.measure(in: size).width / 2
            let x = min(max(date.x, half), size.width - half)
            context.draw(label, at: CGPoint(x: x, y: plot.maxY + 7), anchor: .top)
        }
    }

    private func drawLine(in context: GraphicsContext) {
        let path = RankLinePath(history.points.map { point in
            RankLinePath.Check(
                position: geometry.position(of: point), isRanked: point.rank != nil, isUncertain: point.isUncertain
            )
        })
        let hasDots = geometry.timeline.hasRoomForDots
        context.stroke(path.connectors, with: .style(.secondary), lineWidth: 1)
        if hasDots {
            context.fill(.dots(at: path.unrankedDots, area: 30), with: .style(.secondary))
        } else {
            context.stroke(path.unranked, with: .style(.secondary), style: StrokeStyle(lineWidth: 3, lineCap: .round))
        }
        context.stroke(path.solid, with: .style(.tint), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        context.stroke(path.dotted, with: .style(.tint), style: RankLinePath.dottedStyle(lineWidth: 2))
        context.fill(.dots(at: hasDots ? path.rankedDots : path.loneDots, area: 30), with: .style(.tint))
    }
}

/// The date and the rank at the pointer. Without a pointer it says where a lost
/// app was last. It has its own state, so that the line is not drawn again when
/// the pointer moves.
private struct KeywordRankingHistoryPointer: View {
    let history: KeywordRankingHistory
    let geometry: KeywordRankingHistoryGeometry

    @State private var pointedColumn: Int?

    var body: some View {
        // The period can change while the pointer is over the chart.
        let pointed = history.points.last { $0.column == pointedColumn }

        Color.clear
            .contentShape(.rect)
            .onContinuousHover { phase in
                let column = switch phase {
                case .active(let location): geometry.timeline.column(nearestTo: location.x)
                case .ended: Int?.none
                }
                if column != pointedColumn { pointedColumn = column }
            }
            .overlay {
                if let pointed { mark(at: pointed) }
            }
            .overlay(alignment: .topLeading) {
                if let pointed {
                    label(for: pointed) { _ in 0 }
                } else if history.loss != nil, let last = history.points.last(where: { $0.rank != nil }) {
                    label(for: last) { [geometry, points = history.points] size in
                        geometry.top(ofLabel: size, at: last.column, above: points)
                    }
                }
            }
    }

    private func mark(at point: KeywordRankingHistory.Point) -> some View {
        Canvas { context, _ in
            let position = geometry.position(of: point)
            let line = Path { path in
                path.move(to: CGPoint(x: position.x, y: geometry.plot.minY - 2))
                path.addLine(to: CGPoint(x: position.x, y: geometry.plot.maxY))
            }
            context.stroke(line, with: .style(.secondary), lineWidth: 1)
            context.fill(Path(ellipseIn: Path.dot(at: position, area: 110)), with: .style(.background))
            context.fill(
                Path(ellipseIn: Path.dot(at: position, area: 60)), with: point.rank == nil ? .style(.secondary) : .style(.tint)
            )
        }
        .allowsHitTesting(false)
    }

    /// "14 Dec, #20". The top depends on the size of the label.
    private func label(
        for point: KeywordRankingHistory.Point, top: @escaping @Sendable (CGSize) -> CGFloat
    ) -> some View {
        let rank = RankText.marked(point.rank, isFromSearchService: point.isFromSearchService)
        return Text("\(history.timeline.title(ofColumn: point.column)), \(rank)")
            .fontWeight(.semibold)
            .fixedSize()
            .padding(.horizontal, 4)
            .background(.background.opacity(0.86), in: .rect(cornerRadius: 4))
            .visualEffect { [geometry] label, proxy in
                label.offset(
                    x: geometry.left(ofLabel: proxy.size.width, at: point.column), y: top(proxy.size)
                )
            }
            .allowsHitTesting(false)
    }
}
