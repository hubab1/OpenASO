import SwiftUI

/// The numbers of the keywords in the table, and the chart of the ticked ones.
struct KeywordWorkspaceHeader: View {
    let page: KeywordWorkspacePage
    let period: Period
    @Binding var showsChart: Bool

    var body: some View {
        VStack(spacing: 0) {
            KeywordFiguresRow(
                figures: page.figures, period: period, showsChart: page.canShowChart ? $showsChart : nil
            )
            if let chart = page.chart {
                KeywordRankingChartView(chart: chart)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 14)
            }
        }
    }
}

/// The numbers, and the button that shows the chart. A narrow window leaves
/// out the less important ones, so that nothing is cut.
private struct KeywordFiguresRow: View {
    let figures: KeywordFigures
    let period: Period
    /// Nil when there is nothing to draw yet.
    let showsChart: Binding<Bool>?

    var body: some View {
        ViewThatFits(in: .horizontal) {
            ForEach(Array(figures.versions.enumerated()), id: \.offset) { _, version in
                HStack(spacing: 0) {
                    KeywordFigureGroups(figures: version.figures, period: period)
                    Spacer(minLength: 16)
                    if let showsChart {
                        KeywordChartButton(showsChart: showsChart, showsTitle: version.showsChartTitle)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 72)
        .padding(.horizontal, 20)
    }
}

private struct KeywordChartButton: View {
    @Binding var showsChart: Bool
    let showsTitle: Bool

    var body: some View {
        let label = Label(showsChart ? "Hide Chart" : "Show Chart", systemImage: "chart.xyaxis.line")
        Button { showsChart.toggle() } label: {
            if showsTitle { label } else { label.labelStyle(.iconOnly) }
        }
        .help(showsChart ? "Hide Chart" : "Show Chart")
    }
}

#Preview("Numbers") {
    @Previewable @State var showsChart = false
    let filters = KeywordChange.allCases.map { KeywordChangeFilter(change: $0, since: .lastCheck) }
    let changes = filters.enumerated().map { index, filter in
        KeywordFigures.Figure(subject: .change(filter), count: index * 4, total: 20, isActive: index == 1)
    }
    let ranks = RankFilter.groups.enumerated().map { index, group in
        KeywordFigures.Figure(
            subject: .rank(.range(NumberRange(group))), count: 19 - index * 5, total: 19, isActive: false
        )
    }
    let median = KeywordFigures.Median(rank: 3.5, rankedCount: 26, checkedCount: 34, totalCount: 34, isActive: false)
    KeywordFiguresRow(
        figures: KeywordFigures(sinceLastCheck: changes, inPeriod: [], ranks: ranks, median: median),
        period: .last7Days, showsChart: $showsChart
    )
    .environment(AppDetailOptions())
    .frame(width: 1_000)
}
