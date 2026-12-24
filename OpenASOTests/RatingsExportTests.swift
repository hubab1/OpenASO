import Foundation
import SwiftData
import Testing
@testable import OpenASO

struct RatingsExportTests {
    private let modelStore: BackgroundModelStore

    init() throws {
        modelStore = BackgroundModelStore(modelContainer: try ModelContainerFactory.makeModelContainer(isStoredInMemoryOnly: true))
    }

    @Test
    func reviewsFollowTheFilterAndAreComplete() async throws {
        try await modelStore.write { modelContext in
            for index in 0..<40 { modelContext.insert(makeStoredReview(index, rating: index < 30 ? 1 : 5)) }
            let review = makeStoredReview(
                50, storefront: "de", rating: 2, title: "=1+1", content: "Schade, \"Google\" fehlt.\nSehr schade.", reviewer: "@maya"
            )
            review.version = "2.4"
            review.assumedLanguageCode = "de"
            review.translatedTitle = "Too bad"
            review.translatedContent = "Google is missing."
            review.translationLanguage = "English"
            review.developerResponseBody = "- It is back"
            review.developerResponseModifiedAt = Date(timeIntervalSince1970: 5_000)
            modelContext.insert(review)
        }

        let export = try await modelStore.read {
            try ReviewsCSVExporter.csv(ReviewFilter(appStoreID: 123, stars: .oneAndTwo), appName: "Granola", in: $0)
        }
        #expect(export.contents == "31 of 41 reviews")
        #expect(!export.isEmpty)
        let rows = CSVTable.parse(export.csv)
        #expect(rows.count == 32)
        #expect(rows[0] == [
            "App Name", "App Id", "Country", "Country Code", "Date", "Stars", "Title", "Text", "App Version", "Reviewer",
            "Language", "Translated Title", "Translated Text", "Translation Language", "Reply", "Reply Date"
        ])
        #expect(rows[1] == [
            "Granola", "123", "Germany", "de", CSVTable.string(from: Date(timeIntervalSince1970: 1_050)), "2",
            "'=1+1", "Schade, \"Google\" fehlt.\nSehr schade.", "2.4", "'@maya",
            "German", "Too bad", "Google is missing.", "English", "'- It is back", CSVTable.string(from: Date(timeIntervalSince1970: 5_000))
        ])
        #expect(rows[2].suffix(4) == ["", "", "", ""])

        let nothing = try await modelStore.read {
            try ReviewsCSVExporter.csv(ReviewFilter(appStoreID: 123, searchText: "outlook"), appName: "Granola", in: $0)
        }
        #expect(nothing.isEmpty)
    }

    @Test
    func theRatingHistoryHasARowForEachCountryAndCheck() async throws {
        let now = Date.now
        @Sendable func day(_ daysAgo: Int) -> Date { now.addingTimeInterval(Double(-daysAgo) * 86_400) }
        try await modelStore.write { modelContext in
            var ratings = [("us", 1, 20), ("us", 3, 18), ("de", 2, 7), ("us", 200, 5)].map { storefront, daysAgo, count in
                AppDailyRating(
                    appStoreID: 123, storefront: storefront, ratingCount: count, averageRating: 4.77,
                    fiveStarRatingCount: storefront == "de" ? nil : count - 1, observedAt: day(daysAgo)
                )
            }
            ratings.append(AppDailyRating(
                appStoreID: 9, storefront: "us", ratingCount: 1, averageRating: 1, observedAt: day(1)
            ))
            try insertRatings(ratings.map(RatingHistoryRecord.init), in: modelContext)
        }
        func export(_ storefrontCode: String?, _ period: Period) async throws -> CSVExport {
            try await modelStore.read {
                try AppDetailRatingsCSVExporter.history(
                    appStoreID: 123, appName: "Granola", storefrontCode: storefrontCode, period: period, in: $0
                )
            }
        }

        let everything = try await export(nil, .allTime)
        #expect(everything.contents == "4 checks of 2 countries")
        let rows = CSVTable.parse(everything.csv)
        #expect(rows[0].prefix(7) == ["App Name", "App Id", "Country", "Country Code", "Date", "Rating Count", "Average Rating"])
        #expect(rows.dropFirst().map { [$0[2], $0[5]] } == [
            ["Germany", "7"], ["United States", "5"], ["United States", "18"], ["United States", "20"]
        ])
        #expect(rows[1][6] == "4.77")
        #expect(rows[1][11] == "")
        #expect(rows[4][11] == "19")
        #expect(rows.allSatisfy { $0.count == rows[0].count })

        let lastMonth = try await export("us", .last30Days)
        #expect(lastMonth.contents == "2 checks of 1 country from the last 30 days")
        #expect(try await export("fr", .allTime).isEmpty)
    }

    @Test
    func ratingsByCountryFollowTheChosenCountry() async throws {
        try await modelStore.write { modelContext in
            for (storefront, count) in [("us", 20), ("de", 30)] {
                modelContext.insert(LatestAppRating(
                    appStoreID: 123, storefront: storefront, ratingCount: count, averageRating: 4.5, observedAt: .now
                ))
            }
        }
        func export(_ storefront: StorefrontFilter) async throws -> CSVExport {
            try await modelStore.read {
                try AppDetailRatingsCSVExporter.latest(
                    appStoreID: 123, appName: "+Granola", selectedStorefrontFilter: storefront, in: $0
                )
            }
        }

        let all = try await export(.all)
        #expect(all.contents == "Ratings of 2 countries")
        #expect(CSVTable.parse(all.csv).dropFirst().map { $0[2] } == ["de", "us"])
        #expect(CSVTable.parse(all.csv)[1][0] == "'+Granola")
        #expect(try await export(.storefront(code: "us", title: "United States")).contents == "Ratings of 1 country")
        #expect(try await export(.storefront(code: "fr", title: "France")).isEmpty)
    }

    @Test
    func textCannotRunAsAFormula() {
        #expect(["=SUM(A1)", "+1", "-1", "@name", "\tx", "\r\nx", "＝1"].map { CSVTable.text($0) }
            == ["'=SUM(A1)", "'+1", "'-1", "'@name", "'\tx", "'\r\nx", "'＝1"])
        #expect(["Good", "4 - 1", " =1", ""].map { CSVTable.text($0) } == ["Good", "4 - 1", " =1", ""])
        #expect(CSVTable.text(nil) == "")
    }
}
