import SwiftUI

/// The ratings of an app at a glance: the numbers, their history and the
/// countries behind them. One instance shows every app.
struct RatingsOverviewView: View {
    let model: AppRatingsModel
    /// Nil for all countries.
    let countryCode: String?
    let period: Period
    let choose: (String?) -> Void

    @State private var today = Calendar.current.startOfDay(for: .now)
    @State private var layout = Layout(size: .zero)

    /// What depends on the size, and never on the numbers. Otherwise the rows
    /// would move when a click on one of them changes the numbers.
    private struct Layout: Equatable {
        /// Whether the change fits next to its number.
        let isWide: Bool
        let chartHeight: CGFloat

        init(size: CGSize) {
            isWide = size.width >= 680
            chartHeight = min(max((size.height * 0.3).rounded(), 150), 300)
        }
    }

    var body: some View {
        let overview = model.overview(countryCode: countryCode, period: period, today: today)
        let isEmpty = overview.rows.isEmpty

        VStack(spacing: 0) {
            RatingsNumbers(overview: overview, isWide: layout.isWide)
            RatingsChartPanel(overview: overview, appStoreID: model.appStoreID, height: layout.chartHeight)
            Divider()
            if let ratings = model.ratings {
                RatingsCoverageRow(appStoreID: model.appStoreID, ratings: ratings)
            }
            RatingsCountryTable(
                rows: overview.rows, appStoreID: model.appStoreID, period: period,
                countryCode: countryCode, choose: choose
            )
            Divider()
            RatingsFooter(countryCount: overview.rows.count, showAllCountries: countryCode == nil ? nil : { choose(nil) })
        }
        .accessibilityHidden(isEmpty)
        .overlay {
            if isEmpty {
                // Without a state of its own, it still covers what is below.
                ZStack { emptyState }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.background)
            }
        }
        .onGeometryChange(for: Layout.self) { Layout(size: $0.size) } action: { layout = $0 }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: DispatchQueue.main)) { _ in
            today = Calendar.current.startOfDay(for: .now)
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if let ratings = model.ratings {
            RatingsEmptyState(appStoreID: model.appStoreID, ratings: ratings)
        } else if model.loadError == nil {
            DelayedProgressView(title: "Loading ratings…")
        }
    }
}

// MARK: - Numbers

private struct RatingsNumbers: View {
    let overview: RatingsOverview
    let isWide: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 28) {
            RatingsNumber(
                title: "Ratings", trend: overview.count, countryCode: overview.countryCode,
                oldestCheck: overview.oldestCheck, isWide: isWide
            )
            RatingsNumber(
                title: "Average Rating", trend: overview.average, countryCode: overview.countryCode,
                oldestCheck: nil, isWide: isWide
            )
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }
}

/// A number with its change. VoiceOver reads it as one sentence.
private struct RatingsNumber: View {
    let title: String
    let trend: RatingsTrend
    /// Nil for all countries.
    let countryCode: String?
    /// How old the oldest part of the number is, nil when all of it is from the last check.
    let oldestCheck: Date?
    let isWide: Bool

    var body: some View {
        let place = countryCode.map { "in \(CountryNames.inSentence($0))" }
        let fullTitle = place.map { "\(title) \($0)" } ?? title

        VStack(alignment: .leading, spacing: 1) {
            ViewThatFits(in: .horizontal) {
                Text(fullTitle)
                // Long names of countries don't fit next to each other. The flag always does.
                Text([title, countryCode.map { StorefrontCatalog.country($0).flagEmoji }].compactMap(\.self).joined(separator: " "))
            }
            .font(.callout)
            .foregroundStyle(.caption)
            .help(fullTitle)
            if isWide {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    value
                    change
                }
            } else {
                value
                change
            }
            // It keeps its place when it is empty, so that the rows below never move.
            CheckedAgeText(date: oldestCheck, prefix: "Some countries checked", missingText: " ")
                .captionText()
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            [trend.spokenText(place: place), oldestCheck.map { "some countries checked \(DisplayText.moment($0))" }]
                .compactMap(\.self).joined(separator: ", ")
        )
    }

    private var value: some View {
        Text(trend.value.map(trend.metric.text) ?? DisplayText.missing)
            .font(.title.bold())
            .monospacedDigit()
    }

    private var change: some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            if case .by(let difference) = trend.change, difference != 0 {
                Image(systemName: difference > 0 ? "arrow.up" : "arrow.down")
                    .fontWeight(.semibold)
                    .foregroundStyle(difference > 0 ? .positive : .negative)
            }
            Text(trend.changeText ?? " ")
                .monospacedDigit()
        }
        .font(.callout)
    }
}

// MARK: - Chart

private struct RatingsChartPanel: View {
    let overview: RatingsOverview
    let appStoreID: Int64
    let height: CGFloat

    @State private var metric = RatingsMetric.ratingCount

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Picker("Chart", selection: $metric) {
                ForEach(RatingsMetric.allCases) { metric in
                    Text(metric.title).tag(metric)
                }
            }
            .pickerStyle(.segmented)
            // Purple is for the line and the chosen country.
            .tint(Color(white: 0.45))
            .labelsHidden()
            .fixedSize()

            Group {
                if let chart = overview.charts[metric] {
                    RatingsChartView(chart: chart)
                } else {
                    RatingsNoChart(overview: overview, metric: metric, appStoreID: appStoreID)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(height: height + 22)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 10)
    }
}
