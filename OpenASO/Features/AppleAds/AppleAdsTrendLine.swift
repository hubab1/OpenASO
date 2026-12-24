import SwiftUI

/// A small line through the popularity of each week. It has a gap where Apple has no data.
struct AppleAdsTrendLine: View {
    let values: [Int?]

    var body: some View {
        ZStack {
            TrendPath(values: values, part: .line)
                .stroke(.secondary, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            TrendPath(values: values, part: .dots)
                .fill(.secondary)
        }
        .padding(TrendPath.lastRadius)
    }
}

/// Where the values lie. A small change must not look like a big one, so the line
/// always has room for a change of 20.
struct AppleAdsTrendScale {
    private static let minimumSpan = 20

    private let lowest: Double
    private let span: Double

    init(_ values: [Int?]) {
        let known = values.compactMap { $0 }
        let low = known.min() ?? 0
        let high = known.max() ?? 0
        span = Double(max(high - low, Self.minimumSpan))
        lowest = Double(low + high) / 2 - span / 2
    }

    /// 0 for the bottom and 1 for the top.
    func height(of value: Int) -> Double {
        (Double(value) - lowest) / span
    }
}

private struct TrendPath: Shape {
    enum Part {
        case line
        /// The latest value, and values without a neighbour, which a line can't show.
        case dots
    }

    static let lastRadius: CGFloat = 2.5
    private static let loneRadius: CGFloat = 1.5

    let values: [Int?]
    let part: Part

    func path(in rect: CGRect) -> Path {
        let points = points(in: rect)
        return switch part {
        case .line: line(through: points)
        case .dots: dots(at: points)
        }
    }

    private func points(in rect: CGRect) -> [CGPoint?] {
        let scale = AppleAdsTrendScale(values)
        let step = values.count > 1 ? rect.width / CGFloat(values.count - 1) : 0
        return values.enumerated().map { index, value in
            value.map { value in
                CGPoint(x: rect.minX + CGFloat(index) * step, y: rect.maxY - scale.height(of: value) * rect.height)
            }
        }
    }

    private func line(through points: [CGPoint?]) -> Path {
        var path = Path()
        var isDrawing = false
        for point in points {
            if let point {
                if isDrawing { path.addLine(to: point) } else { path.move(to: point) }
            }
            isDrawing = point != nil
        }
        return path
    }

    private func dots(at points: [CGPoint?]) -> Path {
        var path = Path()
        let last = points.lastIndex { $0 != nil }
        for (index, point) in points.enumerated() {
            guard let point else { continue }
            let neighbours = points[max(index - 1, 0) ... min(index + 1, points.count - 1)]
            let isAlone = neighbours.compactMap { $0 }.count == 1
            guard index == last || isAlone else { continue }
            let radius = index == last ? Self.lastRadius : Self.loneRadius
            path.addEllipse(in: CGRect(x: point.x - radius, y: point.y - radius, width: 2 * radius, height: 2 * radius))
        }
        return path
    }
}

#Preview("Trend Lines") {
    VStack(spacing: 16) {
        AppleAdsTrendLine(values: [52, 55, 63, 61])
        AppleAdsTrendLine(values: [61, 61, 60, 61])
        AppleAdsTrendLine(values: [12, nil, 30, nil, 48, 44, nil])
        AppleAdsTrendLine(values: [nil, nil, nil, 48])
    }
    .frame(width: 160, height: 160)
    .padding()
}
