import SwiftUI

extension View {
    /// Fills the main button of a toolbar with the accent color. Before
    /// macOS 26 toolbars draw `.borderedProminent` in grey, like all their buttons.
    @ViewBuilder
    func toolbarMainButton() -> some View {
        if #available(macOS 26.0, *) {
            buttonStyle(.borderedProminent)
        } else {
            buttonStyle(ToolbarMainButtonStyle())
        }
    }
}

private struct ToolbarMainButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.appearsActive) private var appearsActive

    func makeBody(configuration: Configuration) -> some View {
        let isFilled = isEnabled && appearsActive
        configuration.label
            .foregroundStyle(isFilled ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(isFilled ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary), in: .rect(cornerRadius: 6))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}
