import Foundation

/// The last rank of a line, written next to its end.
struct LineEndLabel: Equatable {
    static let height: CGFloat = 13

    /// The index of the line.
    let line: Int
    let text: String
    let width: CGFloat
    /// Where the line ends.
    let end: CGPoint
    /// The middle of the left edge of the text.
    private(set) var origin: CGPoint

    /// - Parameter offset: From the end of the line to the text.
    init(line: Int, text: String, width: CGFloat, end: CGPoint, offset: CGSize) {
        self.line = line
        self.text = text
        self.width = width
        self.end = end
        origin = CGPoint(x: end.x + offset.width, y: end.y + offset.height)
    }

    var frame: CGRect {
        CGRect(x: origin.x, y: origin.y - Self.height / 2, width: width, height: Self.height)
    }

    /// Moves labels that would cover each other apart, each one as little as possible.
    /// - Parameter range: Where the middle of a label may be.
    static func spreading(_ labels: [LineEndLabel], within range: ClosedRange<CGFloat>) -> [LineEndLabel] {
        var result: [LineEndLabel] = []
        // Lines can end on different days. Labels next to each other can't collide.
        var neighbours: [LineEndLabel] = []
        for label in labels.sorted(by: { ($0.origin.x, $0.line) < ($1.origin.x, $1.line) }) {
            if let edge = neighbours.map(\.frame.maxX).max(), edge < label.origin.x {
                result += stacking(neighbours, within: range)
                neighbours = []
            }
            neighbours.append(label)
        }
        return result + stacking(neighbours, within: range)
    }

    /// Labels that touch become a stack in the middle of the heights they want.
    private static func stacking(_ labels: [LineEndLabel], within range: ClosedRange<CGFloat>) -> [LineEndLabel] {
        /// The height of the first label.
        func top(of stack: [LineEndLabel]) -> CGFloat {
            let wishes = stack.enumerated().map { index, label in label.origin.y - CGFloat(index) * height }
            let top = wishes.reduce(0, +) / CGFloat(stack.count)
            return max(min(top, range.upperBound - CGFloat(stack.count - 1) * height), range.lowerBound)
        }

        var stacks: [[LineEndLabel]] = []
        for label in labels.sorted(by: { ($0.origin.y, $0.line) < ($1.origin.y, $1.line) }) {
            var stack = [label]
            while let above = stacks.last, top(of: above) + CGFloat(above.count) * height > top(of: stack) {
                stack = stacks.removeLast() + stack
            }
            stacks.append(stack)
        }
        return stacks.flatMap { stack in
            let top = top(of: stack)
            return stack.enumerated().map { index, label in
                var label = label
                label.origin.y = top + CGFloat(index) * height
                return label
            }
        }
    }
}
