import CoreGraphics
import Testing
@testable import OpenASO

struct RankTrendLineTests {
    @Test
    func onePlaceIsATenthOfTheHeight() {
        #expect(heights([2, 3, 2]) == [[0.1, 0.2, 0.1]])
        #expect(heights([50, 51]) == [[0.45, 0.55]])
    }

    @Test
    func aLongWayUsesTheWholeHeight() {
        #expect(heights([5, 25, 45]) == [[0, 0.5, 1]])
    }

    @Test
    func theBestRankIsNeverAboveTheTop() {
        #expect(heights([1, 4]) == [[0, 0.3]])
    }

    @Test
    func ranksThatStayTheSameAreALineInTheMiddle() {
        let line = RankTrendLine(checks([1, 1, nil, 1]))
        #expect(line.isFlat)
        #expect(line.parts.map { $0.map(\.y) } == [[0.5, 0.5], [0.5]])
    }

    @Test
    func aCheckWithoutTheAppBreaksTheLine() {
        let line = RankTrendLine(checks([nil, 4, 5, nil, 6]))
        #expect(line.parts.map { $0.map(\.x) } == [[0.25, 0.5], [1]])
        #expect(!line.isFlat)
    }

    @Test
    func ranksFromDifferentSourcesAreNotConnected() {
        #expect(RankTrendLine(service([18, 18]) + checks([11, 10])).parts.map(\.count) == [2, 2])
        // The page's first apps can push the others down.
        #expect(RankTrendLine(service([18, 18]) + checks([19, 20])).parts.map(\.count) == [2, 2])
        // The app left the first apps of the page, that is a real move.
        #expect(RankTrendLine(checks([10, 11, 14, 14])).parts.map(\.count) == [4])
    }

    @Test
    func moreThanThirtyChecksAreAveraged() {
        #expect(RankTrendLine(checks(Array(1 ... 30))).parts.map(\.count) == [30])

        let line = RankTrendLine(checks((1 ... 60).map { $0.isMultiple(of: 2) ? 20 : 10 }))
        #expect(line.parts.map(\.count) == [30])
        #expect(Set(line.parts.joined().map(\.y)).count == 1)
        #expect(RankTrendLine(checks(Array(1 ... 9_999))).parts.map(\.count) == [30])
    }

    @Test
    func anAverageShowsOnlyALongTimeWithoutTheApp() {
        let nowAndThen = RankTrendLine(checks((0 ..< 90).map { $0.isMultiple(of: 4) ? nil : 190 }))
        #expect(nowAndThen.parts.map(\.count) == [30])

        let forAWhile = RankTrendLine(checks((0 ..< 90).map { (45 ..< 54).contains($0) ? nil : 190 }))
        #expect(forAWhile.parts.map(\.count) == [15, 12])
    }

    @Test
    func anAverageNeverMixesTwoSources() {
        let line = RankTrendLine(service(Array(repeating: 21, count: 32)) + checks(Array(repeating: 11, count: 28)))
        #expect(line.parts.map(\.count) == [16, 14])
        #expect(Set(line.parts.joined().map(\.y)) == [0, 1])

        // The other source begins in the middle of a group.
        let shifted = RankTrendLine(service(Array(repeating: 21, count: 31)) + checks(Array(repeating: 11, count: 29)))
        #expect(shifted.parts.map(\.count) == [15, 15])
        #expect(Set(shifted.parts.joined().map(\.y)) == [0, 1])
    }

    @Test
    func thereIsNoLineBeforeTheSecondCheck() {
        for ranks in [[], [3], [nil, nil]] {
            let line = RankTrendLine(checks(ranks))
            #expect(line.parts.isEmpty)
            #expect(line.text.isEmpty)
        }
    }

    @Test
    func theTextNamesTheBestAndTheWorstRank() {
        #expect(RankTrendLine(checks([7, 4, 9])).text == "between #4 and #9")
        #expect(RankTrendLine(checks([7, nil, 4])).text == "between #4 and #7, not ranked in some checks")
        #expect(RankTrendLine(checks([1, 1])).text == "always #1")
        #expect(RankTrendLine(checks([1, nil])).text == "#1, not ranked in some checks")
    }

    private func checks(_ ranks: [Int?]) -> [CheckedRank] {
        ranks.map { CheckedRank(rank: $0, source: .appStoreWebFirst(11)) }
    }

    private func service(_ ranks: [Int?]) -> [CheckedRank] {
        ranks.map { CheckedRank(rank: $0, source: .iTunesFallback) }
    }

    private func heights(_ ranks: [Int?]) -> [[CGFloat]] {
        RankTrendLine(checks(ranks)).parts.map { $0.map(\.y) }
    }
}
