import SwiftUI

/// One keyword's ranks, oldest first.
struct KeywordRankingChartSeries: Identifiable, Equatable {
    struct Point: Equatable {
        let date: Date
        let rank: Int
    }

    let id: String
    let keyword: String
    let contextLabel: String?
    let platform: AppPlatform
    let points: [Point]

    init(
        id: String? = nil,
        keyword: String,
        contextLabel: String? = nil,
        platform: AppPlatform = .iphone,
        points: [Point]
    ) {
        self.id = id ?? keyword
        self.keyword = keyword
        self.contextLabel = contextLabel
        self.platform = platform
        self.points = points
    }
}

/// Everything the ranking chart shows, worked out once for a set of keywords.
/// The chart draws itself, because Swift Charts needs 30 to 120 ms to replace
/// ten lines and the chart changes with every search, filter and app.
struct KeywordRankingChart: Equatable {
    struct Line: Identifiable, Equatable {
        let id: ExactText
        let keyword: String
        let contextLabel: String?
        /// Nil when all lines belong to the same platform.
        let platform: AppPlatform?
        /// One rank for each day with data, and one for today.
        let points: [KeywordRankingChartSeries.Point]
    }

    static let empty = KeywordRankingChart(series: [])

    let lines: [Line]
    let dates: ClosedRange<Date>
    let ranks: ClosedRange<Int>
    let dateTicks: [HistoryChartDateTick]
    let rankTicks: [Int]

    init(series: [KeywordRankingChartSeries], now: Date = .now, calendar: Calendar = .current) {
        let series = series.filter { $0.points.contains { $0.rank > 0 } }
        let dates = series.flatMap { [$0.points.first, $0.points.last].compactMap { $0?.date } }
        let today = calendar.startOfDay(for: max(dates.max() ?? now, now))
        let days = Self.days(from: dates.min() ?? now, through: today, calendar: calendar)
        let showsPlatform = Set(series.map(\.platform)).count > 1

        let lines = series.map { keyword in
            Line(
                id: ExactText(keyword.id),
                keyword: keyword.keyword,
                contextLabel: keyword.contextLabel,
                platform: showsPlatform ? keyword.platform : nil,
                points: Self.dailyPoints(keyword.points, days: days)
            )
        }
        let firstDay = lines.compactMap(\.points.first?.date).min() ?? today
        let lastDay = firstDay < today ? today : calendar.date(byAdding: .day, value: 1, to: firstDay) ?? today
        let allRanks = lines.lazy.flatMap(\.points).map(\.rank)
        let best = allRanks.min() ?? 1
        let worst = allRanks.max() ?? 10

        self.lines = lines
        self.dates = firstDay...lastDay
        self.ranks = max(0, best - 1)...(worst + 1)
        self.dateTicks = lines.isEmpty ? [] : Self.dateTicks(in: firstDay...lastDay, calendar: calendar)
        self.rankTicks = lines.isEmpty ? [] : Self.rankTicks(best: best, worst: worst)
    }

    private static func days(from first: Date, through today: Date, calendar: Calendar) -> [Date] {
        var days = [calendar.startOfDay(for: first)]
        while let day = days.last, day < today, let next = calendar.date(byAdding: .day, value: 1, to: day) {
            days.append(next)
        }
        return days
    }

    /// The last rank of each day. The line then stays level until today.
    private static func dailyPoints(
        _ points: [KeywordRankingChartSeries.Point], days: [Date]
    ) -> [KeywordRankingChartSeries.Point] {
        var result: [KeywordRankingChartSeries.Point] = []
        var day = 0
        for point in points where point.rank > 0 {
            while day + 1 < days.count, days[day + 1] <= point.date { day += 1 }
            if result.last?.date == days[day] { result.removeLast() }
            result.append(.init(date: days[day], rank: point.rank))
        }
        if let latest = result.last, let today = days.last, latest.date < today {
            result.append(.init(date: today, rank: latest.rank))
        }
        return result
    }

    private static func rankTicks(best: Int, worst: Int) -> [Int] {
        let step = switch worst - best {
        case ...12: 2
        case ...50: 5
        case ...120: 10
        default: 25
        }
        let first = ((max(1, best) + step - 1) / step) * step
        return Array(Set([best, worst] + Array(stride(from: first, through: worst, by: step)))).sorted()
    }

