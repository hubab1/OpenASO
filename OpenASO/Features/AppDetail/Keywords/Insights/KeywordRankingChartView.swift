import SwiftUI

/// The ranks of the ticked keywords: their names on the left, their lines on the right.
struct KeywordRankingChartView: View {
    nonisolated static let coordinateSpace = "Ranking chart"

    let chart: KeywordRankingChart
    var chartHeight: CGFloat = 180

    @State private var pointedLineID: ExactText?
    @State private var pinnedLineID: ExactText?

    /// The IDs can belong to keywords that the chart no longer shows.
    private var highlightedLineID: ExactText? {
        [pointedLineID, pinnedLineID].compactMap(\.self).first { id in chart.lines.contains { $0.id == id } }
    }

    var body: some View {
        Group {
            if chart.lines.isEmpty {
                KeywordRankingChartPlaceholder()
            } else {
                HStack(alignment: .top, spacing: 14) {
                    KeywordRankingChartLegend(
                        lines: chart.lines, height: chartHeight,
                        pointedLineID: $pointedLineID, pinnedLineID: $pinnedLineID
                    )
                    .frame(minWidth: 120, maxWidth: KeywordRankingChartLegend.width(for: chart.lines))

                    KeywordRankingChartPlot(chart: chart, highlightedLineID: highlightedLineID)
                }
            }
        }
        .frame(height: chartHeight)
        .coordinateSpace(.named(Self.coordinateSpace))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Ranking chart")
    }

    /// The tick box of a keyword has the colour of its line.
    static func color(ofPlace place: Int) -> Color {
        KeywordRankingChartPalette.color(ofPlace: place)
    }
}

private struct KeywordRankingChartPlot: View {
    let chart: KeywordRankingChart
    let highlightedLineID: ExactText?

    /// Says why there are no lines.
    private var note: String? {
        if chart.timeline.columns.isEmpty { return "No checks in this period" }
        return chart.scale == nil ? "Not ranked in this period" : nil
    }

    var body: some View {
        GeometryReader { proxy in
            let geometry = KeywordRankingChartGeometry(chart, size: proxy.size)
            KeywordRankingChartLines(chart: chart, geometry: geometry, highlightedLineID: highlightedLineID)
                .equatable()
                // macOS 15 can go on showing the drawing of the app that was open before.
                .id(chart.lines.map(\.id))
                .overlay {
                    KeywordRankingChartPointer(chart: chart, geometry: geometry)
                }
                .overlay {
                    if let note {
                        Text(note)
                            .foregroundStyle(.secondary)
                            .position(x: geometry.plot.midX, y: (geometry.band?.minY ?? geometry.plot.maxY) / 2)
                            .allowsHitTesting(false)
                    }
                }
        }
    }
}

/// Keeps the place of the chart while no ticked keyword is in the table.
private struct KeywordRankingChartPlaceholder: View {
    var body: some View {
        VStack(spacing: 4) {
            Text("No Keywords in the Chart")
                .fontWeight(.semibold)
            Text("The chart shows the keywords that are ticked in the table.")
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.tint.secondary.opacity(0.045), in: .rect(cornerRadius: 6))
        .accessibilityElement(children: .combine)
    }
}
