import CoreGraphics
import Testing
@testable import OpenASO

struct LineEndLabelTests {
    private let range: ClosedRange<CGFloat> = 10...150

    @Test
    func labelsWithRoomStayNextToTheirLines() {
        let labels = [label(0, y: 20), label(1, y: 60), label(2, y: 140)]
        #expect(LineEndLabel.spreading(labels, within: range) == labels)
    }

    @Test
    func labelsAtTheSameHeightBecomeAStack() {
        let labels = LineEndLabel.spreading([label(0, y: 80), label(1, y: 80), label(2, y: 80)], within: range)
        #expect(labels.map(\.line) == [0, 1, 2])
        #expect(labels.map(\.origin.y) == [67, 80, 93])
    }

    @Test
    func aStackStaysInsideTheChart() {
        let top = LineEndLabel.spreading([label(0, y: 12), label(1, y: 12), label(2, y: 13)], within: range)
        #expect(top.map(\.origin.y) == [10, 23, 36])
        let bottom = LineEndLabel.spreading([label(0, y: 148), label(1, y: 150)], within: range)
        #expect(bottom.map(\.origin.y) == [137, 150])
    }

    @Test
    func aStackPushesTheNextLabelAway() {
        // The third label has room until the first two move apart.
        let labels = LineEndLabel.spreading([label(0, y: 50), label(1, y: 50), label(2, y: 64)], within: range)
        #expect(zip(labels, labels.dropFirst()).allSatisfy { abs($1.origin.y - $0.origin.y - LineEndLabel.height) < 0.01 })
        #expect(labels.map(\.line) == [0, 1, 2])
    }

    @Test
    func linesThatEndOnOtherDaysDoNotMoveEachOther() {
        let labels = [label(0, x: 100, y: 80), label(1, x: 300, y: 80), label(2, x: 300, y: 80)]
        let result = LineEndLabel.spreading(labels, within: range)
        #expect(result.first { $0.line == 0 }?.origin.y == 80)
        #expect(result.filter { $0.line > 0 }.map(\.origin.y) == [73.5, 86.5])
    }

    @Test
    func noLabelCoversAnotherOne() {
        // Any ranks, but the same ones in every run.
        var seed: UInt64 = 7
        func next(_ limit: UInt64) -> CGFloat {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1
            return CGFloat((seed >> 33) % limit)
        }
        for _ in 0..<200 {
            let labels = (0..<10).map { label($0, x: 100 + next(4) * 20, y: 10 + next(141)) }
            let result = LineEndLabel.spreading(labels, within: range)
            #expect(Set(result.map(\.line)) == Set(0..<10))
            for (index, label) in result.enumerated() {
                #expect(range.contains(label.origin.y.rounded()))
                for other in result[(index + 1)...] {
                    let overlap = label.frame.intersection(other.frame)
                    #expect(overlap.isNull || overlap.width < 0.01 || overlap.height < 0.01)
                }
            }
        }
    }

    private func label(_ line: Int, x: CGFloat = 100, y: CGFloat) -> LineEndLabel {
        LineEndLabel(line: line, text: "#\(line)", width: 20, end: CGPoint(x: x - 11, y: y), offset: CGSize(width: 11, height: 0))
    }
}
