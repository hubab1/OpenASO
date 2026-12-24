import SwiftUI

/// The strokes and dots of a line through the checks of one keyword.
struct RankLinePath {
    struct Check {
        let position: CGPoint
        let isRanked: Bool
        /// Nobody can tell how the app got here from the check before.
        let isUncertain: Bool
    }

    /// Between two checks that found the app.
    private(set) var solid = Path()
    private(set) var dotted = Path()
    /// Down to the checks that didn't find the app, and up again.
    private(set) var connectors = Path()
    /// Between two checks that didn't find the app, for charts without room for dots.
    private(set) var unranked = Path()

    let rankedDots: [CGPoint]
    let unrankedDots: [CGPoint]
    /// Ranks without a line to another one. They need a dot in every chart.
    let loneDots: [CGPoint]

    init(_ checks: [Check]) {
        rankedDots = checks.filter(\.isRanked).map(\.position)
        unrankedDots = checks.filter { !$0.isRanked }.map(\.position)
        loneDots = checks.indices.filter { index in
            checks[index].isRanked
                && (index == 0 || !checks[index - 1].isRanked)
                && (index == checks.count - 1 || !checks[index + 1].isRanked)
        }.map { checks[$0].position }

        // Adding the points of a line all at once is a lot faster than one by one.
        var lines: [(path: WritableKeyPath<Self, Path>, points: [CGPoint])] = []
        for (previous, check) in zip(checks, checks.dropFirst()) {
            let path = Self.path(from: previous, to: check)
            if lines.last?.path == path {
                lines[lines.count - 1].points.append(check.position)
            } else {
                lines.append((path, [previous.position, check.position]))
            }
        }
        for line in lines { self[keyPath: line.path].addLines(line.points) }
    }

    private static func path(from previous: Check, to check: Check) -> WritableKeyPath<Self, Path> {
        switch (previous.isRanked, check.isRanked) {
        case (true, true): check.isUncertain ? \.dotted : \.solid
        case (false, false): \.unranked
        default: \.connectors
        }
    }

    /// Round dots along a line.
    static func dottedStyle(lineWidth: CGFloat) -> StrokeStyle {
        StrokeStyle(lineWidth: lineWidth, lineCap: .round, dash: [0.1, lineWidth * 2.4])
    }
}

/// The way of a line from one check to the next one, for labels that must not cover it.
struct RankLineStep {
    let start: CGPoint
    let end: CGPoint

    /// The heights of the line between two x. Nil when it doesn't get there.
    func heights(from left: CGFloat, to right: CGFloat) -> ClosedRange<CGFloat>? {
        let left = max(left, start.x), right = min(right, end.x)
        guard left <= right else { return nil }
        // Two checks on one day are above each other.
        guard start.x < end.x else { return min(start.y, end.y)...max(start.y, end.y) }
        func height(at x: CGFloat) -> CGFloat {
            start.y + (end.y - start.y) * (x - start.x) / (end.x - start.x)
        }
        return min(height(at: left), height(at: right))...max(height(at: left), height(at: right))
    }
}
