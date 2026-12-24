import SwiftUI

/// Puts the controls of the reviews next to each other. Where the page is too
/// narrow for all of them, the menus go into a second row.
///
/// The first control is the search field: it takes the space that is left, up
/// to a limit. The last one is the count: it stands at the end of its row.
struct ReviewFilterBarLayout: Layout {
    private static let spacing: CGFloat = 8
    private static let searchWidth: ClosedRange<CGFloat> = 120...230

    fileprivate struct StartsSecondRow: LayoutValueKey {
        static let defaultValue = false
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(of: subviews, width: proposal.width ?? .infinity)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + Self.spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: max(width, proposal.width ?? 0), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var top = bounds.minY
        for row in rows(of: subviews, width: bounds.width) {
            var left = bounds.minX
            for index in row.indices {
                var size = size(of: subviews[index], at: index)
                if index == 0 {
                    size.width = min(Self.searchWidth.upperBound, size.width + bounds.width - row.width)
                }
                if index == subviews.count - 1 {
                    left = bounds.maxX - size.width
                }
                subviews[index].place(
                    at: CGPoint(x: left, y: top + row.height / 2), anchor: .leading, proposal: ProposedViewSize(size)
                )
                left += size.width + Self.spacing
            }
            top += row.height + Self.spacing
        }
    }

    /// Whatever stands next to this layout is level with the first row.
    func explicitAlignment(
        of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) -> CGFloat? {
        guard guide == .center, let row = rows(of: subviews, width: bounds.width).first else { return nil }
        return bounds.minY + row.height / 2
    }

    private func size(of subview: LayoutSubview, at index: Int) -> CGSize {
        let size = subview.sizeThatFits(.unspecified)
        return index == 0 ? CGSize(width: Self.searchWidth.lowerBound, height: size.height) : size
    }

    private func rows(of subviews: Subviews, width: CGFloat) -> [Row] {
        let sizes = subviews.indices.map { size(of: subviews[$0], at: $0) }
        let fitsInOneRow = sizes.map(\.width).reduce(0, +) + Self.spacing * CGFloat(sizes.count - 1) <= width
        var rows = [Row()]
        for index in subviews.indices {
            let last = rows[rows.count - 1]
            let isWanted = !fitsInOneRow && subviews[index][StartsSecondRow.self]
            if !last.indices.isEmpty, isWanted || last.width + Self.spacing + sizes[index].width > width {
                rows.append(Row())
            }
            let isFirst = rows[rows.count - 1].indices.isEmpty
            rows[rows.count - 1].width += sizes[index].width + (isFirst ? 0 : Self.spacing)
            rows[rows.count - 1].height = max(rows[rows.count - 1].height, sizes[index].height)
            rows[rows.count - 1].indices.append(index)
        }
        return rows
    }
}

extension View {
    /// Begins the second row of a `ReviewFilterBarLayout`, when it needs one.
    func startsSecondRow() -> some View {
        layoutValue(key: ReviewFilterBarLayout.StartsSecondRow.self, value: true)
    }
}