    /// Whole days, weeks, months or years, whichever gives closest to four lines.
    private static func dateTicks(in dates: ClosedRange<Date>, calendar: Calendar) -> [HistoryChartDateTick] {
        let steps: [(unit: Calendar.Component, count: Int)] = [
            (.year, 5), (.year, 2), (.year, 1), (.month, 6), (.month, 3), (.month, 2), (.month, 1),
            (.weekOfYear, 2), (.weekOfYear, 1), (.day, 2), (.day, 1)
        ]
        var unit = Calendar.Component.year
        var ticks: [Date] = []
        for step in steps {
            let finerTicks = Self.dates(every: step.count, step.unit, in: dates, calendar: calendar)
            if ticks.isEmpty || abs(finerTicks.count - 4) <= abs(ticks.count - 4) {
                (unit, ticks) = (step.unit, finerTicks)
            }
            // The next steps only give more lines.
            if finerTicks.count >= 4 { break }
        }

        let showsYear = Set(ticks.map { calendar.component(.year, from: $0) }).count > 1
        let format: Date.FormatStyle = switch unit {
        case .month: showsYear ? .dateTime.month(.abbreviated).year() : .dateTime.month(.abbreviated)
        case .year: .dateTime.year()
        default: .dateTime.day().month(.abbreviated)
        }
        return ticks.map { HistoryChartDateTick(date: $0, label: $0.formatted(format)) }
    }

    /// Counts from the beginning of the first day, week, month or year.
    private static func dates(
        every count: Int, _ unit: Calendar.Component, in dates: ClosedRange<Date>, calendar: Calendar
    ) -> [Date] {
        guard var date = calendar.dateInterval(of: unit, for: dates.lowerBound)?.start else { return [] }
        var result: [Date] = []
        while date <= dates.upperBound {
            if date >= dates.lowerBound { result.append(date) }
            guard let next = calendar.date(byAdding: unit, value: count, to: date), next > date else { break }
            date = next
        }
        return result
    }

    static func color(ofLine index: Int) -> Color {
        palette[index % palette.count]
    }

    private static let palette: [Color] = [
        .blue,
        .green,
        .orange,
        .purple,
        .pink,
        .teal,
        .red,
        .indigo,
        .mint,
        .cyan,
        Color(red: 0.58, green: 0.38, blue: 0.13),
        Color(red: 0.15, green: 0.55, blue: 0.42),
        Color(red: 0.62, green: 0.22, blue: 0.42),
        Color(red: 0.24, green: 0.42, blue: 0.78),
        Color(red: 0.74, green: 0.30, blue: 0.12),
        Color(red: 0.35, green: 0.55, blue: 0.18),
        Color(red: 0.48, green: 0.28, blue: 0.72),
        Color(red: 0.78, green: 0.48, blue: 0.08),
        Color(red: 0.12, green: 0.48, blue: 0.62),
        Color(red: 0.68, green: 0.18, blue: 0.22)
    ]
}

struct KeywordRankingChartView: View {
    let chart: KeywordRankingChart
    var chartHeight: CGFloat = 220
    var legendWidth: CGFloat = 156

    @State private var selectedLineID: ExactText?

