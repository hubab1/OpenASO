import SwiftUI

/// The keywords in the chart with their last ranks. Pointing at a keyword
/// highlights its line, and a click keeps it highlighted.
struct KeywordRankingChartLegend: View {
    /// More rows than this scroll. The last visible one is cut in half then.
    private static let mostRows = 8

    let lines: [KeywordRankingChart.Line]
    let height: CGFloat
    @Binding var pointedLineID: ExactText?
    @Binding var pinnedLineID: ExactText?

    @State private var scroll = ScrollPosition()

    private struct ScrollPosition: Equatable {
        var offset: CGFloat = 0
        var contentHeight: CGFloat = 0
    }

    private var isScrolling: Bool { lines.count > Self.mostRows }

    private var rowHeight: CGFloat {
        isScrolling ? height / (CGFloat(Self.mostRows) - 0.5) : min(height / CGFloat(max(lines.count, 1)), 31)
    }

    var body: some View {
        let hasDashes = lines.contains { !KeywordRankingChartPalette.dashes(ofPlace: $0.place).isEmpty }

        ScrollView {
            VStack(spacing: 0) {
                // Rows belong to a position, not to a keyword, so that another
                // app's keywords reuse them.
                ForEach(lines.indices, id: \.self) { index in
                    let line = lines[index]
                    KeywordRankingChartLegendRow(
                        line: line,
                        hasDashes: hasDashes,
                        isPinned: line.id == pinnedLineID,
                        isPointed: line.id == pointedLineID
                    ) {
                        pinnedLineID = pinnedLineID == line.id ? nil : line.id
                    }
                    .frame(height: rowHeight)
                }
            }
            .padding(.trailing, isScrolling ? 9 : 0)
            .onContinuousHover { phase in
                let index = if case .active(let location) = phase { Int(location.y / rowHeight) } else { -1 }
                let id = lines.indices.contains(index) ? lines[index].id : nil
                if id != pointedLineID { pointedLineID = id }
            }
        }
        .scrollIndicators(.never)
        .scrollBounceBehavior(.basedOnSize)
        .onScrollGeometryChange(for: ScrollPosition.self) { geometry in
            ScrollPosition(offset: geometry.contentOffset.y, contentHeight: geometry.contentSize.height)
        } action: { _, position in
            scroll = position
        }
        .overlay(alignment: .topTrailing) {
            if isScrolling { scrollBar }
        }
        .frame(height: height)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Keywords in the chart")
    }

    /// Always visible, because the scroll bar of the Mac hides until people scroll.
    private var scrollBar: some View {
        let visibleShare = min(height / max(scroll.contentHeight, 1), 1)
        return Capsule()
            .fill(.tertiary)
            .frame(width: 4, height: height * visibleShare)
            .offset(y: min(max(scroll.offset, 0) * visibleShare, height * (1 - visibleShare)))
            .accessibilityHidden(true)
    }

    /// As wide as the longest name needs, but not more than 260 points.
    static func width(for lines: [KeywordRankingChart.Line]) -> CGFloat {
        let widths = lines.map { line in
            let flag: CGFloat = 24
            let device: CGFloat = line.platform == .iphone ? 0 : 20
            return HistoryChartAxes.width(of: line.keyword, style: .callout) + flag + device
                + HistoryChartAxes.width(of: RankText.marked(line.latestCheck), style: .callout, weight: .semibold)
        }
        // The rest is for the colour, the gaps and the scroll bar.
        return min(max((widths.max() ?? 0) + 56, 200), 260)
    }
}

private struct KeywordRankingChartLegendRow: View {
    let line: KeywordRankingChart.Line
    let hasDashes: Bool
    let isPinned: Bool
    let isPointed: Bool
    let togglePin: () -> Void

    private var isRanked: Bool { line.latestCheck?.rank != nil }

    private var note: String? {
        line.latestCheck?.isFromSearchService == true ? RankText.searchServiceNote(for: [line.platform]) : nil
    }

    var body: some View {
        Button(action: togglePin) {
            HStack(spacing: 8) {
                KeywordRankingChartSwatch(place: line.place)
                    .frame(width: hasDashes ? 16 : 8)
                Text(line.keyword)
                    .lineLimit(1)
                KeywordRankingChartBadges(line: line)
                Spacer(minLength: 0)
                Text(RankText.marked(line.latestCheck))
                    .fontWeight(isRanked ? .semibold : .regular)
                    .foregroundStyle(isRanked ? AnyShapeStyle(.primary) : AnyShapeStyle(.caption))
                    .fixedSize()
            }
            .font(.callout)
            .padding(.horizontal, 6)
            .frame(maxHeight: .infinity)
            .background(.primary.opacity(isPinned ? 0.1 : isPointed ? 0.05 : 0), in: .rect(cornerRadius: 5))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help([line.fullName, note].compactMap(\.self).joined(separator: "\n"))
        .accessibilityLabel(line.fullName)
        .accessibilityValue([RankText.spoken(line.latestCheck), note].compactMap(\.self).joined(separator: ". "))
        .accessibilityHint("Highlights the line in the chart")
        .accessibilityAddTraits(isPinned ? .isSelected : [])
    }
}

/// The colour of a line, with its dashes from the sixth place on.
struct KeywordRankingChartSwatch: View {
    let place: Int

    var body: some View {
        let color = KeywordRankingChartPalette.color(ofPlace: place)
        let dashes = KeywordRankingChartPalette.dashes(ofPlace: place)
        if dashes.isEmpty {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
        } else {
            Path { path in
                path.move(to: CGPoint(x: 0, y: 1.5))
                path.addLine(to: CGPoint(x: 16, y: 1.5))
            }
            .stroke(color, style: StrokeStyle(lineWidth: 3, dash: dashes))
            .frame(width: 16, height: 3)
        }
    }
}

/// The country of a keyword, and its device when it isn't an iPhone.
struct KeywordRankingChartBadges: View {
    let line: KeywordRankingChart.Line

    var body: some View {
        Text(line.country.flagEmoji)
        if line.platform != .iphone {
            Image(systemName: line.platform.systemImage)
                .foregroundStyle(.secondary)
        }
    }
}
