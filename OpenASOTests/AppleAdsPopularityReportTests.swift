import Foundation
import Testing
@testable import OpenASO

struct AppleAdsPopularityReportTests {
    private let weeks = ["2026-11-22", "2026-11-29", "2026-12-06", "2026-12-13"]

    private func value(
        _ term: String, _ week: String?, _ popularity: Int?, rank: Int? = nil, genre: String = "PRODUCTIVITY"
    ) -> AppleAdsSearchTermPopularity {
        AppleAdsSearchTermPopularity(
            searchTerm: term, countryOrRegion: "US", genre: genre, week: week, month: nil,
            rankInGenre: rank, popularityInGenre: nil, popularity1to100: popularity, popularity1to5: nil
        )
    }

    private func report(_ terms: [String], _ values: [AppleAdsSearchTermPopularity]) -> AppleAdsPopularityReport {
        AppleAdsPopularityReport(
            AppleAdsPopularityQuery(terms: terms, countryCode: "us", weekCount: 4),
            values: values,
            window: AppleAdsSearchTermPopularityWindow(start: "2026-11-22", end: "2026-12-19")
        )
    }

    @Test
    func termsAreReadFromCommasTabsAndLinesInOneSpelling() {
        let text = " Meeting  Notes, voice   recorder\nmeeting notes\r\n,, AI Notetaker\tDictation"

        #expect(AppleAdsPopularityQuery.terms(in: text) == ["meeting notes", "voice recorder", "ai notetaker", "dictation"])
        #expect(AppleAdsPopularityQuery.terms(in: " \n , ").isEmpty)
    }

    @Test
    func everyTermHasOneRowWithTheLatestWeek() throws {
        let report = report(["meeting notes"], zip(weeks, [52, 55, 63, 61]).map { value("Meeting Notes", $0, $1, rank: $1) })

        let row = try #require(report.rows.first)
        #expect(report.rows.count == 1)
        #expect(report.missingTerms.isEmpty)
        #expect(row.term == "meeting notes")
        #expect(row.values == [52, 55, 63, 61])
        #expect(row.popularity == 61)
        #expect(row.change == 9)
        #expect(row.isLatestWeek)
        #expect(row.ranks.map(\.text) == ["#61 in Productivity"])
        #expect(report.latestWeek == AppleAdsWeek.start("2026-12-13"))
    }

    @Test
    func termsWithoutDataAreNamed() {
        let report = report(["standup notes", "meeting notes", "daily scrum"], [value("meeting notes", weeks[3], 61)])

        #expect(report.rows.map(\.term) == ["meeting notes"])
        #expect(report.missingTerms == ["standup notes", "daily scrum"])
        #expect(report.missingText == "No data: standup notes, daily scrum.")
        #expect(report.moreMissingTerms == nil)
        #expect(report.summary == "Popularity for 1 search term. No data: standup notes, daily scrum.")
    }

    @Test
    func manyTermsWithoutDataAreCounted() {
        let report = report(["a", "b", "c", "d", "e", "f", "g", "notes"], [value("notes", weeks[3], 61)])

        #expect(report.missingText == "No data: a, b, c, d, e and 2 more.")
        #expect(report.moreMissingTerms == "f, g")
    }

    @Test
    func anAnswerWithoutAnyDataSaysWhatWasSearched() {
        #expect(report(["a", "b", "c"], []).emptyTitle == "No popularity data for these 3 terms in the United States")
        #expect(report(["standup notes"], []).emptyTitle == "No popularity data for “standup notes” in the United States")
        #expect(report(["standup notes"], []).summary == "No popularity data for “standup notes” in the United States")
        #expect(report(["standup notes"], []).latestWeek == nil)
    }

    @Test
    func weeksWithoutDataLeaveAGap() throws {
        let report = report(
            ["voice recorder", "interview notes"],
            [
                value("voice recorder", weeks[0], 40), value("voice recorder", weeks[2], 44), value("voice recorder", weeks[3], 38),
                value("interview notes", weeks[1], 30, rank: 12)
            ]
        )

        #expect(report.rows[0].values == [40, nil, 44, 38])
        #expect(report.rows[0].change == -2)

        let older = report.rows[1]
        #expect(older.values == [nil, 30, nil, nil])
        #expect(older.popularity == 30)
        #expect(older.change == nil)
        #expect(!older.isLatestWeek)
        #expect(older.week == AppleAdsWeek.start(weeks[1]))
        #expect(older.ranks.map(\.rank) == [12])
    }

    @Test
    func aWeekThatNoTermHasLeavesAGapToo() {
        let report = report(["notes"], [value("notes", weeks[0], 40), value("notes", weeks[3], 44)])

        #expect(report.weeks.count == 4)
        #expect(report.rows[0].values == [40, nil, nil, 44])
    }

