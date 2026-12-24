import CoreGraphics

/// Where everything in the ranking chart lies. The lines and the pointer share it.
struct KeywordRankingChartGeometry: Equatable {
    private static let datesHeight: CGFloat = 20

    let size: CGSize
    /// The tinted area with the lines. The ranks are to the right of it, the dates below.
    let plot: CGRect
    /// The place of the checks that didn't find the app, at the bottom of `plot`.
    let band: CGRect?
    let timeline: HistoryTimeline.Layout
    /// Nil when no check found the app.
    let ranks: RankScale.Layout?

    /// The height of each line in the band, so that no dot hides the one of another line.
    private let bandRows: [Int: CGFloat]
    /// One label for each line that has a rank, where they want to be.
    private var endLabels: [LineEndLabel] = []

    init(_ chart: KeywordRankingChart, size: CGSize) {
        let linesInBand = chart.lines.indices.filter { index in chart.lines[index].points.contains { $0.rank == nil } }
        let axisLabels = (chart.scale?.ranks ?? []).map(RankText.short) + (linesInBand.isEmpty ? [] : [RankText.notRanked])
        let axisWidth = axisLabels.map { HistoryChartAxes.width(of: $0) }.max() ?? 0
        let plot = CGRect(
            x: 0, y: 0, width: max(size.width - axisWidth - 8, 1), height: max(size.height - Self.datesHeight, 1)
        )
        let bandHeight = linesInBand.isEmpty ? 0 : min(CGFloat(linesInBand.count) * 7 + 9, plot.height * 0.35)

        self.size = size
        self.plot = plot
        band = linesInBand.isEmpty
            ? nil : CGRect(x: plot.minX, y: plot.maxY - bandHeight, width: plot.width, height: bandHeight)
        bandRows = Dictionary(uniqueKeysWithValues: linesInBand.enumerated().map { row, line in
            let share = (CGFloat(row) + 0.5) / CGFloat(linesInBand.count)
            return (line, plot.maxY - bandHeight + 4 + (bandHeight - 8) * share)
        })
        // Both ends leave room for one half of a label.
        let top = plot.minY + 9
        ranks = chart.scale?.layout(between: top...max(plot.maxY - bandHeight - 9, top + 1))

        // The last ranks stand behind the lines, where they cover nothing.
        let lastRanks = chart.lines.compactMap { $0.points.last?.rank }
        let labelRoom = lastRanks.map { Self.width(ofEndLabel: $0) + 16 }.max() ?? 9
        let left = plot.minX + 7
        timeline = chart.timeline.layout(between: left...max(plot.maxX - labelRoom, left + 1))
        endLabels = chart.lines.indices.compactMap { endLabel(ofLine: $0, in: chart) }
    }

    func position(of point: KeywordRankingChart.Point, ofLine line: Int) -> CGPoint {
        let y = if let rank = point.rank { ranks?.y(of: rank) } else { bandRows[line] }
        return CGPoint(x: timeline.columns[point.column], y: y ?? plot.midY)
    }

    /// Where a card about a column begins. It is to the right of the column
    /// while there is room, otherwise to the left, where it can cover the legend.
    func left(ofCard width: CGFloat, at column: Int, legendWidth: CGFloat) -> CGFloat {
        let x = timeline.columns[column]
        return x + 12 + width <= size.width ? x + 12 : max(x - 12 - width, -legendWidth)
    }

    /// The labels at the ends of the lines, moved apart so that none covers
    /// another one. When there are too many lines for one label each, only the
    /// highlighted one has a label.
    func endLabels(highlighting line: Int?) -> [LineEndLabel] {
        guard CGFloat(endLabels.count) * LineEndLabel.height <= plot.height else {
            return endLabels.filter { $0.line == line }
        }
        return LineEndLabel.spreading(endLabels, within: (plot.minY + 9)...max(plot.maxY - 9, plot.minY + 9))
    }

    private func endLabel(ofLine index: Int, in chart: KeywordRankingChart) -> LineEndLabel? {
        let points = chart.lines[index].points
        guard let end = points.last(where: { $0.rank != nil }), let rank = end.rank else { return nil }
        let width = Self.width(ofEndLabel: rank)
        let position = position(of: end, ofLine: index)

        var offsets = [7, -7 - width].flatMap { [CGSize(width: $0, height: -8), CGSize(width: $0, height: 8)] }
        if points.last?.rank != nil { offsets.insert(CGSize(width: 11, height: 0), at: 0) }
        let labels = offsets.map { offset in
            LineEndLabel(line: index, text: RankText.short(rank), width: width, end: position, offset: offset)
        }
        // A line that stops early ends between the others. Its label goes where it covers the fewest of them.
        var best: (label: LineEndLabel, covered: Int)?
        for label in labels where best?.covered != 0 {
            let covered = chart.lines.indices.count { isLine($0, of: chart, behind: label.frame) }
            if covered < best?.covered ?? .max { best = (label, covered) }
        }
        return best?.label
    }

    private func isLine(_ index: Int, of chart: KeywordRankingChart, behind frame: CGRect) -> Bool {
        let points = chart.lines[index].points
        // Begins at the last check before the label, because a line can have hundreds of them.
        var next = 0, end = points.count
        while next < end {
            let middle = (next + end) / 2
            if timeline.columns[points[middle].column] < frame.minX { next = middle + 1 } else { end = middle }
        }
        for (start, end) in zip(points.dropFirst(max(next - 1, 0)), points.dropFirst(max(next, 1))) {
            guard timeline.columns[start.column] <= frame.maxX else { return false }
            let step = RankLineStep(start: position(of: start, ofLine: index), end: position(of: end, ofLine: index))
            if step.heights(from: frame.minX, to: frame.maxX)?.overlaps(frame.minY...frame.maxY) == true { return true }
        }
        return false
    }

    private static func width(ofEndLabel rank: Int) -> CGFloat {
        HistoryChartAxes.width(of: RankText.short(rank), weight: .semibold)
    }
}
