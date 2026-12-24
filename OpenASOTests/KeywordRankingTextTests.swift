import Foundation
import Testing
@testable import OpenASO

/// The sentences of the sheet "Apps in Ranking".
struct KeywordRankingTextTests {
    @Test(arguments: [
        (2, 188, true, "#2 of 188"),
        (112, 200, true, "#112 of 200"),
        // The open app can rank for a keyword that it does not track.
        (2, 188, false, "#2 of 188"),
        // Such a check was saved without the number of its apps.
        (4, 0, true, "#4"),
        (nil, 200, true, "Not ranked in the first 200"),
        (nil, 200, false, "200 apps"),
        (nil, 1, false, "1 app"),
    ])
    func theHeaderShowsTheRankOfTheOpenApp(rank: Int?, count: Int, isTracked: Bool, text: String) {
        let result = KeywordRankingRankText(
            check: .sample("check", rank: rank, resultCount: count), isTracked: isTracked
        )
        #expect(result.full == text)
        #expect(text.hasPrefix(result.main))
        #expect(text.hasSuffix(result.addition))
    }

    @Test(arguments: [
        (11, .appStoreWebFirst(11), "#11 of 188"),
        (12, .appStoreWebFirst(11), "#12* of 188"),
        (2, .iTunesFallback, "#2* of 188"),
        (nil, .iTunesFallback, "Not ranked in the first 200"),
    ] as [(Int?, RankingSource, String)])
    func aStarMarksARankFromTheSearchService(rank: Int?, source: RankingSource, text: String) {
        let check = KeywordRankingCrawlSummary.sample("check", rank: rank, resultCount: 188, source: source)
        let result = KeywordRankingRankText(check: check, isTracked: true)
        #expect(result.full == text)
        #expect(result.isFromSearchService == text.contains("*"))
    }

    @Test(arguments: [
        (11, .appStoreWebFirst(11), false),
        (12, .appStoreWebFirst(11), true),
        (200, .appStoreWeb, false),
        (1, nil, false),
    ] as [(Int, RankingSource?, Bool)])
    func rowsFromTheSearchServiceAreExplained(rank: Int, source: RankingSource?, isExplained: Bool) {
        let state = KeywordRankingCellState(
            keyword: RankedKeyword(term: "meeting notes", storefrontCode: "us", platform: .iphone), source: source,
            columns: [.rank], canTickMore: true, isLoadingPrices: false, refreshingIDs: []
        )
        #expect(state.note(forRank: rank) == (isExplained ? RankText.searchServiceNote(for: [.iphone]) : nil))
    }

    @Test
    func theMenuOfTheChecksHasShortTexts() {
        #expect(KeywordRankingRankText.rank(2, of: 188).short == "#2 of 188")
        #expect(KeywordRankingRankText.rank(4, of: 0).short == "#4")
        #expect(KeywordRankingRankText.notRanked.short == "Not ranked")
        #expect(KeywordRankingRankText.apps(35).short == "35 apps")
    }

    @Test
    func olderChecksAreListedByMonth() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let newest = try Date("2026-12-24T09:00:00Z", strategy: .iso8601)
        let checks = (0 ..< 40).map { day in
            KeywordRankingCrawlSummary.sample("\(day)", checkedAt: newest.addingTimeInterval(TimeInterval(-day) * 86_400))
        }

        let list = KeywordRankingCheckList(checks, calendar: calendar)

        #expect(list.recent.map(\.id) == (0 ..< 14).map(String.init))
        // The first months have the 10 December to the 1 December, and all of November from the 30th to the 15th.
        #expect(list.months.count == 2)
        #expect(list.months.first?.checks.map(\.id) == (14 ..< 24).map(String.init))
        #expect(list.months.last?.checks.map(\.id) == (24 ..< 40).map(String.init))
        #expect(KeywordRankingCheckList(Array(checks.prefix(3)), calendar: calendar).months.isEmpty)
    }

    @Test
    func anOlderCheckSaysWhichValuesAreNewerAndWhichAppsAreMissing() {
        let check = KeywordRankingCrawlSummary.sample("older", checkedAt: Date(timeIntervalSince1970: 0), resultCount: 188)
        let day = DisplayText.moment(check.searchedAt)
        func text(_ appCount: Int?) -> String { KeywordRankingOlderCheckText(check: check, appCount: appCount).text }

        let complete = "These are the ranks of \(day). Ratings, prices and screenshots are the newest saved ones."
        #expect(text(nil) == complete)
        #expect(text(188) == complete)
        #expect(text(3) == "These are the ranks of \(day). Only 3 of 188 apps were saved."
            + " Ratings, prices and screenshots are the newest saved ones.")
    }

    @Test(arguments: [
        (0, nil, "Tick 2 to 10 apps to compare prices. Right-click an app to open it in the App Store or track it."),
        (1, nil, "1 app ticked. Tick at least one more to compare prices."),
        (4, nil, "4 apps ticked."),
        (10, nil, "10 apps ticked. That is the most you can compare."),
        (0, 3, "3 of 188 apps found."),
        (0, 0, "0 of 188 apps found."),
        (4, 3, "3 of 188 apps found. 4 apps ticked."),
    ])
    func theHintFollowsTheTicksAndTheSearch(tickCount: Int, foundCount: Int?, text: String) {
        #expect(KeywordRankingHint.list(ticked: tickCount, found: foundCount, of: 188).text == text)
    }

    @Test
    func theHintOfPricesTellsWhoseTheyAre() {
        #expect(KeywordRankingHint.prices(.ticked(5), areFromToday: true).text
            == "App Store prices of the 5 apps you ticked, checked today. Apple may not list every purchase.")
        #expect(KeywordRankingHint.prices(.suggested(firstCount: 5, others: ["Granola"]), areFromToday: false).text
            == "App Store prices of the first 5 apps and Granola. To compare others, tick 2 to 10 apps in the table."
            + " Apple may not list every purchase.")
        #expect(KeywordRankingPriceChoice.suggested(firstCount: 1, others: []).text == "the first app")
        #expect(KeywordRankingPriceChoice.suggested(firstCount: 5, others: ["Otter", "Granola"]).text
            == "the first 5 apps, Otter and Granola")
    }
}
