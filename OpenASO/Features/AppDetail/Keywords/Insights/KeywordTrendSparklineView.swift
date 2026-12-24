import SwiftUI

/// The small line next to the change of a keyword's rank.
struct KeywordTrendSparklineView: View {
    private static let lineWidth = 1.5

    private let line: RankTrendLine
    private let color: Color

    @Environment(\.backgroundProminence) private var backgroundProminence

    /// Takes the checks in the order of their dates.
    init(checks: [CheckedRank], color: Color) {
        line = RankTrendLine(checks)
        self.color = color
    }

    var body: some View {
        // Colours can't be seen on a selected row.
        let color = backgroundProminence == .increased ? .white : color

        Canvas { context, size in
            let frame = CGRect(origin: .zero, size: size).insetBy(dx: Self.lineWidth, dy: Self.lineWidth)
            for part in line.parts {
                draw(part.map { point in
                    CGPoint(x: frame.minX + point.x * frame.width, y: frame.minY + point.y * frame.height)
                }, color: color, height: size.height, in: context)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Rank trend: \(line.text)")
        .accessibilityAddTraits(.isImage)
        .accessibilityHidden(line.parts.isEmpty)
    }

    private func draw(_ points: [CGPoint], color: Color, height: CGFloat, in context: GraphicsContext) {
        guard let first = points.first, let last = points.last, points.count > 1 else {
            // One check between two that didn't find the app.
            for point in points {
                let dot = CGRect(origin: point, size: .zero).insetBy(dx: -Self.lineWidth, dy: -Self.lineWidth)
                context.fill(Path(ellipseIn: dot), with: .color(color))
            }
            return
        }

        var path = Path()
        path.addLines(points)
        if !line.isFlat {
            var area = path
            area.addLine(to: CGPoint(x: last.x, y: height))
            area.addLine(to: CGPoint(x: first.x, y: height))
            context.fill(area, with: .linearGradient(
                Gradient(colors: [color.opacity(0.28), color.opacity(0.06), color.opacity(0)]),
                startPoint: .zero,
                endPoint: CGPoint(x: 0, y: height)
            ))
        }
        context.stroke(
            path,
            with: .color(color.opacity(line.isFlat ? 0.5 : 1)),
            style: StrokeStyle(lineWidth: Self.lineWidth, lineCap: .round, lineJoin: .round)
        )
    }
}

#Preview("Keyword Trend Sparkline") {
    VStack(alignment: .leading, spacing: 14) {
        previewRow("Up", ranks: [24, 23, 23, 22, 20, 16, 11], color: .green)
        previewRow("Down", ranks: [8, 9, 11, 12, 15, 18, 23], color: .red)
        previewRow("One place", ranks: [2, 2, 3, 2, 2, 2, 2], color: .secondary)
        previewRow("Unchanged", ranks: [14, 14, 14, 14, 14, 14, 14], color: .secondary)
        previewRow("Not found", ranks: [18, 17, nil, nil, 19, nil, 15, 14], color: .green)
        previewRow("90 checks", ranks: (0 ..< 90).map { 40 - $0 / 3 + $0 % 4 }, color: .green)
        previewRow("No checks", ranks: [], color: .secondary)
    }
    .padding(20)
    .frame(width: 260)
}

@MainActor
private func previewRow(_ title: String, ranks: [Int?], color: Color) -> some View {
    HStack(spacing: 12) {
        Text(title)
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(width: 86, alignment: .leading)

        KeywordTrendSparklineView(
            checks: ranks.map { CheckedRank(rank: $0, source: .appStoreWebFirst(11)) },
            color: color
        )
        .frame(width: 58, height: 22)
    }
}
