import CoreGraphics
import Foundation
import Testing
@testable import OpenASO

@MainActor
struct KeywordRankingChartGeometryTests {
    private let size = CGSize(width: 800, height: 180)

    @Test
    func theLastRanksStandBehindTheLines() {
        let geometry = makeGeometry([[5, 4, 3], [40, 41, 47]])
        let lastColumn = geometry.timeline.columns.max() ?? 0
        let labels = geometry.endLabels(highlighting: nil)
        #expect(labels.map(\.text) == ["#3", "#47"])
        #expect(labels.allSatisfy { $0.frame.minX > lastColumn && $0.frame.maxX < geometry.plot.maxX })
        #expect(labels.map(\.origin.y) == labels.map(\.end.y))
        #expect(geometry.band == nil)
    }

    @Test
    func aLineEndsAtTheLastCheckThatFoundTheApp() throws {
        let geometry = makeGeometry([[24, 23, 22, nil, nil]])
        let label = try #require(geometry.endLabels(highlighting: nil).first)
        #expect(label.text == "#22")
        #expect(label.end.x == geometry.timeline.columns[2])
        #expect(label.origin.y < label.end.y)

        let band = try #require(geometry.band)
        #expect(band.maxY == geometry.plot.maxY)
        #expect(band.minY > label.end.y)
        let lost = geometry.position(
            of: .init(column: 4, rank: nil, isFromSearchService: false, isComparable: false), ofLine: 0
        )
        #expect(band.contains(lost))
    }

    @Test
    func theLabelOfALineThatStopsEarlyCoversNoOtherLine() throws {
        let lost: [Int?] = Array(repeating: 24, count: 45) + Array(repeating: nil, count: 45)
        let alone = try #require(makeGeometry([lost]).endLabels(highlighting: nil).first)
        #expect(alone.origin == CGPoint(x: alone.end.x + 7, y: alone.end.y - 8))

        // Another line passes just above the end.
        let geometry = makeGeometry([lost, Array(repeating: 23, count: 90)])
        let label = try #require(geometry.endLabels(highlighting: nil).first { $0.line == 0 })
        #expect(label.origin == CGPoint(x: label.end.x + 7, y: label.end.y + 8))
    }

    @Test
    func eachLostKeywordHasItsOwnHeightInTheBand() throws {
        let geometry = makeGeometry(Array(repeating: [5, nil], count: 5))
        let band = try #require(geometry.band)
        let heights = (0..<5).map { line in
            geometry.position(of: .init(column: 1, rank: nil, isFromSearchService: false, isComparable: true), ofLine: line).y
        }
        #expect(zip(heights, heights.dropFirst()).allSatisfy { $1 - $0 > 5 })
        #expect(heights.allSatisfy { band.minY < $0 && $0 < band.maxY })
        #expect(band.height < geometry.plot.height / 2)
    }

    @Test
    func onlyTheHighlightedLineHasALabelWhenThereAreMany() {
        let geometry = makeGeometry((1...20).map { [$0, $0 + 1] })
        #expect(geometry.endLabels(highlighting: nil).isEmpty)
        #expect(geometry.endLabels(highlighting: 7).map(\.text) == ["#9"])
        #expect(makeGeometry((1...10).map { [$0, $0 + 1] }).endLabels(highlighting: nil).count == 10)
    }

    @Test(arguments: [200.0, 340, 500])
    func theCardStandsBesideThePointer(width: Double) {
        let geometry = makeGeometry([Array(1...9)])
        for (column, x) in geometry.timeline.columns.enumerated() {
            let left = geometry.left(ofCard: width, at: column, legendWidth: 260)
            // The chart is between the legend and the right edge of the page.
            #expect(left >= -260 && left + width <= size.width)
            #expect(left > x || left + width < x)
        }
    }

    @Test
    func aCardThatIsTooWideStaysInsideThePage() {
        let geometry = makeGeometry([Array(1...9)])
        #expect(geometry.left(ofCard: 1_000, at: 4, legendWidth: 260) == -260)
    }

    @Test
    func aTinyChartHasNoNegativeSizes() {
        for size in [CGSize.zero, CGSize(width: 40, height: 10)] {
            let geometry = makeGeometry([[5, nil], [80, 90]], size: size)
            #expect(geometry.plot.width > 0 && geometry.plot.height > 0)
            #expect(geometry.timeline.columns.count == 2)
        }
    }

    private func makeGeometry(_ ranks: [[Int?]], size: CGSize? = nil) -> KeywordRankingChartGeometry {
        let series = ranks.enumerated().map { index, ranks in
            KeywordRankingChartSeries(makeKeywordRow("keyword \(index)", checks: ChartCheck.daily(ranks)), place: index)
        }
        let chart = KeywordRankingChart(series: series, now: ChartCalendar.now, calendar: ChartCalendar.gmt)
        return KeywordRankingChartGeometry(chart, size: size ?? self.size)
    }
}
