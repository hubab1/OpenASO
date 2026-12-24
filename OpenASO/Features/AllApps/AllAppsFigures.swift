import SwiftUI

/// The numbers over all apps. Each one is a button that lists exactly the keywords it counts.
struct AllAppsFigures: View {
    let model: AllAppsModel
    let figures: [AllAppsPage.Figure]

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.callout.weight(.semibold))
                .accessibilityHidden(true)
            HStack(spacing: 4) {
                ForEach(figures) { figure in
                    AllAppsFigureButton(figure: figure, isActive: model.options.change == figure.change) {
                        model.toggle(figure.change)
                    }
                }
            }
            // The numbers line up with the title, their backgrounds stick out.
            .padding(.horizontal, -AllAppsFigureButtonStyle.inset)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var title: String {
        model.contentPeriod?.title ?? "Since Last Check"
    }
}

private struct AllAppsFigureButton: View {
    let figure: AllAppsPage.Figure
    let isActive: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 1) {
                    if let systemImage {
                        Image(systemName: systemImage)
                            .font(.callout.weight(.semibold))
                    }
                    ZStack(alignment: .leading) {
                        // The width stays when a filter makes the number smaller.
                        Text(figure.total.formatted()).hidden()
                        Text(figure.count.formatted())
                    }
                }
                .font(.title3.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(style)
                Text(figure.change.moveTitle)
                    .captionText()
            }
            .frame(minWidth: 40, alignment: .leading)
            .fixedSize()
        }
        .buttonStyle(AllAppsFigureButtonStyle(isActive: isActive))
        .disabled(figure.count == 0 && !isActive)
        .help(isActive ? "Show All Keywords That Moved" : "Show Only These Keywords")
        .accessibilityLabel("\(DisplayText.count(figure.count, "keyword")) \(figure.change.moveTitle.lowercased())")
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private var systemImage: String? {
        switch figure.change {
        case .up: "arrow.up"
        case .down: "arrow.down"
        default: nil
        }
    }

    private var style: StatusStyle {
        if figure.count == 0 { return .caption }
        return [.up, .new].contains(figure.change) ? .positive : .negative
    }
}

private struct AllAppsFigureButtonStyle: ButtonStyle {
    static let inset: CGFloat = 7

    let isActive: Bool

    func makeBody(configuration: Configuration) -> some View {
        AllAppsFigureBackground(isActive: isActive, isPressed: configuration.isPressed) { configuration.label }
    }
}

private struct AllAppsFigureBackground<Content: View>: View {
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    let isActive: Bool
    let isPressed: Bool
    @ViewBuilder let content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6)
        content
            .padding(.horizontal, AllAppsFigureButtonStyle.inset)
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
