import SwiftUI

/// Puts views next to each other and starts a new line when there is no more
/// room. A view that is wider than a line gets the whole line.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let frames = frames(of: subviews, width: proposal.width ?? .infinity)
        return CGSize(width: frames.map(\.maxX).max() ?? 0, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, frames(of: subviews, width: bounds.width)) {
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                proposal: ProposedViewSize(frame.size)
            )
        }
    }

    private func frames(of subviews: Subviews, width: CGFloat) -> [CGRect] {
        Self.frames(of: subviews.map { subview in
            let size = subview.sizeThatFits(.unspecified)
            return size.width <= width ? size : subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
        }, width: width, spacing: spacing, lineSpacing: lineSpacing)
    }

    /// Where views of these sizes lie. Those of a line share its middle.
    static func frames(of sizes: [CGSize], width: CGFloat, spacing: CGFloat, lineSpacing: CGFloat) -> [CGRect] {
        var frames: [CGRect] = []
        var lineStart = 0
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0

        func endLine() {
            for index in lineStart..<frames.count {
                frames[index].origin.y = y + (lineHeight - frames[index].height) / 2
            }
        }

        for size in sizes {
            if x > 0, x + size.width > width {
                endLine()
                lineStart = frames.count
                x = 0
                y += lineHeight + lineSpacing
                lineHeight = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
        endLine()
        return frames
    }
}
