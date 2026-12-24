import SwiftUI

/// Scrolls the list of apps to the open app: when the list appears, when another app opens,
/// and when the open app is asked for again.
struct SidebarScrolling: ViewModifier {
    @Environment(MainNavigation.self) private var navigation

    let scrollView: ScrollViewProxy

    /// When the list appeared or an app opened.
    @State private var lastOpening = Date.now

    func body(content: Content) -> some View {
        content
            .onChange(of: navigation.openCount) {
                lastOpening = .now
                scrollToOpenApp()
            }
            .onScrollGeometryChange(for: CGFloat.self, of: \.containerSize.height) { _, _ in
                // The progress of a new app appears below the list a moment later and would cover the app.
                if lastOpening.timeIntervalSinceNow > -3 { scrollToOpenApp() }
            }
    }

    private func scrollToOpenApp() {
        guard let id = navigation.selectedApp?.persistentModelID else { return }
        // A new row, or one in a folder that opens, is only there after this update.
        Task { scrollView.scrollTo(id) }
    }
}
