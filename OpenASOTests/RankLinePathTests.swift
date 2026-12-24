import CoreGraphics
import SwiftUI
import Testing
@testable import OpenASO

struct RankLinePathTests {
    @Test
    func aCheckWithoutTheAppIsNoPartOfTheLine() {
        let path = makePath([1, 2, nil, nil, 3, 4])
        #expect(segments(path.solid) == [[0, 1], [4, 5]])
        #expect(segments(path.connectors) == [[1, 2], [3, 4]])
        #expect(segments(path.unranked) == [[2, 3]])
        #expect(path.dotted.isEmpty)
        #expect(path.rankedDots.map(\.x) == [0, 1, 4, 5])
        #expect(path.unrankedDots.map(\.x) == [2, 3])
        #expect(path.loneDots.isEmpty)
    }

    @Test
    func anUncertainStepIsDotted() {
        let path = makePath([1, 2, 3, nil], uncertain: [2, 3])
        #expect(segments(path.solid) == [[0, 1]])
        #expect(segments(path.dotted) == [[1, 2]])
        // The way to a check without the app is thin anyway.
        #expect(segments(path.connectors) == [[2, 3]])
    }

    @Test
    func aRankWithoutNeighboursNeedsADot() {
        #expect(makePath([4]).loneDots.map(\.x) == [0])
        #expect(makePath([4, nil, 5, nil, 6, 7]).loneDots.map(\.x) == [0, 2])
    }

    @Test
    func aStepKnowsItsHeightsBehindALabel() {
        let step = RankLineStep(start: CGPoint(x: 100, y: 20), end: CGPoint(x: 200, y: 120))
        #expect(step.heights(from: 120, to: 150) == 40...70)
        #expect(step.heights(from: 0, to: 110) == 20...30)
        #expect(step.heights(from: 190, to: 400) == 110...120)
        #expect(step.heights(from: 201, to: 400) == nil)
        let rising = RankLineStep(start: CGPoint(x: 0, y: 50), end: CGPoint(x: 10, y: 0))
        #expect(rising.heights(from: -5, to: 20) == 0...50)
        let sameDay = RankLineStep(start: CGPoint(x: 5, y: 80), end: CGPoint(x: 5, y: 30))
        #expect(sameDay.heights(from: 0, to: 10) == 30...80)
    }

    @Test
    func nothingIsDrawnWithoutChecks() {
        let path = makePath([])
        #expect(path.solid.isEmpty && path.dotted.isEmpty && path.connectors.isEmpty && path.unranked.isEmpty)
        #expect(path.rankedDots.isEmpty && path.unrankedDots.isEmpty && path.loneDots.isEmpty)
    }

    /// The x of each check is its index.
    private func makePath(_ ranks: [Int?], uncertain: Set<Int> = []) -> RankLinePath {
        RankLinePath(ranks.enumerated().map { index, rank in
            RankLinePath.Check(
                position: CGPoint(x: index, y: rank ?? 200), isRanked: rank != nil, isUncertain: uncertain.contains(index)
            )
        })
    }

    /// The x of the points of each connected line.
    private func segments(_ path: Path) -> [[CGFloat]] {
        var segments: [[CGFloat]] = []
        path.forEach { element in
            switch element {
            case .move(let point): segments.append([point.x])
            case .line(let point): segments[segments.count - 1].append(point.x)
            default: break
            }
        }
        return segments
    }
}
