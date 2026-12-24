import SwiftUI

/// Shows the ranks at the date under the pointer. It has its own state, so that
/// the lines are not drawn again when the pointer moves.
struct KeywordRankingChartPointer: View {
    let chart: KeywordRankingChart
    let geometry: KeywordRankingChartGeometry

    @State private var pointedColumn: Int?

    /// The pointer can still be at a date that the chart no longer has.
    private var column: Int? {
        pointedColumn.flatMap { geometry.timeline.columns.indices.contains($0) ? $0 : nil }
    }

    var body: some View {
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
                if let column { marks(at: column) }
            }
            .overlay(alignment: .topLeading) {
                if let column {
                    KeywordRankingChartCard(chart: chart, column: column)
                        .visualEffect { [geometry] card, proxy in
                            let legendWidth = proxy.frame(in: .named(KeywordRankingChartView.coordinateSpace)).minX
                            let left = geometry.left(ofCard: proxy.size.width, at: column, legendWidth: legendWidth)
                            return card.offset(x: left, y: 6)
                        }
                        .allowsHitTesting(false)
                }
            }
            .accessibilityHidden(true)
    }

    private func marks(at column: Int) -> some View {
        Canvas { context, _ in
            let x = geometry.timeline.columns[column]
            let line = Path { path in
                path.move(to: CGPoint(x: x, y: geometry.plot.minY))
                path.addLine(to: CGPoint(x: x, y: geometry.plot.maxY))
            }
            context.stroke(line, with: .style(.secondary), lineWidth: 1)
            for (index, line) in chart.lines.enumerated() {
                guard let point = line.points.last(where: { $0.column == column }) else { continue }
                let position = geometry.position(of: point, ofLine: index)
                let color = KeywordRankingChartPalette.color(ofPlace: line.place)
                context.fill(Path(ellipseIn: Path.dot(at: position, area: 95)), with: .style(.background))
                context.fill(Path(ellipseIn: Path.dot(at: position, area: 50)), with: .color(color))
            }
        }
        .allowsHitTesting(false)
    }
}
