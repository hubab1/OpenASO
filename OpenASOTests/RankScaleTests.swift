import CoreGraphics
import Testing
@testable import OpenASO

struct RankScaleTests {
    // MARK: - Logarithmic

    @Test(arguments: [
        (1...3, [1, 2, 3]),
        (3...102, [3, 5, 10, 15, 25, 50, 100, 150]),
        (4...47, [3, 5, 10, 15, 25, 50]),
        (180...200, [150, 200]),
        (2...480, [2, 3, 5, 10, 15, 25, 50, 100, 150, 200, 500])
    ])
    func theScaleEndsAtTheNearestLabels(range: ClosedRange<Int>, expected: [Int]) {
        #expect(RankScale.logarithmic(for: range).ranks == expected)
    }

    @Test
    func aSingleRankStillHasAHeight() {
        #expect(RankScale.logarithmic(for: 1...1).ranks == [1, 2])
        #expect(RankScale.logarithmic(for: 7...7).ranks == [5, 10])
        #expect(RankScale.logarithmic(for: 200...200).ranks == [150, 200])
    }

    @Test
    func aClimbCountsMoreNearTheTop() {
        let scale = RankScale.logarithmic(for: 1...100)
        #expect(scale.share(of: 1) == 0)
        #expect(scale.share(of: 100) == 1)
        #expect(scale.share(of: 8) - scale.share(of: 3) > 3 * (scale.share(of: 90) - scale.share(of: 80)))
    }

    // MARK: - Even

    @Test(arguments: [
        (16...21, [16, 18, 20, 22]),
        (22...32, [20, 25, 30, 35]),
        (1...3, [1, 2, 3, 4, 5]),
        (1...8, [1, 3, 5, 7, 9]),
        (4...7, [4, 5, 6, 7, 8]),
        (40...160, [1, 50, 100, 150, 200])
    ])
    func theHistoryHasEvenSteps(range: ClosedRange<Int>, expected: [Int]) {
        #expect(RankScale.even(for: range).ranks == expected)
    }

    @Test
    func everyRankFitsIntoItsScale() {
        for best in [1, 2, 3, 4, 9, 17, 24, 50, 101, 199] {
            for distance in [0, 1, 2, 5, 9, 14, 30, 77, 150, 199] {
                let range = best...(best + distance)
                for scale in [RankScale.logarithmic(for: range), .even(for: range)] {
                    #expect((2...12).contains(scale.ranks.count), "\(range)")
                    #expect(scale.ranks == scale.ranks.sorted(), "\(range)")
                    #expect(scale.share(of: range.lowerBound) >= 0, "\(range)")
                    #expect(scale.share(of: range.upperBound) <= 1, "\(range)")
                }
                #expect(RankScale.even(for: range).ranks.count <= 5, "\(range)")
            }
        }
    }

    // MARK: - Layout

    @Test(arguments: [40.0, 90, 150, 300])
    func labelsThatWouldTouchAreLeftOut(height: Double) {
        let layout = RankScale.logarithmic(for: 1...200).layout(between: 10...(10 + height))
        let labels = layout.labels.sorted { $0.y < $1.y }
        #expect(labels.first == .init(rank: 1, y: 10))
        #expect(labels.last == .init(rank: 200, y: 10 + height))
        #expect(zip(labels, labels.dropFirst()).allSatisfy { $1.y - $0.y >= 11 })
        #expect(labels.allSatisfy { $0.y == layout.y(of: $0.rank) })
        #expect(height < 300 || labels.count == 11)
    }
}
