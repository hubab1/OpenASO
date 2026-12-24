import Foundation
import Testing
@testable import OpenASO

struct RatingsDownloadLogTests {
    private let log: RatingsDownloadLog
    private let allCountries = Set(StorefrontCatalog.definitions.map(\.code))

    init() throws {
        let name = "ratings.download.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        log = RatingsDownloadLog(defaults: defaults)
    }

    @Test
    func itKeepsWhatWasWrittenDown() {
        #expect(log.download(of: 1) == nil)
        log.updateReviews(1, in: "de") { $0 = ReviewDownload(ratingCount: 12, nextPage: 4, isUnverified: true, isWaiting: true) }
        log.updateReviews(1, in: "us") { $0 = ReviewDownload(ratingCount: 3) }
        log.update(1) { $0.checkedCountries = ["de", "us", "fr"] }
        #expect(log.download(of: 1) == RatingsDownload(checkedCountries: ["de", "us", "fr"], reviews: [
            "de": ReviewDownload(ratingCount: 12, nextPage: 4, isUnverified: true, isWaiting: true),
            "us": ReviewDownload(ratingCount: 3),
        ]))
        #expect(log.download(of: 2) == nil)
    }

    @Test
    func changesAreReported() async {
        var changes = log.changes().makeAsyncIterator()
        log.update(1) { $0.checkedCountries = ["de"] }
        #expect(await changes.next() != nil)
    }

    @Test
    func anAppOfAnEarlierVersionHasAllCountries() {
        let counts = Dictionary(uniqueKeysWithValues: allCountries.sorted().prefix(160).map { ($0, 5) })
        log.prepare([1, 2, 3], ratingCounts: [1: counts, 2: ["us": 8]], allCountries: allCountries)
        #expect(log.download(of: 1)?.checkedCountries == allCountries)
        #expect(log.download(of: 1)?.reviews.count == 160)
        #expect(log.download(of: 1)?.reviews.values.allSatisfy { $0.isUnverified } == true)
        // The ranking of a keyword brings the ratings of a single country.
        #expect(log.download(of: 2) == RatingsDownload(checkedCountries: ["us"]))
        #expect(log.download(of: 3)?.checkedCountries.isEmpty != false)

        log.updateReviews(1, in: "us") { $0.ratingCount = 9 }
        log.prepare([1], ratingCounts: [1: counts], allCountries: allCountries)
        #expect(log.download(of: 1)?.reviews["us"]?.ratingCount == 9)
    }
}

struct ReviewCheckPlanTests {
    private func country(
        _ code: String, always: Bool = false, ratings: Int?, before: Int? = nil, isWaiting: Bool = false, nextPage: Int? = nil
    ) -> ReviewCheckPlan.Country {
        .init(
            code: code, isAlwaysChecked: always, ratingCount: ratings,
            download: before.map { ReviewDownload(ratingCount: $0, nextPage: nextPage, isWaiting: isWaiting) }
        )
    }

    @Test
    func theBiggestIncreaseComesFirst() {
        let plan = ReviewCheckPlan([
            country("us", always: true, ratings: 10, before: 10),
            country("de", ratings: 30, before: 10),
            country("fr", ratings: 90, before: 10),
            country("it", ratings: 5, before: 10),
            country("jp", ratings: 10, before: 10),
            country("br", always: true, ratings: 0),
            country("gb", always: true, ratings: nil, before: 4),
            country("es", ratings: nil, before: 4, nextPage: 3),
        ])
        #expect(plan.countries == ["fr", "de", "gb", "us", "es"])
        #expect(plan.leftOut.isEmpty)
    }

    @Test
    func theCountriesThatWereLeftOutComeFirstTheNextTime() {
        let codes = (100..<150).map(String.init)
        let first = ReviewCheckPlan(codes.map { country($0, ratings: 5) })
        #expect(first.countries == Array(codes.prefix(40)))
        #expect(first.leftOut == Array(codes.suffix(10)))

        let second = ReviewCheckPlan(codes.map {
            country($0, ratings: 50, before: 5, isWaiting: first.leftOut.contains($0))
        })
        #expect(second.countries.prefix(10) == codes.suffix(10)[...])
        #expect(second.countries.count == 40)
    }
}

struct RatingsCoverageTests {
    private let allCountries = Set(StorefrontCatalog.definitions.map(\.code))

    private func text(_ countries: Set<String>) -> String? {
        RatingsCoverage(RatingsDownload(checkedCountries: countries), ratingCounts: [:], allCountries: allCountries).text
    }

    @Test
    func aFewCountriesAreNamed() {
        #expect(text(["us"]) == "Loaded: United States")
        #expect(text(["us", "de"]) == "Loaded: Germany and United States")
        #expect(text(["us", "de", "jp"]) == "Loaded: Germany, Japan and United States")
        #expect(text(["us", "de", "jp", "fr"]) == "Loaded: 4 of \(allCountries.count) countries")
    }

    @Test
    func thereIsNothingToSayWhenAllOrNoneAreLoaded() {
        #expect(text([]) == nil)
        #expect(text(allCountries) == nil)
        let earlierVersion = Dictionary(uniqueKeysWithValues: allCountries.dropFirst(9).map { ($0, 1) })
        #expect(RatingsCoverage(nil, ratingCounts: earlierVersion, allCountries: allCountries).text == nil)
    }

    @Test
    func anAppWithoutRatingsNamesTheCheckedCountries() {
        func title(_ countries: Set<String>) -> String {
            RatingsCoverage(
                RatingsDownload(checkedCountries: countries), ratingCounts: [:], allCountries: allCountries
            ).titleWithoutRatings
        }
        #expect(title([]) == "Not checked yet")
        #expect(title(["us"]) == "No ratings yet in the United States")
        #expect(title(["us", "jp", "de"]) == "No ratings yet in Germany, Japan and the United States")
        #expect(title(["us", "de", "jp", "fr"]) == "No ratings yet in the 4 checked countries")
        #expect(title(allCountries) == "No ratings yet in any country")
    }

    @Test
    func ratingsFromARankingCountAsLoaded() {
        let coverage = RatingsCoverage(nil, ratingCounts: ["us": 4, "xx": 1], allCountries: allCountries)
        #expect(coverage.loadedCountries == ["us"])
        #expect(coverage.missingCountries.count == allCountries.count - 1)
    }

    @Test
    func missingReviewsAreNamedForTheCountriesOnScreen() throws {
        let download = RatingsDownload(reviews: [
            "de": ReviewDownload(ratingCount: 1, nextPage: 3), "jp": ReviewDownload(ratingCount: 1, nextPage: 2),
            "us": ReviewDownload(ratingCount: 1), "fr": ReviewDownload(nextPage: 1, isWaiting: true),
        ])
        let all = try #require(ReviewCoverage(download, storefrontCode: nil).message)
        #expect(all.text == "Older reviews are still missing: Germany and Japan")
        #expect(all.action == "Download Again")
        #expect(all.countries == ["de", "jp"])
        #expect(ReviewCoverage(download, storefrontCode: "de").message?.text == "Older reviews are still missing.")
        #expect(ReviewCoverage(download, storefrontCode: "us").message == nil)
        #expect(ReviewCoverage(download, storefrontCode: "fr").message?.text == "Some reviews are not loaded yet.")
        #expect(ReviewCoverage(nil, storefrontCode: nil).message == nil)
    }
}