    var body: some View {
        Group {
            if !chart.lines.isEmpty {
                // The selection can belong to a keyword the chart no longer shows.
                let focusedLineID = chart.lines.contains { $0.id == selectedLineID } ? selectedLineID : nil
                HStack(alignment: .top, spacing: 14) {
                    KeywordRankingChartLegend(lines: chart.lines, focusedLineID: focusedLineID) { id in
                        selectedLineID = focusedLineID == id ? nil : id
                    }
                    .frame(width: legendWidth, height: chartHeight, alignment: .topLeading)

                    KeywordRankingChartPlot(chart: chart, focusedLineID: focusedLineID)
                        .frame(height: chartHeight)
                }
            } else {
                KeywordRankingChartEmptyState(height: chartHeight)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Keyword ranking chart")
    }
}

extension KeywordRankingChartView {
    init(series: [KeywordRankingChartSeries]) {
        self.init(chart: KeywordRankingChart(series: series))
    }

    init(insightSeries: [KeywordInsightSeries]) {
        self.init(
            series: insightSeries.map { keywordSeries in
                var lastRank: Int?
                let points = keywordSeries.points
                    .sorted { $0.date < $1.date }
                    .compactMap { point -> KeywordRankingChartSeries.Point? in
                        if let rank = point.rank {
                            lastRank = rank
                        }

                        guard let lastRank else {
                            return nil
                        }

                        return KeywordRankingChartSeries.Point(date: point.date, rank: lastRank)
                    }

                return KeywordRankingChartSeries(
                    id: keywordSeries.queryKey,
                    keyword: keywordSeries.keyword,
                    contextLabel: keywordSeries.storefront.uppercased(),
                    platform: keywordSeries.platform,
                    points: points
                )
            }
        )
    }
}

private struct KeywordRankingChartPlot: View, Equatable {
    /// Room for the upper half of the label of the best rank.
    private static let overflow: CGFloat = 8

    let chart: KeywordRankingChart
    let focusedLineID: ExactText?

    var body: some View {
        Canvas { context, size in
            context.translateBy(x: 0, y: Self.overflow)
            let ranks = chart.rankTicks.map { (rank: $0, label: HistoryChartAxes.label("#\($0)", in: context)) }
            let axes = HistoryChartAxes(
                size: CGSize(width: size.width, height: size.height - 2 * Self.overflow), valueLabels: ranks.map(\.label)
            )
            let plot = axes.plot
            let shape = Path(roundedRect: plot, cornerRadius: 6)
            context.fill(shape, with: .style(.tint.secondary.opacity(0.045)))
            axes.drawDates(chart.dateTicks, in: context) { x($0, in: plot) }

            // The best and worst rank come first. Round ranks only fill the gaps.
            var labelHeights: [CGFloat] = []
            for (rank, label) in ranks.prefix(1) + ranks.dropFirst().suffix(1) + ranks.dropFirst().dropLast() {
                let y = y(rank, in: plot)
                axes.drawValueLine(at: y, in: context)
                guard !labelHeights.contains(where: { abs($0 - y) < 10 }) else { continue }
                labelHeights.append(y)
                axes.drawValue(label, at: y, in: context)
            }

            context.clip(to: shape)
            for (index, line) in chart.lines.enumerated() {
                draw(line, color: KeywordRankingChart.color(ofLine: index), context, plot: plot)
            }
        }
        .padding(.vertical, -Self.overflow)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Rank over time")
        .accessibilityChartDescriptor(descriptor)
    }

    private var descriptor: HistoryChartDescriptor {
        HistoryChartDescriptor(
            title: "Keyword ranking chart",
            dates: chart.dates,
            dateTicks: chart.dateTicks,
            valueTitle: "Rank",
            values: Double(chart.ranks.lowerBound)...Double(chart.ranks.upperBound),
            valueTicks: chart.rankTicks.map(Double.init),
            describeValue: { "Rank \(Int($0))" },
            lines: chart.lines.map { line in
                .init(name: line.keyword, points: line.points.map { ($0.date, Double($0.rank)) })
            }
        )
    }

    private func x(_ date: Date, in plot: CGRect) -> CGFloat {
        let length = chart.dates.upperBound.timeIntervalSince(chart.dates.lowerBound)
        let share = date.timeIntervalSince(chart.dates.lowerBound) / max(length, 1)
        return plot.minX + 3 + (plot.width - 6) * share
    }

    /// The best rank is at the top.
    private func y(_ rank: Int, in plot: CGRect) -> CGFloat {
        plot.minY + plot.height * CGFloat(rank - chart.ranks.lowerBound) / CGFloat(chart.ranks.count - 1)
    }

    private func draw(_ line: KeywordRankingChart.Line, color: Color, _ context: GraphicsContext, plot: CGRect) {
        let isFocused = line.id == focusedLineID
        let points = line.points.map { CGPoint(x: x($0.date, in: plot), y: y($0.rank, in: plot)) }
        var context = context
        context.opacity = focusedLineID == nil || isFocused ? 1 : 0.26
        context.stroke(
            .catmullRomLine(through: points),
            with: .color(color),
            style: StrokeStyle(lineWidth: isFocused ? 3 : 2, lineCap: .round, lineJoin: .round)
        )

        let dotArea: CGFloat = isFocused ? 24 : 12
        context.fill(.dots(at: points, area: dotArea), with: .color(color))
        if isFocused || focusedLineID == nil && chart.lines.count <= 5 {
            let latest = Path.dot(at: points[points.count - 1], area: dotArea + 18)
            drawLatestRank(of: line, dot: latest, color: color, context)
        }
    }

    private func drawLatestRank(of line: KeywordRankingChart.Line, dot: CGRect, color: Color, _ context: GraphicsContext) {
        context.fill(Path(ellipseIn: dot), with: .color(color))

        let label = context.resolve(
            Text("#\(line.points[line.points.count - 1].rank)").font(.caption2.weight(.semibold)).foregroundStyle(color)
        )
        let size = label.measure(in: CGSize(width: 100, height: 40))
        let frame = CGRect(
            x: dot.minX - 4 - size.width - 8, y: dot.midY - size.height / 2 - 1,
            width: size.width + 8, height: size.height + 2
        )
        context.fill(Path(roundedRect: frame, cornerRadius: frame.height / 2), with: .style(.background.opacity(0.86)))
        context.draw(label, at: CGPoint(x: frame.midX, y: frame.midY))
    }
}

private extension Path {
    /// A centripetal Catmull-Rom spline, the curve that Swift Charts draws as
    /// `.catmullRom`. Unlike a uniform spline it hardly overshoots at jumps.
    static func catmullRomLine(through points: [CGPoint]) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        for index in points.indices.dropFirst() {
            let start = points[index - 1]
            let end = points[index]
            let before = points[max(index - 2, 0)]
            let after = points[min(index + 1, points.count - 1)]
            let length = distance(start, end)
            path.addCurve(
                to: end,
                control1: controlPoint(at: start, from: before, to: end, lengthFrom: distance(before, start), lengthTo: length),
                control2: controlPoint(at: end, from: after, to: start, lengthFrom: distance(end, after), lengthTo: length)
            )
        }
        return path
    }

    private static func controlPoint(
        at point: CGPoint, from other: CGPoint, to target: CGPoint, lengthFrom: CGFloat, lengthTo: CGFloat
    ) -> CGPoint {
        // The line begins or ends here.
        guard lengthFrom > 0 else { return point }
        let rootFrom = lengthFrom.squareRoot()
        let rootTo = lengthTo.squareRoot()
        let weight = 2 * lengthFrom + 3 * rootFrom * rootTo + lengthTo
        let total = 3 * rootFrom * (rootFrom + rootTo)
        return CGPoint(
            x: (point.x * weight - other.x * lengthTo + target.x * lengthFrom) / total,
            y: (point.y * weight - other.y * lengthTo + target.y * lengthFrom) / total
        )
    }

    private static func distance(_ one: CGPoint, _ other: CGPoint) -> CGFloat {
        hypot(one.x - other.x, one.y - other.y)
    }
}

private struct KeywordRankingChartLegend: View {
    let lines: [KeywordRankingChart.Line]
    let focusedLineID: ExactText?
    let toggleFocus: (ExactText) -> Void

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 8) {
                // Rows belong to a position and colour, not to a keyword, so
                // another app's keywords reuse them.
                ForEach(lines.indices, id: \.self) { index in
                    KeywordRankingChartLegendRow(
                        line: lines[index],
                        index: index,
                        isFocused: lines[index].id == focusedLineID,
                        isDimmed: focusedLineID != nil && lines[index].id != focusedLineID
                    ) {
                        toggleFocus(lines[index].id)
                    }
                }
            }
            .padding(.vertical, 2)
        }
        .mask {
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .black, location: 0.04),
                    .init(color: .black, location: 0.96),
                    .init(color: .clear, location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }
}

