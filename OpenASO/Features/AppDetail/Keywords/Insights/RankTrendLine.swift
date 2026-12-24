import CoreGraphics

/// The small line that shows how the rank of a keyword moved. Its points go
/// from 0 at the left and top to 1 at the right and bottom.
///
/// The line covers at least ten places, so one place up or down stays small.
struct RankTrendLine: Equatable, Sendable {
    private static let fewestPlaces = 10.0
    private static let mostPoints = 30

    /// A new part begins after a point without the app, and where two ranks
    /// can't be compared because they come from different sources.
    let parts: [[CGPoint]]

    /// All ranks are the same. The line is in the middle then.
    let isFlat: Bool

    /// The ranks in words for VoiceOver, empty when there is no line.
    let text: String

    /// Takes the checks in the order of their dates.
    init(_ checks: [CheckedRank]) {
        let ranks = checks.compactMap(\.rank)
        guard checks.count > 1, let best = ranks.min(), let worst = ranks.max() else {
            (parts, isFlat, text) = ([], true, "")
            return
        }
        let isFlat = best == worst
        self.isFlat = isFlat
        text = Self.text(best: best, worst: worst, isAlwaysRanked: ranks.count == checks.count)

        let averages = Self.averages(of: checks)
        let heights = averages.joined().map(\.y)
        let (first, last) = (heights.min() ?? 1, heights.max() ?? 1)
        let places = max(last - first, Self.fewestPlaces)
        // Nothing is above #1, so good ranks are near the top.
        let top = max((first + last - places) / 2, 1)
        parts = averages.map { part in
            part.map { CGPoint(x: $0.x, y: isFlat ? 0.5 : ($0.y - top) / places) }
        }
    }

    private static func text(best: Int, worst: Int, isAlwaysRanked: Bool) -> String {
        switch (best == worst, isAlwaysRanked) {
        case (true, true): "always #\(best)"
        case (true, false): "#\(best), not ranked in some checks"
        case (false, true): "between #\(best) and #\(worst)"
        case (false, false): "between #\(best) and #\(worst), not ranked in some checks"
        }
    }

    /// Points with the rank as `y`. When there are more than 30 checks, each
    /// point is the average of some that follow each other.
    private static func averages(of checks: [CheckedRank]) -> [[CGPoint]] {
        let count = min(checks.count, mostPoints)
        var parts: [[CGPoint]] = []
        var previous: CheckedRank?
        for index in 0 ..< count {
            let group = checks[index * checks.count / count ..< (index + 1) * checks.count / count]
            let last = group.last { $0.rank != nil }
            defer { previous = last }
            guard let last else { continue }

            let ranks = group.filter { RankChange.between($0, last) != nil }.compactMap(\.rank)
            let point = CGPoint(
                x: Double(group.startIndex + group.endIndex - 1) / 2 / Double(checks.count - 1),
                y: Double(ranks.reduce(0, +)) / Double(ranks.count)
            )
            if let previous, RankChange.between(previous, last) != nil {
                parts[parts.count - 1].append(point)
            } else {
                parts.append([point])
            }
        }
        return parts
    }
}
