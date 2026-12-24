import SwiftUI

/// How the rank of one keyword changed.
struct KeywordRankingHistorySheet: View {
    /// The keyword with its complete history.
    let row: KeywordWorkspaceRow

    @State private var period: Period
    @State private var now = Date.now

    /// - Parameter period: The one of the page that opens the sheet.
    init(row: KeywordWorkspaceRow, period: Period = .last30Days) {
        self.row = row
        _period = State(initialValue: period)
    }

    var body: some View {
        let history = KeywordRankingHistory(row, period: period, now: now)

        VStack(spacing: 0) {
            KeywordSheetHeader(
                "Ranking History", keyword: row.track.term, country: row.track.storefront,
                platform: row.track.platform, checkedAt: row.latestSnapshot?.searchedAt
            ) {
                periodPicker
            }
            .padding(20)

            Divider()

            Group {
                if history.points.isEmpty {
                    KeywordRankingHistoryPlaceholder(checkedAt: row.latestSnapshot?.searchedAt) { period = .allTime }
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        KeywordRankingHistoryFigures(history: history)
                        KeywordRankingHistoryChartView(history: history)
                        if let note = history.note {
                            Text(note).captionText()
                        }
                    }
                }
            }
            .padding(20)
            .frame(maxHeight: .infinity)

            Divider()

            SheetFooter {
                CloseButton()
            } leading: {
                if !history.points.isEmpty {
                    Text(history.summary)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
        .frame(width: 920, height: 560)
    }

    private var periodPicker: some View {
        Picker("Period", selection: $period) {
            ForEach(Period.allCases) { period in
                Text(period.shortTitle)
                    .accessibilityLabel(period.title)
                    .tag(period)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }
}

/// "Now #19, best #16, 30 days ago #17", and a line about a lost keyword.
private struct KeywordRankingHistoryFigures: View {
    let history: KeywordRankingHistory

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 32) {
                ForEach(history.figures.indices, id: \.self) { index in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(history.figures[index].title)
                            .foregroundStyle(.secondary)
                        Text(history.figures[index].value)
                            .font(.title.weight(.semibold))
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            if let loss = history.loss {
                Label {
                    Text(loss)
                } icon: {
                    Image(systemName: "arrow.down.circle.fill")
                        .foregroundStyle(.negative)
                }
            }
        }
    }
}

/// Stands in the place of the chart when the period has no checks.
private struct KeywordRankingHistoryPlaceholder: View {
    let checkedAt: Date?
    let showAllTime: () -> Void

    var body: some View {
        if let checkedAt {
            ContentUnavailableView {
                Label("No Checks in This Period", systemImage: "calendar")
            } description: {
                Text("The last check was on \(DisplayText.day(checkedAt)).")
            } actions: {
                Button("Show All Time", action: showAllTime)
            }
        } else {
            ContentUnavailableView(
                "Not Checked Yet",
                systemImage: "chart.xyaxis.line",
                description: Text("The ranks of this keyword appear here after its first check.")
            )
        }
    }
}

#Preview("Ranking History") {
    KeywordRankingHistorySheet(row: .preview(
        "voice to text notes", ranks: [32, 32, 28, 28, 28, 28, 31, 31, 28, 27, 28, 28, 27, 27, 27, 27, 26, 24, 24, 22]
            + [Int?](repeating: nil, count: 10)
    ))
}

#Preview("No Checks") {
    KeywordRankingHistorySheet(row: .preview("meeting notes", ranks: []))
}
