import SwiftUI

/// How far a refresh has come that brings the first ratings of an app.
struct RatingsLoading: Equatable {
    let completed: Int
    let total: Int

    /// - Parameter checkedCount: The countries that the page knows something about.
    init?(_ refresh: AppRefreshProgress?, appStoreID: Int64, checkedCount: Int) {
        guard let refresh, refresh.phase.isRunning, refresh.appStoreID == appStoreID else { return nil }
        let ratings = refresh.ratingsProgress
        guard ratings.total > 0 else { return nil }
        switch ratings.status {
        case .pending, .running:
            break
        case .completed, .failed, .skipped:
            // The page has not read the last ones yet.
            guard checkedCount == 0, ratings.completed > ratings.failureCount else { return nil }
        }
        completed = ratings.completed
        total = ratings.total
    }

    var text: String {
        "Loading ratings, \(completed.formatted()) of \(DisplayText.count(total, "country", "countries"))"
    }
}

/// The overview of an app without any ratings.
struct RatingsEmptyState: View {
    @Environment(AppServices.self) private var services
    @Environment(AppDetailRefreshModel.self) private var refresh

    let appStoreID: Int64
    let ratings: AppRatings

    var body: some View {
        // It changes with every country, so nothing else reads it.
        let activeRefresh = services.refreshProgressStore.activeRefresh

        if let loading = RatingsLoading(activeRefresh, appStoreID: appStoreID, checkedCount: ratings.countries.count) {
            ProgressView(value: Double(loading.completed), total: Double(loading.total)) {
                Text(loading.text)
                    .monospacedDigit()
            }
            .frame(width: 280)
        } else {
            RatingsDownloadReader(appStoreID: appStoreID) { download in
                let coverage = RatingsCoverage(download, ratings: ratings)
                ContentUnavailableView {
                    Label(coverage.titleWithoutRatings, systemImage: "star")
                } description: {
                    if let lastCheck = ratings.worldwide.last?.date {
                        Text("Checked \(DisplayText.dayAndTime(lastCheck))")
                    } else if let activeRefresh, activeRefresh.phase.isRunning {
                        Text("\(activeRefresh.appName) is being refreshed at the moment.")
                    } else if coverage.loadedCountries.isEmpty {
                        Text("A refresh looks up the ratings in every country, which takes a few minutes.")
                    }
                } actions: {
                    let isPartlyLoaded = coverage.text != nil
                    Button(isPartlyLoaded ? "Load All Countries" : "Refresh Ratings") {
                        // The ranks of the keywords are not on this page.
                        refresh.start(
                            isPartlyLoaded ? .countries(coverage.missingCountries) : .ratingsOfAllCountries,
                            appStoreID: appStoreID, workspace: .ratings, services: services
                        )
                    }
                    .disabled(refresh.isRefreshing)
                }
            }
        }
    }
}

/// Stands in place of a chart that has no line to draw.
struct RatingsNoChart: View {
    let overview: RatingsOverview
    let metric: RatingsMetric
    let appStoreID: Int64

    var body: some View {
        VStack(spacing: 4) {
            switch overview.missingChart(of: metric) {
            case .oneDay:
                title("The chart starts with the second day.")
            case .notChecked:
                title("Not checked in the \(overview.count.period.title.lowercased()).")
                Text("Refresh the ratings or choose a longer period.").captionText()
            case .noRatings:
                let place = overview.countryCode.map { " in \(CountryNames.inSentence($0))" } ?? ""
                title(metric == .ratingCount ? "No ratings\(place) yet" : "No average rating\(place) yet")
                CheckedAgeText(date: overview.lastCheck).captionText()
            case .unknownCountry(let country):
                title("No ratings saved for \(CountryNames.inSentence(country.code))")
                Text("It was not checked yet, or the app is not available there.").captionText()
                RefreshCountryButton(country: country, appStoreID: appStoreID)
                    .padding(.top, 6)
            }
        }
        .multilineTextAlignment(.center)
    }

    private func title(_ text: String) -> some View {
        Text(text).foregroundStyle(.secondary)
    }
}

private struct RefreshCountryButton: View {
    @Environment(AppServices.self) private var services
    @Environment(AppDetailRefreshModel.self) private var refresh

    let country: StorefrontDefinition
    let appStoreID: Int64

    var body: some View {
        Button("Refresh \(country.name) Only") {
            refresh.start(.country(country.code), appStoreID: appStoreID, workspace: .ratings, services: services)
        }
        .disabled(refresh.isRefreshing)
    }
}

/// What stands below the table.
struct RatingsFooter: View {
    let countryCount: Int
    /// Nil while all countries are shown.
    let showAllCountries: (() -> Void)?

    var body: some View {
        Text(DisplayText.count(countryCount, "Country", "Countries"))
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity)
            .overlay(alignment: .trailing) {
                if let showAllCountries {
                    Button("Show All Countries", action: showAllCountries)
                        .controlSize(.small)
                        .fixedSize()
                }
            }
            .padding(.horizontal, 20)
            .frame(height: 34)
    }
}