private struct KeywordRankingChartLegendRow: View {
    let line: KeywordRankingChart.Line
    let index: Int
    let isFocused: Bool
    let isDimmed: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Circle()
                    .fill(KeywordRankingChart.color(ofLine: index))
                    .frame(width: 8, height: 8)

                Text(line.keyword)
                    .font(.caption)
                    .lineLimit(1)
                    .truncationMode(.tail)

                if let contextLabel = line.contextLabel, !contextLabel.isEmpty {
                    Text(contextLabel)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }

                if let platform = line.platform {
                    Image(systemName: platform.keywordChartSystemImage)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.tertiary)
                        .imageScale(.small)
                        .accessibilityLabel(platform.displayName)
                }

                Spacer(minLength: 4)

                if let rank = line.points.last?.rank {
                    Text("#\(rank)")
                        .font(.caption2.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            .foregroundStyle(isDimmed && !isHovered ? .tertiary : .primary)
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(.secondary.opacity(isFocused ? 0.12 : isHovered ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 5))
            .contentShape(RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        var parts = [line.keyword, line.contextLabel, line.platform?.displayName].compactMap(\.self)
        if let rank = line.points.last?.rank { parts.append("rank \(rank)") }
        return (parts + ["series \(index + 1)"]).joined(separator: ", ")
    }
}

private extension AppPlatform {
    var keywordChartSystemImage: String {
        switch self {
        case .iphone:
            return "iphone"
        case .ipad:
            return "ipad"
        case .mac:
            return "macbook"
        }
    }
}

private struct KeywordRankingChartEmptyState: View {
    let height: CGFloat

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.secondary.opacity(0.18))
                .frame(height: 1)

            Text("No ranking history")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .background(.background)
        }
        .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("No keyword ranking history")
    }
}

