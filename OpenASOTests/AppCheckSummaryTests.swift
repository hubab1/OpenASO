import Foundation
import Testing
@testable import OpenASO

/// The second line of an app in the sidebar.
struct AppCheckSummaryTests {
    @Test func upAndDownAreCounted() {
        #expect(summary([5, 2], [9, 4], [7, 6], [3, 8]).text == "3 up, 1 down")
        #expect(summary([5, 2]).text == "1 up")
    }

    @Test func theTwoWorstFactsAreShown() {
        #expect(summary([5, nil], [6, nil], [5, 2], [9, 4], [7, 6]).text == "2 dropped out, 3 up")
        let all = summary([5, nil], [5, 2], [3, 8], [nil, 90])
        #expect(all.text == "1 dropped out, 1 down")
        // The tooltip has the others.
        #expect(all.help(now: Self.now).hasPrefix("1 dropped out, 1 up, 1 down, 1 new\n4 keywords, checked today at "))
        #expect(summary([5, 2], [nil, 90]).text == "1 up, 1 new")
    }

    @Test func onlyTheLastTwoChecksCount() {
        #expect(summary([90, 5, 5]).text == "No change")
        #expect(summary([5, 5, 9]).text == "1 down")
    }

    @Test func keywordsThatStayUnrankedDidNotChange() {
        #expect(summary([nil, nil]).text == "No change")
    }

    @Test func withoutTwoChecksTheKeywordsAreCounted() {
        #expect(summary().text == "No keywords yet")
        #expect(summary().help(now: Self.now) == "")
        #expect(summary([4]).text == "1 keyword")
        #expect(summary([], []).text == "2 keywords")
        #expect(summary([], []).help(now: Self.now) == "2 keywords")
    }

    @Test func ranksThatCannotBeComparedAreNoChange() {
        var summary = AppCheckSummary()
        summary.add(TrackedKeywordChecks(keywordID: "1", appStoreID: 1, queryKey: "1", checks: [
            check(11, .appStoreWeb, at: Self.now), check(18, .iTunesFallback, at: Self.now)
        ]))
        #expect(summary.text == "1 keyword")
    }

    @Test func theTooltipFollowsTheDay() {
        let summary = summary([5, 5])
        #expect(summary.help(now: Self.now).hasPrefix("1 keyword, checked today at "))
        #expect(summary.help(now: Self.now.addingTimeInterval(86_400)).hasPrefix("1 keyword, checked yesterday at "))
    }

    private static let now = Date(timeIntervalSince1970: 2_000_000_000)

    private func summary(_ keywords: [Int?]...) -> AppCheckSummary {
        let checks = keywords.enumerated().map { index, ranks in
            TrackedKeywordChecks(
                keywordID: "\(index)", appStoreID: 1, queryKey: "\(index)",
                checks: ranks.map { check($0, .appStoreWeb, at: Self.now) }
            )
        }
        return AppCheckSummary.summaries(of: checks)[1] ?? AppCheckSummary()
    }

    private func check(_ rank: Int?, _ source: RankingSource, at date: Date) -> KeywordRankingCrawlSummary {
        KeywordRankingCrawlSummary(id: UUID().uuidString, rank: rank, searchedAt: date, source: source, resultCount: 200)
    }
}
