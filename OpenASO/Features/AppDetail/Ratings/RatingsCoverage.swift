import SwiftUI

/// The countries whose ratings are loaded, and those that are not.
struct RatingsCoverage: Equatable {
    let loadedCountries: Set<String>
    let missingCountries: Set<String>

    /// - Parameters:
    ///   - download: Nil for an app that no refresh has written down yet.
    ///   - ratingCounts: The stored number of ratings of each country.
    init(_ download: RatingsDownload?, ratingCounts: [String: Int], allCountries: Set<String>) {
        let checked = (download ?? RatingsDownload(assumedFrom: ratingCounts, allCountries: allCountries)).checkedCountries
        loadedCountries = checked.union(ratingCounts.keys).intersection(allCountries)
        missingCountries = allCountries.subtracting(loadedCountries)
    }

    init(_ download: RatingsDownload?, ratings: AppRatings) {
        self.init(
            download,
            ratingCounts: ratings.countries.mapValues { $0.last?.rating.count ?? 0 },
            allCountries: Set(StorefrontCatalog.definitions.map(\.code))
        )
    }

    /// Nil when all countries are loaded, or none of them.
    var text: String? {
        guard !missingCountries.isEmpty, !loadedCountries.isEmpty else { return nil }
        let total = loadedCountries.count + missingCountries.count
        return "Loaded: " + countryNames(of: loadedCountries, orCount: "\(loadedCountries.count) of \(total) countries")
    }

    /// Says for an app without any ratings where they were looked up.
    var titleWithoutRatings: String {
        if loadedCountries.isEmpty { return "Not checked yet" }
        if missingCountries.isEmpty { return "No ratings yet in any country" }
        if loadedCountries.count > 3 { return "No ratings yet in the \(loadedCountries.count) checked countries" }
        let countries = loadedCountries.sorted { StorefrontCatalog.country($0).name < StorefrontCatalog.country($1).name }
        return "No ratings yet in \(CountryNames.inSentence(countries))"
    }
}

/// The countries of which some public reviews are not loaded.
struct ReviewCoverage: Equatable {
    /// They have their newest reviews.
    let countriesWithoutOlderReviews: Set<String>
    /// A refresh left them out, because it loads the reviews of a limited number of countries.
    let waitingCountries: Set<String>
    /// Whether only one country is on screen.
    private let showsOneCountry: Bool

    /// - Parameter storefrontCode: The country on screen, nil for all of them.
    init(_ download: RatingsDownload?, storefrontCode: String?) {
        let reviews = (download?.reviews ?? [:]).filter { storefrontCode == nil || $0.key == storefrontCode }
        countriesWithoutOlderReviews = Set(reviews.filter { $0.value.lacksOlderReviews }.keys)
        waitingCountries = Set(reviews.filter { $0.value.isWaiting && !$0.value.lacksOlderReviews }.keys)
        showsOneCountry = storefrontCode != nil
    }

    /// Nil when nothing is missing.
    var message: (text: String, action: String, countries: Set<String>)? {
        if !countriesWithoutOlderReviews.isEmpty {
            return ("Older reviews are still missing" + ending(countriesWithoutOlderReviews), "Download Again", countriesWithoutOlderReviews)
        }
        if !waitingCountries.isEmpty {
            return ("Some reviews are not loaded yet" + ending(waitingCountries), "Load Reviews", waitingCountries)
        }
        return nil
    }

    private func ending(_ countries: Set<String>) -> String {
        showsOneCountry ? "." : ": " + countryNames(of: countries, orCount: "\(countries.count) countries")
    }
}

/// Names up to three countries. More of them would only make the text long.
private func countryNames(of codes: Set<String>, orCount count: String) -> String {
    codes.count > 3 ? count : codes.map { StorefrontCatalog.country($0).name }.sorted().englishList
}

/// Says above the table which countries the ratings are from, and loads the others.
struct RatingsCoverageRow: View {
    let appStoreID: Int64
    let ratings: AppRatings

    var body: some View {
        RatingsDownloadReader(appStoreID: appStoreID) { download in
            let coverage = RatingsCoverage(download, ratings: ratings)
            if let text = coverage.text {
                VStack(spacing: 0) {
                    LoadCountriesRow(
                        text: text, title: "Load All Countries", countries: coverage.missingCountries, appStoreID: appStoreID
                    )
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
                    Divider()
                }
            }
        }
    }
}

/// Says that public reviews are missing, and loads them. It takes no room when nothing is missing.
struct ReviewCoverageRow: View {
    @Environment(AppServices.self) private var services

    let appStoreID: Int64
    /// Nil for all countries.
    let storefrontCode: String?

    var body: some View {
        RatingsDownloadReader(appStoreID: appStoreID) { download in
            // A download that goes on has no older reviews yet either.
            if !isLoading, let message = ReviewCoverage(download, storefrontCode: storefrontCode).message {
                LoadCountriesRow(
                    text: message.text, title: message.action, countries: message.countries, appStoreID: appStoreID
                )
                .padding(.bottom, 10)
            }
        }
    }

    private var isLoading: Bool {
        guard let refresh = services.refreshProgressStore.activeRefresh else { return false }
        return refresh.phase.isRunning && refresh.appStoreID == appStoreID && refresh.reviewsProgress.total > 0
    }
}

private struct LoadCountriesRow: View {
    @Environment(AppServices.self) private var services
    @Environment(AppDetailRefreshModel.self) private var refresh

    let text: String
    let title: String
    let countries: Set<String>
    let appStoreID: Int64

    var body: some View {
        MessageRow(.info, text, action: refresh.isRefreshing ? nil : .init(title) {
            refresh.start(.countries(countries), appStoreID: appStoreID, workspace: .ratings, services: services)
        })
    }
}

/// Reads how far an app is loaded, again after every change, but not more often than every two seconds.
struct RatingsDownloadReader<Content: View>: View {
    private struct Reading {
        let appStoreID: Int64
        let download: RatingsDownload?
    }

    @Environment(AppServices.self) private var services

    let appStoreID: Int64
    @ViewBuilder let content: (RatingsDownload?) -> Content

    @State private var reading: Reading?

    var body: some View {
        // The stack stays when it is empty, which keeps the task running.
        ZStack {
            if let reading, reading.appStoreID == appStoreID {
                content(reading.download)
            }
        }
        .task(id: appStoreID) {
            let log = services.ratingsDownloadLog
            // Listens before it reads, so that no change gets lost.
            let changes = log.changes()
            reading = Reading(appStoreID: appStoreID, download: await log.readDownload(of: appStoreID))
            for await _ in changes {
                reading = Reading(appStoreID: appStoreID, download: await log.readDownload(of: appStoreID))
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }
}

#Preview("Coverage") {
    VStack(alignment: .leading, spacing: 12) {
        MessageRow(.info, "Loaded: United States", action: .init("Load All Countries") {})
        MessageRow(.info, "Loaded: 12 of 174 countries", action: .init("Load All Countries") {})
        MessageRow(.info, "Older reviews are still missing: Germany and Japan", action: .init("Download Again") {})
    }
    .padding()
    .frame(width: 520)
}