#Preview("Keyword Rankings - 10 Keywords") {
    KeywordRankingChartPreviewSurface(
        title: "10 Keywords",
        series: .previewKeywordRankings(keywordCount: 10, days: 28, scenario: .clustered)
    )
}

#Preview("Keyword Rankings - 20 Keywords") {
    KeywordRankingChartPreviewSurface(
        title: "20 Keywords",
        series: .previewKeywordRankings(keywordCount: 20, days: 28, scenario: .clustered)
    )
}

#Preview("Keyword Rankings - Wide Split") {
    KeywordRankingChartPreviewSurface(
        title: "Wide Rank Split",
        series: .previewKeywordRankings(keywordCount: 12, days: 35, scenario: .wideSplit)
    )
}

private struct KeywordRankingChartPreviewSurface: View {
    let title: String
    let series: [KeywordRankingChartSeries]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(.title3.weight(.semibold))

            KeywordRankingChartView(series: series)
        }
        .padding(24)
        .frame(width: 980)
    }
}

private extension Array where Element == KeywordRankingChartSeries {
    static func previewKeywordRankings(
        keywordCount: Int,
        days: Int,
        scenario: KeywordRankingChartPreviewScenario
    ) -> [KeywordRankingChartSeries] {
        var rankings: [KeywordRankingChartSeries] = []
        rankings.reserveCapacity(keywordCount)

        for index in 0..<keywordCount {
            let keyword = KeywordRankingChartPreviewKeyword.name(for: index)
            let points: [KeywordRankingChartSeries.Point] = .previewPoints(
                days: days,
                keywordIndex: index,
                scenario: scenario
            )
            rankings.append(KeywordRankingChartSeries(keyword: keyword, points: points))
        }

        return rankings
    }
}

private enum KeywordRankingChartPreviewKeyword {
    static func name(for index: Int) -> String {
        let number = (index % 20) + 1
        return "Keyword \(number)"
    }
}

private extension Array where Element == KeywordRankingChartSeries.Point {
    static func previewPoints(
        days: Int,
        keywordIndex: Int,
        scenario: KeywordRankingChartPreviewScenario
    ) -> [KeywordRankingChartSeries.Point] {
        let calendar = Calendar(identifier: .gregorian)
        let endDate = calendar.startOfDay(for: Date(timeIntervalSinceReferenceDate: 795_052_800))
        let startDate = calendar.date(byAdding: .day, value: 1 - days, to: endDate) ?? endDate

        return (0..<days).map { dayOffset in
            let date = calendar.date(byAdding: .day, value: dayOffset, to: startDate) ?? startDate
            return KeywordRankingChartSeries.Point(
                date: date,
                rank: scenario.rank(dayOffset: dayOffset, keywordIndex: keywordIndex, days: days)
            )
        }
    }
}

private enum KeywordRankingChartPreviewScenario {
    case clustered
    case wideSplit

    func rank(dayOffset: Int, keywordIndex: Int, days: Int) -> Int {
        let progress = days > 1 ? Double(dayOffset) / Double(days - 1) : 0
        let wave = Double(((dayOffset + keywordIndex) % 7) - 3)

        switch self {
        case .clustered:
            let baseRank = 8 + (keywordIndex * 4)
            let direction = keywordIndex.isMultiple(of: 4) ? 1.0 : -1.0
            let movement = direction * progress * Double(5 + keywordIndex % 6)
            return clippedRank(Double(baseRank) + movement + wave, upperBound: 95)

        case .wideSplit:
            let highRankBase = 2 + keywordIndex
            let lowRankBase = 110 + (keywordIndex * 12)
            let baseRank = keywordIndex.isMultiple(of: 2) ? highRankBase : lowRankBase
            let direction = keywordIndex.isMultiple(of: 3) ? 1.0 : -1.0
            let movement = direction * progress * Double(10 + keywordIndex)
            return clippedRank(Double(baseRank) + movement + (wave * 1.8), upperBound: 260)
        }
    }

    private func clippedRank(_ value: Double, upperBound: Int) -> Int {
        Swift.max(1, Swift.min(upperBound, Int(value.rounded())))
    }
}
