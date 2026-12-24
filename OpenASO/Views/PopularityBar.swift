import SwiftUI

/// Popularity from 1 to 100 as a number and a grey bar. Green and red are kept for changes.
struct PopularityBar: View {
    let value: Int?
    var source = "Apple Ads"
    /// The tooltip when there is no value.
    var reason = ""

    private let trackWidth: CGFloat = 48

    var body: some View {
        HStack(spacing: 6) {
            Text(value.map(String.init) ?? DisplayText.missing)
                .monospacedDigit()
                .foregroundStyle(value == nil ? .secondary : .primary)
                // "100" is a little wider than its place.
                .fixedSize()
                .frame(width: 24, alignment: .leading)

            if let value {
                Capsule()
                    .fill(.quaternary)
                    .overlay(alignment: .leading) {
                        Capsule()
                            .fill(.secondary)
                            .frame(width: trackWidth * CGFloat(min(max(value, 0), 100)) / 100)
                    }
                    .clipShape(.capsule)
                    .frame(width: trackWidth, height: 7)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(value.map { "Popularity \($0) out of 100" } ?? "No popularity")
        .accessibilityAddTraits(.isStaticText)
        .help(value.map { "Popularity \($0) of 100, from \(source)" } ?? reason)
    }
}
