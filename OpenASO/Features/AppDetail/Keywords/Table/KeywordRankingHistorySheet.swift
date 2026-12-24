import SwiftUI

struct KeywordRankingHistorySheet: View {
    @Environment(\.dismiss) private var dismiss

    /// The keyword with its complete history.
    let row: KeywordWorkspaceRow

    @State private var timeframe: TrendDateRange = .last30Days
    @State private var projectionReferenceDate = Date.now

    private var storefrontMetadataText: String {
        let code = row.track.storefront.uppercased()
        guard let storefront = row.storefront else {
            return code
        }

        if !storefront.flagEmoji.isEmpty {
            return "\(storefront.flagEmoji) \(storefront.name) (\(code))"
        }

        return "\(storefront.name) (\(code))"
    }

    var body: some View {
        let projection = KeywordRankingHistoryProjection(
            observations: row.trendSnapshots,
            timeframe: timeframe,
            now: projectionReferenceDate,
            calendar: .autoupdatingCurrent
        )

        VStack(spacing: 0) {
            header

            Divider()

            KeywordRankingHistoryChartView(projection: projection, height: 300)
                .padding(24)

            Divider()

            footer(projection: projection)
        }
        .frame(minWidth: 760, minHeight: 440)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Ranking History")
                .font(.title2)
                .bold()

            Spacer()

            Picker("Timeframe", selection: $timeframe) {
                ForEach(TrendDateRange.allCases) { range in
                    Text(range.compactTitle)
                        .accessibilityLabel(range.title)
                        .tag(range)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 300)
            .accessibilityLabel("Ranking history timeframe")
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 18)
    }

    private func footer(projection: KeywordRankingHistoryProjection) -> some View {
        HStack(spacing: 16) {
            metadataText("Keyword", row.track.term)
            metadataText("Store", storefrontMetadataText)
            metadataText("Platform", row.track.platform.displayName)

            Spacer()

            Text(projection.observationSummaryText)
                .foregroundStyle(.secondary)
                .monospacedDigit()

            Button("Done", action: dismiss.callAsFunction)
                .keyboardShortcut(.defaultAction)
        }
        .font(.callout)
        .padding(.horizontal, 28)
        .padding(.vertical, 16)
    }

    private func metadataText(_ title: String, _ value: String) -> some View {
        HStack(spacing: 4) {
            Text("\(title):")
                .foregroundStyle(.secondary)
            Text(value)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}
