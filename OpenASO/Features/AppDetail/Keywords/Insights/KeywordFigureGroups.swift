import SwiftUI

/// The groups of numbers next to each other, with a line between them.
struct KeywordFigureGroups: View {
    let figures: KeywordFigures
    let period: Period

    var body: some View {
        HStack(spacing: 0) {
            if !figures.sinceLastCheck.isEmpty {
                KeywordFigureGroup(title: KeywordChangeFilter.Start.lastCheck.title(in: period)) {
                    buttons(for: figures.sinceLastCheck)
                }
                separator
            }
            if !figures.inPeriod.isEmpty {
                KeywordFigureGroup(title: KeywordChangeFilter.Start.period.title(in: period)) {
                    buttons(for: figures.inPeriod)
                }
                separator
            }
            KeywordFigureGroup(title: "Where You Rank") {
                buttons(for: figures.ranks)
            }
            if let median = figures.median {
                separator
                KeywordFigureGroup(title: "Median Rank") {
                    KeywordMedianButton(median: median)
                }
            }
        }
        .fixedSize()
    }

    private func buttons(for figures: [KeywordFigures.Figure]) -> some View {
        ForEach(figures) { KeywordFigureButton(figure: $0, period: period) }
    }

    private var separator: some View {
        Divider()
            .frame(height: 50)
            .padding(.horizontal, 19)
    }
}

/// Numbers with a common title. VoiceOver reads the title when it enters the group.
struct KeywordFigureGroup<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.callout.weight(.semibold))
                .accessibilityHidden(true)
            HStack(spacing: 4) { content }
                // The numbers line up with the title, their backgrounds stick out.
                .padding(.horizontal, -KeywordFigureButtonStyle.inset)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

private struct KeywordFigureButton: View {
    @Environment(AppDetailOptions.self) private var options

    let figure: KeywordFigures.Figure
    let period: Period

    var body: some View {
        KeywordFigureLabelButton(
            isEmpty: figure.count == 0,
            isActive: figure.isActive,
            help: help,
            accessibilityLabel: figure.subject.text(for: figure.count, in: period)
        ) {
            options.keywordState.toggle(figure.subject)
        } number: {
            KeywordChangeNumber(
                change: figure.subject.change, count: figure.count, total: figure.total
            )
        } label: {
            Text(figure.subject.label)
        }
    }

    private var help: String {
        if figure.isActive { return "Show All Keywords" }
        guard figure.subject.isUnknownChange else { return "Show Only These Keywords" }
        return "They were checked only once in this time, or their ranks come from different lists. "
            + "Click to show only these keywords."
    }
}

/// How many keywords did something, with an arrow and a colour for what they did.
struct KeywordChangeNumber: View {
    /// Nil for numbers without a direction.
    let change: KeywordChange?
    let count: Int
    /// The number without any filter. It decides how much room there is.
    let total: Int

    var body: some View {
        HStack(spacing: 1) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.callout.weight(.semibold))
            }
            ZStack(alignment: .leading) {
                // The width stays when a filter makes the number smaller.
                Text(total.formatted()).hidden()
                Text(count.formatted())
            }
        }
        .foregroundStyle(count == 0 ? AnyShapeStyle(.caption) : style)
    }

    private var systemImage: String? {
        switch change {
        case .up: "arrow.up"
        case .down: "arrow.down"
        default: nil
        }
    }

    private var style: AnyShapeStyle {
        switch change {
        case .up, .new: AnyShapeStyle(.positive)
        case .down, .droppedOut: AnyShapeStyle(.negative)
        case .same, .unknown, nil: AnyShapeStyle(.primary)
        }
    }
}

private struct KeywordMedianButton: View {
    @Environment(AppDetailOptions.self) private var options

    let median: KeywordFigures.Median

    var body: some View {
        KeywordFigureLabelButton(
            isEmpty: median.rankedCount == 0,
            isActive: median.isActive,
            help: median.isActive ? "Show All Keywords" : "Show Only Keywords With a Rank",
            accessibilityLabel: median.text
        ) {
            options.keywordState.toggle(.rank(.allRanks))
        } number: {
            Text(median.rankText.map { "#\($0)" } ?? DisplayText.missing)
                .foregroundStyle(median.rank == nil ? AnyShapeStyle(.caption) : AnyShapeStyle(.primary))
        } label: {
            ZStack(alignment: .leading) {
                Text(median.widestLabel).hidden()
                Text(median.label)
            }
        }
    }
}

/// A number with a word below it. A click lists what it counts.
struct KeywordFigureLabelButton<Number: View, Label: View>: View {
    /// There is nothing to list.
    let isEmpty: Bool
    let isActive: Bool
    let help: String
    let accessibilityLabel: String
    let action: () -> Void
    @ViewBuilder let number: Number
    @ViewBuilder let label: Label

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                number
                    .font(.title3.weight(.semibold))
                    .monospacedDigit()
                label.captionText()
            }
            .fixedSize()
        }
        .buttonStyle(KeywordFigureButtonStyle(isActive: isActive))
        .disabled(isEmpty && !isActive)
        .help(help)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

private struct KeywordFigureButtonStyle: ButtonStyle {
    static let inset: CGFloat = 7

    let isActive: Bool

    func makeBody(configuration: Configuration) -> some View {
        KeywordFigureBackground(isActive: isActive, isPressed: configuration.isPressed) { configuration.label }
    }
}

private struct KeywordFigureBackground<Content: View>: View {
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    let isActive: Bool
    let isPressed: Bool
    @ViewBuilder let content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6)
        content
            .padding(.horizontal, KeywordFigureButtonStyle.inset)
            .padding(.vertical, 3)
            .background {
                if isActive {
                    shape.fill(.tint.opacity(isPressed ? 0.24 : 0.14))
                    shape.strokeBorder(.tint.opacity(0.7))
                } else if isEnabled, isHovered || isPressed {
                    shape.fill(.quaternary.opacity(isPressed ? 1 : 0.6))
                }
            }
            .contentShape(.rect)
            .onHover { isHovered = $0 }
    }
}

// MARK: - Looks

private extension KeywordFigures.Subject {
    var change: KeywordChange? {
        if case .change(let filter) = self { filter.change } else { nil }
    }

    var isUnknownChange: Bool { change == .unknown }
}

private extension KeywordFigures.Median {
    /// The label without any filter. It decides how much room there is.
    var widestLabel: String {
        KeywordFigures.Median(
            rank: nil, rankedCount: totalCount, checkedCount: totalCount, totalCount: totalCount, isActive: false
        ).label
    }
}
