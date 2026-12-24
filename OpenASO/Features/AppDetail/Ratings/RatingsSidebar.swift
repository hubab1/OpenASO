import SwiftUI

struct RatingsSidebar: View {
    /// Nil until they were read.
    let ratings: AppRatings?
    let storefront: StorefrontFilter
    let searchText: String

    var body: some View {
        let ratings = ratings ?? .empty
        let dashboard = RatingsDashboardModel(ratings, storefront: storefront, searchText: searchText)

        VStack(spacing: 0) {
            RatingsSummaryMetrics(dashboard: dashboard)
            RatingsHistoryPanel(ratings: ratings, storefront: storefront)

            Divider()

            RatingsStorefrontList(rows: dashboard.rows)

            Divider()

            Text("\(dashboard.rows.count.formatted()) Countries")
                .font(.caption.weight(.semibold))
                .padding(.vertical, 10)
        }
        .overlay {
            if self.ratings == nil {
                // It covers the empty page, which stays for the numbers.
                DelayedProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(NSColor.textBackgroundColor))
            }
        }
        .background(Color(NSColor.textBackgroundColor))
    }
}

private struct RatingsHistoryPanel: View {
    let ratings: AppRatings
    let storefront: StorefrontFilter

    @State private var metric = RatingsMetric.ratingCount
    @State private var timeFrame = RatingsTimeFrame.lastYear

    var body: some View {
        let history = ratings.history(of: metric, in: storefront)

        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                RatingsMetricPicker(metric: $metric)

                Spacer()

                Text("Time Frame")
                    .font(.callout.weight(.semibold))

                Picker("Time Frame", selection: $timeFrame) {
                    ForEach(RatingsTimeFrame.allCases) { option in
                        Text(option.title)
                            .tag(option)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(width: 150)
            }

            if let chart = RatingsHistoryChart(history, metric: metric, timeFrame: timeFrame) {
                RatingsHistoryChartView(chart: chart)
                    .equatable()
                    .frame(height: 300)
                    .padding(.horizontal, 10)
            } else {
                ContentUnavailableView(
                    "No Rating History",
                    systemImage: "chart.xyaxis.line",
                    description: Text("Historical rating snapshots will appear after refreshes.")
                )
                .frame(maxWidth: .infinity, minHeight: 300)
                .padding(.horizontal, 10)
            }
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 16)
    }
}

private struct RatingsMetricPicker: View {
    @Binding var metric: RatingsMetric

    var body: some View {
        CustomSegmentedPicker(
            segments: RatingsMetric.allCases.map { option in
                CustomSegmentedPicker<RatingsMetric>.Segment(option.title, value: option)
            },
            selection: $metric
        )
    }
}

private struct RatingsSummaryMetrics: View {
    let dashboard: RatingsDashboardModel

    var body: some View {
        HStack(spacing: 36) {
            RatingsSummaryMetric(
                value: dashboard.ratingCount.formatted(),
                trend: dashboard.ratingCountTrend.formattedCountTrend,
                label: "Ratings"
            )
            RatingsSummaryMetric(
                value: dashboard.averageRating.formattedRating,
                trend: dashboard.averageRatingTrend.formattedRatingTrend,
                label: "Average Rating"
            )
        }
        .padding(.top, 26)
        .padding(.bottom, 18)
    }
}

private struct RatingsSummaryMetric: View {
    private static let layoutPlaceholderTrend = RatingTrendValue(
        direction: .up,
        value: "0"
    )

    let value: String
    let trend: RatingTrendValue?
    let label: String

    var body: some View {
        VStack(spacing: 4) {
            RatingTrendLabel(
                trend: trend ?? Self.layoutPlaceholderTrend,
                font: .callout.weight(.semibold)
            )
            .opacity(trend == nil ? 0 : 1)
            .accessibilityHidden(trend == nil)

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(value)
                    .font(.title.bold())
                    .monospacedDigit()
            }
            Text(label)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct RatingsStorefrontList: View {
    private static let columns: [RowTableColumn<RatingsStorefrontRow>] = [
        RowTableColumn("Country", sortedBy: .init(\.titleSortValue, comparator: .localizedStandard), min: 130, ideal: 150),
        RowTableColumn("Ratings", sortedBy: .init(\.ratingCountSortValue), min: 116, ideal: 126, max: 150),
        RowTableColumn("Average Rating", sortedBy: .init(\.averageRatingSortValue), min: 136, ideal: 146, max: 170)
    ]

    let rows: [RatingsStorefrontRow]
    @State private var sortOrder = [KeyPathComparator(\RatingsStorefrontRow.ratingCountSortValue, order: .reverse)]

    var body: some View {
        RowTable(rows.sorted(using: sortOrder), columns: Self.columns, sortOrder: $sortOrder, rowHeight: 24) { row in
            RatingsCountryCell(row: row)
            RatingsCountCell(row: row)
            RatingsAverageRatingCell(row: row)
        }
        .overlay {
            if rows.isEmpty {
                ContentUnavailableView(
                    "No Ratings",
                    systemImage: "star",
                    description: Text("Refresh app ratings to populate this view.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(NSColor.textBackgroundColor))
            }
        }
    }
}

private struct RatingsCountryCell: View {
    let row: RatingsStorefrontRow

    var body: some View {
        HStack(spacing: 8) {
            Text(row.flagEmoji)
                .frame(width: 22)

            Text(row.title)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.body)
    }
}

private struct RatingsCountCell: View {
    let row: RatingsStorefrontRow

    var body: some View {
        HStack(spacing: 8) {
            Text(row.ratingCount?.formatted() ?? "-")
                .frame(width: 80, alignment: .trailing)
                .monospacedDigit()

            TrendText(trend: row.ratingCountTrend.formattedCountTrend)
                .frame(width: 42, alignment: .leading)

            Spacer(minLength: 0)
        }
        .font(.body)
    }
}

private struct RatingsAverageRatingCell: View {
    let row: RatingsStorefrontRow

    var body: some View {
        HStack(spacing: 4) {
            HStack(spacing: 4) {
                Text(row.averageRating.formattedRating)
                    .monospacedDigit()
                Image(systemName: "star.fill")
                    .foregroundStyle(.green)
            }
            .frame(alignment: .leading)

            TrendText(trend: row.averageRatingTrend.formattedRatingTrend)
                .frame(width: 50, alignment: .leading)

            Spacer(minLength: 0)
        }
        .font(.body)
    }
}

private struct TrendText: View {
    let trend: RatingTrendValue?

    var body: some View {
        if let trend {
            RatingTrendLabel(trend: trend, font: .callout.weight(.semibold))
        } else {
            Text("-")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }
}

private struct RatingTrendLabel: View {
    let trend: RatingTrendValue
    let font: Font

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 2) {
            Image(systemName: trend.systemImage)
                .font(font)
            Text(trend.value)
                .font(font)
                .monospacedDigit()
        }
        .foregroundStyle(trend.color)
    }
}
