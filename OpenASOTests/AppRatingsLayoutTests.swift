import AppKit
import SwiftUI
import Testing
@testable import OpenASO

/// The ratings page next to the sidebar.
@MainActor
struct AppRatingsLayoutTests {
    private let window = NSWindow(
        contentRect: CGRect(x: 0, y: 0, width: 1_600, height: 800),
        styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false
    )

    init() {
        let page = AppRatingsView(
            model: AppRatingsModel(appStoreID: 1) { .empty },
            bundleID: nil, storefront: .all, finishedRefreshCount: 0, modelStore: nil
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(
            rootView: NavigationSplitView {
                Text("Sidebar").navigationSplitViewColumnWidth(320)
            } detail: {
                page
            }
            .environment(AppServices.mocked(httpClient: PreviewHTTPClient()))
            .environment(AppDetailOptions())
            .environment(AppDetailRefreshModel())
        )
    }

    @Test
    func switchingPagesReleasesTheChartPickerBeforeDisablingIt() throws {
        final class Picker: NSSegmentedControl {
            override var acceptsFirstResponder: Bool { true }
        }

        let options = AppDetailOptions()
        options.workspaceView = .ratings
        let content = NSView()
        window.contentView = content
        options.pageAnchor = content
        let picker = Picker()
        content.addSubview(picker)
        try #require(window.makeFirstResponder(picker))
        options.workspaceView = .ratings
        #expect(window.firstResponder === picker)
        options.workspaceView = .keywords
        #expect(window.firstResponder !== picker)
    }

    /// The split view of macOS 26 took the part below the sidebar for its own and left a gap at the right edge.
    @Test
    func theReviewsReachTheRightEdge() async throws {
        for width in [1_600, 1_440, 1_230, 1_500, 1_240, 1_100] as [CGFloat] {
            window.setContentSize(CGSize(width: width, height: 800))
            try await eventually("\(width) points wide") {
                window.layoutIfNeeded()
                return sides?.last?.maxX == width
            }
            #expect(sides?.count == (width < 1_200 ? 1 : 2))
        }
    }

    /// Where the overview and the reviews are in the window. A narrow page shows only one of them.
    private var sides: [CGRect]? {
        guard let content = window.contentView else { return nil }
        let splitViews = splitViews(in: content)
        // The first one has the sidebar and the page.
        guard splitViews.count == 2 else { return nil }
        return splitViews[1].arrangedSubviews.map { $0.convert($0.bounds, to: nil) }
    }

    private func splitViews(in view: NSView) -> [NSSplitView] {
        [view as? NSSplitView].compactMap(\.self) + view.subviews.flatMap(splitViews)
    }
}
