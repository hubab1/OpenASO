import SwiftUI

/// The ranks of all keywords at one date, shown next to the pointer.
struct KeywordRankingChartCard: View {
    private static let rowsPerColumn = 8
    private static let mostRows = 24

    private struct Row {
        let line: KeywordRankingChart.Line
        let text: String
        let isRanked: Bool
        let isFromSearchService: Bool
    }

    private let title: String
    private let rows: [Row]
    private let note: String?
    private let hasDashes: Bool
    private let nameWidth: CGFloat
    private let rankWidth: CGFloat

    init(chart: KeywordRankingChart, column: Int) {
        title = chart.timeline.title(ofColumn: column)
        rows = chart.lines.map { line in
            guard let point = line.points.last(where: { $0.column == column }) else {
                return Row(line: line, text: "No check", isRanked: false, isFromSearchService: false)
            }
            return Row(
                line: line,
                text: RankText.marked(point.rank, isFromSearchService: point.isFromSearchService),
                isRanked: point.rank != nil,
                isFromSearchService: point.isFromSearchService
            )
        }
        let platforms = Set(rows.filter(\.isFromSearchService).map(\.line.platform))
        note = platforms.isEmpty ? nil : "* \(RankText.searchServiceNote(for: platforms))"
        hasDashes = rows.contains { !KeywordRankingChartPalette.dashes(ofPlace: $0.line.place).isEmpty }
        let longestName = rows.map { HistoryChartAxes.width(of: $0.line.keyword) }.max() ?? 0
        nameWidth = min(longestName, rows.count > Self.rowsPerColumn ? 110 : 170)
        rankWidth = rows.map { HistoryChartAxes.width(of: $0.text, weight: .semibold) }.max() ?? 0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .fontWeight(.semibold)
            HStack(alignment: .top, spacing: 18) {
                ForEach(Array(stride(from: 0, to: min(rows.count, Self.mostRows), by: Self.rowsPerColumn)), id: \.self) { start in
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(start..<min(start + Self.rowsPerColumn, rows.count), id: \.self) { index in
                            row(rows[index])
                        }
                    }
                    // Otherwise all columns get the same width, too little for one with a device.
                    .fixedSize()
                }
            }
            if rows.count > Self.mostRows {
                Text("And \(rows.count - Self.mostRows) more")
                    .foregroundStyle(.caption)
            }
            if let note {
                Text(note)
                    .foregroundStyle(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: 210, alignment: .leading)
            }
        }
        .font(.subheadline)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.background, in: .rect(cornerRadius: 6))
        .overlay {
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(.separator)
        }
        .shadow(color: .black.opacity(0.16), radius: 8, y: 4)
        .fixedSize()
    }

    private func row(_ row: Row) -> some View {
        HStack(spacing: 6) {
            KeywordRankingChartSwatch(place: row.line.place)
                .frame(width: hasDashes ? 16 : 8)
            Text(row.line.keyword)
                .lineLimit(1)
                .frame(width: nameWidth, alignment: .leading)
            HStack(spacing: 4) {
                KeywordRankingChartBadges(line: row.line)
            }
            Spacer(minLength: 0)
            Text(row.text)
                .fontWeight(row.isRanked ? .semibold : .regular)
                .foregroundStyle(row.isRanked ? AnyShapeStyle(.primary) : AnyShapeStyle(.caption))
                .frame(width: rankWidth, alignment: .trailing)
        }
    }
}
