import CoreGraphics
import Foundation
import Testing
@testable import OpenASO

@MainActor
struct KeywordRankingChartTests {
    // MARK: - Lines

    @Test
    func aLineHasEveryCheckOfThePeriod() throws {
        let chart = makeChart([
            makeKeywordRow("ai notes", checks: ChartCheck.daily([9, 7, nil, 4])),
            makeKeywordRow("meeting notes", checks: ChartCheck.daily([12, 15]))
        ])
        #expect(chart.lines.map(\.keyword) == ["ai notes", "meeting notes"])
        #expect(chart.lines[0].points.map(\.rank) == [9, 7, nil, 4])
        #expect(chart.lines[0].points.map(\.column) == [0, 1, 2, 3])
        // The second keyword is two days younger.
        #expect(chart.lines[1].points.map(\.column) == [2, 3])
        #expect(chart.scale?.ranks == [3, 5, 10, 15])
    }

    @Test
    func aLostKeywordKeepsItsColumnsButHasNoRankInTheLegend() throws {
        let line = try #require(makeChart([makeKeywordRow("ai notes", checks: ChartCheck.daily([22, nil, nil]))]).lines.first)
        #expect(line.points.map(\.rank) == [22, nil, nil])
        #expect(RankText.marked(line.latestCheck) == "Not ranked")
        #expect(RankText.spoken(line.latestCheck) == "Not ranked")
    }

    @Test
    func theLegendKnowsAnOlderCheckThanThePeriod() throws {
        let row = makeKeywordRow("ai notes", checks: ChartCheck.daily([6, 5, 4])).limitingTrend(to: ChartCalendar.now)
        let chart = makeChart([row, makeKeywordRow("meeting notes", checks: [])])
        #expect(chart.lines.allSatisfy { $0.points.isEmpty })
        #expect(chart.lines.map { RankText.marked($0.latestCheck) } == ["#4", "Not checked yet"])
        #expect(chart.scale == nil)
        #expect(chart.timeline.columns.isEmpty)
    }

    @Test
    func ranksFromTwoSourcesCanNotBeCompared() throws {
        let page = ChartCheck.daily([11, 11, 10, 10])
        let checks = [page[0], ChartCheck(rank: 18, date: page[1].date, source: .iTunesFallback), page[2], page[3]]
        let line = try #require(makeChart([makeKeywordRow("ai notes", checks: checks)]).lines.first)
        #expect(line.points.map(\.isComparable) == [true, false, false, true])
        #expect(line.points.map(\.isFromSearchService) == [false, true, false, false])
    }

    @Test
    func aCheckWithoutTheAppIsNotFromTheSearchService() {
        let chart = makeChart([makeKeywordRow("ai notes", checks: ChartCheck.daily([nil, 8], source: .iTunesFallback))])
        #expect(chart.lines[0].points.map(\.isFromSearchService) == [false, true])
    }

    // MARK: - Texts

    @Test
    func aLineIsNamedAfterKeywordCountryAndDevice() {
        let chart = makeChart([
            makeKeywordRow("ai meeting notes", storefront: "ca", ranks: [1]),
            makeKeywordRow("ai meeting notes", platform: .ipad, ranks: [1])
        ])
        #expect(chart.lines.map(\.fullName) == ["ai meeting notes, Canada, iPhone", "ai meeting notes, United States, iPad"])
    }

    @Test
    func oneSentenceSumsTheChartUp() {
        let chart = makeChart([
            makeKeywordRow("up", checks: ChartCheck.daily([9, 7, 4])),
            makeKeywordRow("new", checks: ChartCheck.daily([nil, 7, 4])),
            makeKeywordRow("down", checks: ChartCheck.daily([2, 3, 4])),
            makeKeywordRow("lost", checks: ChartCheck.daily([2, 3, nil])),
            makeKeywordRow("same", checks: ChartCheck.daily([2, 3, 2])),
            makeKeywordRow("one check", checks: ChartCheck.daily([2]))
        ])
        #expect(chart.summary == "6 keywords since 22 Dec: 2 went up, 1 went down, 1 dropped out, 1 unchanged")
        #expect(makeChart([makeKeywordRow("one check", checks: ChartCheck.daily([2]))]).summary == "1 keyword since today")
        #expect(makeChart([makeKeywordRow("none", checks: [])]).summary == "1 keyword, no checks in this period")
    }

    @Test
    func voiceOverHearsABetterRankAsAHigherValue() throws {
        let chart = makeChart([
            makeKeywordRow("ai meeting notes", storefront: "ca", checks: ChartCheck.daily([6, nil, 4]))
        ])
        let line = try #require(HistoryChartDescriptor(chart).lines.first)
        #expect(line.name == "ai meeting notes, Canada, iPhone")
        #expect(line.points.map(\.value) == [-6, nil, -4])

        let descriptor = HistoryChartDescriptor(chart).makeChartDescriptor()
        #expect(descriptor.summary == chart.summary)
        #expect(descriptor.series.first?.dataPoints.map(\.label) == [nil, "Not ranked", nil])
        #expect(descriptor.yAxis?.valueDescriptionProvider(-4) == "Rank 4")
    }

    @Test
    func aRankSaysWhereItComesFrom() {
        #expect(RankText.short(18) == "#18")
        #expect(RankText.marked(18, isFromSearchService: true) == "#18*")
        #expect(RankText.spoken(18) == "Rank 18")
        #expect(RankText.searchServiceNote(for: [.iphone]) == "From Apple's search service. An iPhone can show another order.")
        #expect(RankText.searchServiceNote(for: [.ipad]) == "From Apple's search service. An iPad can show another order.")
        #expect(RankText.searchServiceNote(for: [.iphone, .mac]) == "From Apple's search service. The App Store can show another order.")
    }

    private func makeChart(_ rows: [KeywordWorkspaceRow]) -> KeywordRankingChart {
        KeywordRankingChart(
            series: rows.enumerated().map { KeywordRankingChartSeries($1, place: $0) },
            now: ChartCalendar.now, calendar: ChartCalendar.gmt
        )
    }
}
