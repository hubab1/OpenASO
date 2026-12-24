import Foundation
import Testing
@testable import OpenASO

struct NumberFieldTests {
    private let input = NumberInput(bounds: 1...200, start: 1)

    @Test
    func onlyDigitsAreTakenAndNeverMoreThanTheHighestNumber() {
        #expect(input.text(for: "1a2") == "12")
        #expect(input.text(for: "-5") == "5")
        #expect(input.text(for: "250") == "200")
        #expect(input.text(for: "99999999999999999999999") == "200")
        #expect(input.text(for: "x") == "")
        // Somebody may still type a 5 behind this zero.
        #expect(input.text(for: "0") == "0")
    }

    @Test
    func anEmptyFieldHasNoNumber() {
        #expect(input.number(in: "") == nil)
        #expect(input.number(in: "05") == 5)
        #expect(input.number(in: "0") == 1)
        #expect(input.number(in: "200") == 200)
    }

    @Test
    func arrowKeysBeginAtTheEndOfTheField() {
        #expect(input.number(after: nil, step: 1) == 1)
        #expect(NumberInput(bounds: 1...200, start: 200).number(after: nil, step: -1) == 200)
        #expect(input.number(after: 10, step: 1) == 11)
        #expect(input.number(after: 195, step: 10) == 200)
        #expect(input.number(after: 4, step: -10) == 1)
    }
}

struct FlowLayoutTests {
    private func frames(_ widths: [CGFloat], heights: [CGFloat] = [], width: CGFloat) -> [CGRect] {
        let sizes = widths.enumerated().map { index, width in
            CGSize(width: width, height: heights.indices.contains(index) ? heights[index] : 20)
        }
        return FlowLayout.frames(of: sizes, width: width, spacing: 10, lineSpacing: 5)
    }

    @Test
    func aNewLineStartsWhenThereIsNoMoreRoom() {
        let frames = frames([40, 40, 40, 90], width: 100)
        #expect(frames.map(\.minX) == [0, 50, 0, 0])
        #expect(frames.map(\.minY) == [0, 0, 25, 50])
        // Exactly full is not too much.
        #expect(self.frames([45, 45], width: 100).map(\.minY) == [0, 0])
    }

    @Test
    func aViewThatIsTooWideGetsItsOwnLine() {
        #expect(frames([40, 100, 40], width: 100).map(\.minY) == [0, 25, 50])
        #expect(frames([100], width: 100).map(\.minY) == [0])
    }

    @Test
    func viewsOfALineShareItsMiddle() {
        #expect(frames([10, 10, 10], heights: [14, 24, 20], width: 100).map(\.midY) == [12, 12, 12])
    }
}
