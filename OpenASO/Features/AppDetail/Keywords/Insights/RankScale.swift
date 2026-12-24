import Foundation

/// The ranks at the side of a chart. The best one is at the top.
struct RankScale: Equatable {
    /// Best rank first.
    let ranks: [Int]
    private let isLogarithmic: Bool

    /// Gives good ranks more room, because a climb from 8 to 3 is worth more
    /// than one from 90 to 80. Ends at the nearest round ranks.
    static func logarithmic(for range: ClosedRange<Int>) -> RankScale {
        var ranks = [1, 2, 3, 5, 10, 15, 25, 50, 100, 150, 200]
        if range.upperBound > 200 { ranks.append((range.upperBound + 49) / 50 * 50) }
        var best = ranks.lastIndex { $0 <= range.lowerBound } ?? 0
        var worst = ranks.firstIndex { $0 >= range.upperBound } ?? ranks.count - 1
        if best == worst {
            // One rank alone gives no height.
            if worst + 1 < ranks.count { worst += 1 } else { best -= 1 }
        }
        return RankScale(ranks: Array(ranks[best...worst]), isLogarithmic: true)
    }

    /// Even steps for the history of one keyword. The scale is at least four
    /// places high, so that a small move looks small.
    static func even(for range: ClosedRange<Int>) -> RankScale {
        let missing = max(0, 4 - (range.upperBound - range.lowerBound))
        let best = max(1, range.lowerBound - missing / 2)
        let worst = max(range.upperBound, best + 4)

        for step in [1, 2, 5, 10, 20, 50, 100] {
            // There is no rank 0. Steps of two use the odd ranks then, all others start with rank 1.
            let first = best / step * step
            let start = first == 0 && step == 2 ? 1 : first
            let ranks = stride(from: start, to: worst + step, by: step).map { max($0, 1) }
            if ranks.count <= 5 { return RankScale(ranks: ranks, isLogarithmic: false) }
        }
        return RankScale(ranks: [best, worst], isLogarithmic: false)
    }

    /// 0 at the top of the scale, 1 at the bottom.
    func share(of rank: Int) -> Double {
        let best = Double(ranks[0]), worst = Double(ranks[ranks.count - 1])
        let rank = Double(max(rank, 1))
        return isLogarithmic ? log(rank / best) / log(worst / best) : (rank - best) / (worst - best)
    }
}

extension RankScale {
    /// The scale between the edges of a chart.
    struct Layout: Equatable {
        struct Label: Equatable {
            let rank: Int
            let y: CGFloat
        }

        let labels: [Label]
        private let scale: RankScale
        private let edges: ClosedRange<CGFloat>

        fileprivate init(_ scale: RankScale, edges: ClosedRange<CGFloat>) {
            self.scale = scale
            self.edges = edges
            // A label that would touch another one is left out. Both ends stay, then come the roundest ranks.
            var labels: [Label] = []
            let ends = [scale.ranks[0], scale.ranks[scale.ranks.count - 1]]
            let others = [1, 10, 100, 5, 50, 2, 25] + scale.ranks
            for rank in ends + others where scale.ranks.contains(rank) {
                let y = Self.y(of: rank, on: scale, between: edges)
                if labels.allSatisfy({ abs($0.y - y) >= 11 }) { labels.append(Label(rank: rank, y: y)) }
            }
            self.labels = labels
        }

        func y(of rank: Int) -> CGFloat {
            Self.y(of: rank, on: scale, between: edges)
        }

        private static func y(of rank: Int, on scale: RankScale, between edges: ClosedRange<CGFloat>) -> CGFloat {
            edges.lowerBound + (edges.upperBound - edges.lowerBound) * scale.share(of: rank)
        }
    }

    func layout(between edges: ClosedRange<CGFloat>) -> Layout {
        Layout(self, edges: edges)
    }
}
