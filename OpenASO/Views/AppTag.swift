import SwiftUI

/// Marks the open app and the other apps in the sidebar wherever apps are listed.
enum AppTag: String, View {
    case thisApp = "This App"
    case tracked = "Tracked"

    var body: some View {
        switch self {
        case .thisApp: ThisAppTag(title: rawValue)
        case .tracked: Text(rawValue).captionText()
        }
    }
}

private struct ThisAppTag: View {
    let title: String

    @Environment(\.backgroundProminence) private var backgroundProminence
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let color = backgroundProminence == .increased ? Color.white : .accentColor

        Text(title)
            .font(.subheadline.weight(.semibold))
            // Purple letters are hard to read on dark grey, above all in a selected row without the focus.
            .foregroundStyle(colorScheme == .dark ? .white : color)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(color.opacity(0.15), in: .capsule)
    }
}

#Preview("App Tags") {
    HStack(spacing: 12) {
        AppTag.thisApp
        AppTag.tracked
    }
    .padding()
}
