import AppKit
import SwiftUI

/// A tab of the Settings window. It is as high as its content, but always fits on the screen of a laptop.
/// Longer content scrolls.
struct SettingsPage<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        ContentHeight(limit: Self.heightLimit) {
            Form { content }
                .formStyle(.grouped)
                .disclosureGroupStyle(SettingsDisclosureStyle())
                .scrollBounceBehavior(.basedOnSize)
        }
    }

    /// The window has to fit on each screen it can be moved to.
    private static var heightLimit: CGFloat {
        let titleAndTabs: CGFloat = 88
        let smallestScreen = NSScreen.screens.map(\.visibleFrame.height).min() ?? .infinity
        return min(800, smallestScreen - titleAndTabs)
    }
}

/// Gives a scrolling view the height of its content, up to a limit.
private struct ContentHeight: Layout {
    let limit: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ideal = subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) ?? .zero
        return CGSize(width: proposal.width ?? ideal.width, height: min(ideal.height, limit))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// The whole line opens and closes the group, not only the small arrow.
struct SettingsDisclosureStyle: DisclosureGroupStyle {
    /// Where the title starts. The arrow, the numbers of steps and small symbols are in front of it.
    static let indent: CGFloat = 17

    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                configuration.isExpanded.toggle()
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Image(systemName: "chevron.right")
                        .imageScale(.small)
                        .fontWeight(.semibold)
                        .foregroundStyle(.caption)
                        .rotationEffect(.degrees(configuration.isExpanded ? 90 : 0))
                        .frame(width: Self.indent, alignment: .leading)
                        .accessibilityHidden(true)
                    configuration.label
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityValue(configuration.isExpanded ? "Expanded" : "Collapsed")

            if configuration.isExpanded {
                configuration.content
                    // Groups inside this one would get the style of the system again.
                    .disclosureGroupStyle(self)
            }
        }
    }
}