    @Test
    func ranksOfSeveralGenresStartWithTheBest() {
        let report = report(
            ["meeting notes"],
            [
                value("meeting notes", weeks[3], 61, rank: 80, genre: "BUSINESS"),
                value("meeting notes", weeks[3], 61, rank: 26, genre: "PRODUCTIVITY"),
                value("meeting notes", weeks[2], 60, rank: 3, genre: "EDUCATION")
            ]
        )

        #expect(report.rows[0].values == [nil, nil, 60, 61])
        #expect(report.rows[0].ranks.map(\.text) == ["#26 in Productivity", "#80 in Business"])
    }

    @Test
    func aRowWithoutRankOrPopularityStaysReadable() {
        let row = report(["notes"], [value("notes", weeks[3], nil)]).rows[0]

        #expect(row.popularity == nil)
        #expect(row.ranks.isEmpty)
        #expect(row.accessibilityText == "notes, no popularity")
        #expect(row.trendText == "Not enough data for a trend")
    }

    @Test
    func termsWithoutARankStayAtTheEnd() {
        let rows = report(["first", "none", "second"], [
            value("first", "2026-12-13", 50, rank: 9), value("none", "2026-12-13", 50), value("second", "2026-12-13", 50, rank: 40)
        ]).rows
        for (order, terms) in [(SortOrder.forward, ["first", "second", "none"]), (.reverse, ["second", "first", "none"])] {
            let byRank = KeyPathComparator(\AppleAdsPopularityRow.bestRank, comparator: MissingLastComparator<Int>(), order: order)
            #expect(rows.sorted(using: byRank).map(\.term) == terms)
        }
    }

    @Test
    func anotherSpellingFromAppleIsNotLost() {
        let report = report(["voicerecorder"], [value("voice recorder", weeks[3], 61)])

        #expect(report.rows.map(\.term) == ["voice recorder"])
        #expect(report.missingTerms == ["voicerecorder"])
    }

    @Test
    func theTrendIsToldInWords() {
        let report = report(
            ["up", "down", "same"],
            [
                value("up", weeks[0], 52), value("up", weeks[3], 61), value("down", weeks[0], 61), value("down", weeks[3], 52),
                value("same", weeks[0], 52), value("same", weeks[3], 52)
            ]
        )

        #expect(report.rows.map(\.trendText) == [
            "Popularity went up from 52 to 61", "Popularity went down from 61 to 52",
            "Popularity is 52, the same as in the first week"
        ])
    }

    @Test
    func copiedRowsFitIntoASpreadsheet() {
        let report = report(
            ["meeting notes", "voice memo"],
            [value("meeting notes", weeks[3], 61, rank: 26), value("voice memo", weeks[2], 40)]
        )

        #expect(AppleAdsPopularityReport.text(for: report.rows) == """
            meeting notes\t61\t26\tProductivity\t2026-12-13
            voice memo\t40\t\t\t2026-12-06
            """)
    }

    @Test(arguments: [
        ("PRODUCTIVITY", "Productivity"), ("SOCIAL_NETWORKING", "Social Networking"),
        ("HEALTH_FITNESS", "Health & Fitness"), ("PRODUCTIVITY_UTILITIES", "Productivity & Utilities"),
        ("Productivity", "Productivity"), ("", "")
    ])
    func genresHaveNames(code: String, name: String) {
        #expect(AppleAdsGenre.name(for: code) == name)
    }

    @Test
    func aWeekIsWrittenAsItsFirstAndLastDay() throws {
        let week = try #require(AppleAdsWeek.start("2026-12-13"))
        let text = AppleAdsWeek.text(for: week, locale: Locale(identifier: "en_GB"))

        #expect(text.hasPrefix("13"))
        #expect(text.contains("19 Dec 2026"))
        // American English with the formats of the United Kingdom
        #expect(AppleAdsWeek.text(for: week, locale: Locale(identifier: "en_US@rg=gbzzzz")) == text)
    }
}

struct AppleAdsTrendScaleTests {
    @Test
    func aSmallChangeDoesNotFillTheHeight() {
        let scale = AppleAdsTrendScale([60, 61, nil, 60])

        #expect(abs(scale.height(of: 60) - 0.475) < 0.001)
        #expect(abs(scale.height(of: 61) - 0.525) < 0.001)
    }

    @Test
    func aBigChangeFillsTheHeight() {
        let scale = AppleAdsTrendScale([20, nil, 80])

        #expect(scale.height(of: 20) == 0)
        #expect(scale.height(of: 80) == 1)
    }

    @Test
    func aSingleValueLiesInTheMiddle() {
        #expect(AppleAdsTrendScale([nil, 48]).height(of: 48) == 0.5)
    }
}
