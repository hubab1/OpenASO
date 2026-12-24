import SwiftUI

/// The ranking chart with the numbers that belong to it.
struct KeywordWorkspaceHeader: View {
    let chart: KeywordRankingChart
    let summary: KeywordWorkspaceSummary
    let screenshotDownloadProgressStore: ScreenshotDownloadProgressStore

    var body: some View {
        KeywordWorkspaceHeaderLayout {
            KeywordRankingChartView(chart: chart)

            VStack(spacing: 10) {
                ScreenshotDownloadStatusView(progressStore: screenshotDownloadProgressStore, placement: .sidebar)
                KeywordRankStrip(summary: summary)
                KeywordDistributionStrip(summary: summary)
                KeywordMovementStrip(summary: summary)
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 14)
        .padding(.bottom, 18)
    }
}

/// Puts the numbers next to the chart, or below it in a narrow window.
private struct KeywordWorkspaceHeaderLayout: Layout {
    private static let minChartWidth: CGFloat = 560
    private static let sidebarWidth: CGFloat = 410
    private static let sidebarSpacing: CGFloat = 20
    private static let rowSpacing: CGFloat = 16

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? Self.minChartWidth
        let frames = frames(of: subviews, width: width)
        return CGSize(width: width, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, frames(of: subviews, width: bounds.width)) {
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                proposal: ProposedViewSize(frame.size)
            )
        }
    }

    private func frames(of subviews: Subviews, width: CGFloat) -> [CGRect] {
        guard let chart = subviews.first, let sidebar = subviews.last else { return [] }
        func height(of subview: LayoutSubview, width: CGFloat) -> CGFloat {
            subview.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
        }

        let chartWidth = width - Self.sidebarWidth - Self.sidebarSpacing
        guard chartWidth >= Self.minChartWidth else {
            let chartFrame = CGRect(x: 0, y: 0, width: width, height: height(of: chart, width: width))
            let y = chartFrame.maxY + Self.rowSpacing
            return [chartFrame, CGRect(x: 0, y: y, width: width, height: height(of: sidebar, width: width))]
        }
        return [
            CGRect(x: 0, y: 0, width: chartWidth, height: height(of: chart, width: chartWidth)),
            CGRect(
                x: chartWidth + Self.sidebarSpacing, y: 0,
                width: Self.sidebarWidth, height: height(of: sidebar, width: Self.sidebarWidth)
            )
        ]
    }
}

private struct KeywordRankStrip: View {
    let summary: KeywordWorkspaceSummary

    var body: some View {
        HStack(spacing: 10) {
            metric(
                title: "Best Rank",
                value: summary.bestRank.map { "#\($0)" } ?? "-",
                detail: summary.bestKeyword ?? "No data"
            )
            metric(
                title: "Median Rank",
                value: summary.medianRank.map { "#\($0.formatted(.number.precision(.fractionLength(0...1))))" } ?? "-",
                detail: "selected"
            )
            metric(
                title: "Changed",
                value: "\(summary.changedCount) / \(summary.chartedCount)",
                detail: "moved"
            )
        }
    }

    private func metric(title: String, value: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)

            Text(value)
                .font(.title3.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)

            Text(detail)
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .modifier(KeywordSummaryBox(minHeight: 78))
    }
}

private struct KeywordDistributionStrip: View {
    let summary: KeywordWorkspaceSummary

    private var maxCount: Int {
        [summary.top5Count, summary.top25Count, summary.top100Count, summary.outsideTop100Count, 1].max() ?? 1
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Distribution")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)

            HStack(spacing: 12) {
                compactBar(label: "Top 5", value: summary.top5Count, color: .indigo)
                compactBar(label: "Top 25", value: summary.top25Count, color: .indigo)
                compactBar(label: "Top 100", value: summary.top100Count, color: .indigo)
                compactBar(label: "> 100", value: summary.outsideTop100Count, color: .secondary)
            }
        }
        .modifier(KeywordSummaryBox(minHeight: 66))
    }

    private func compactBar(label: String, value: Int, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Text(value.formatted())
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()

                Text(label)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            GeometryReader { proxy in
                RoundedRectangle(cornerRadius: 2)
                    .fill(color.opacity(value == 0 ? 0.16 : 0.68))
                    .frame(width: proxy.size.width * CGFloat(value) / CGFloat(maxCount))
            }
            .frame(height: 5)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct KeywordMovementStrip: View {
    let summary: KeywordWorkspaceSummary

    private var total: Int {
        max(summary.improvedCount + summary.declinedCount + summary.unchangedCount, 1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Movement")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)

                Spacer()

                MovementCount(value: summary.improvedCount, label: "went up", systemImage: "arrow.up", color: .green)

                MovementCount(value: summary.declinedCount, label: "went down", systemImage: "arrow.down", color: .red)

                Text("\(summary.unchangedCount) unchanged")
                    .foregroundStyle(.secondary)
            }
            .font(.caption2.weight(.semibold))
            .monospacedDigit()

            GeometryReader { proxy in
                HStack(spacing: 0) {
                    Rectangle()
                        .fill(.green)
                        .frame(width: proxy.size.width * CGFloat(summary.improvedCount) / CGFloat(total))

                    Rectangle()
                        .fill(.red)
                        .frame(width: proxy.size.width * CGFloat(summary.declinedCount) / CGFloat(total))

                    Rectangle()
                        .fill(.secondary.opacity(0.28))
                        .frame(width: proxy.size.width * CGFloat(summary.unchangedCount) / CGFloat(total))
                }
                .clipShape(RoundedRectangle(cornerRadius: 3))
            }
            .frame(height: 8)
        }
        .modifier(KeywordSummaryBox(minHeight: 56))
    }
}

private struct MovementCount: View {
    let value: Int
    let label: String
    let systemImage: String
    let color: Color

    var body: some View {
        HStack(spacing: 2) {
            HStack(spacing: 1) {
                Image(systemName: systemImage)
                    .font(.caption2.weight(.bold))

                Text(value.formatted())
            }
            .foregroundStyle(color)

            Text(label)
                .foregroundStyle(.secondary)
        }
    }
}

private struct KeywordSummaryBox: ViewModifier {
    let minHeight: CGFloat

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
            .background(.background, in: RoundedRectangle(cornerRadius: 7))
            .overlay {
                RoundedRectangle(cornerRadius: 7)
                    .stroke(.quaternary)
            }
    }
}
