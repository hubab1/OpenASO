import AppKit
import SwiftUI
import Testing
@testable import OpenASO

@MainActor
struct TextBoxTests {
    @Observable
    @MainActor
    fileprivate final class Page {
        var text = ""
        var hasBox = true
    }

    private struct TestView: View {
        @Bindable var page: Page

        var body: some View {
            if page.hasBox { TextBox("Notes", text: $page.text) }
        }
    }

    /// On macOS 15 the undo manager of the window keeps the changes of a text view that is gone, and ⌘Z crashes.
    @Test
    func aBoxThatIsGoneLeavesNothingToUndo() async throws {
        let page = Page()
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 400, height: 300), styleMask: .titled, backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: TestView(page: page))
        window.layoutIfNeeded()
        let textView = try #require(window.contentView.flatMap(findTextView))
        let undoManager = try #require(window.undoManager)

        #expect(window.makeFirstResponder(textView))
        textView.insertText("First version", replacementRange: textView.selectedRange())
        #expect(undoManager.canUndo)
        #expect(page.text == "First version")

        page.hasBox = false
        try await eventually { !undoManager.canUndo }
    }

    private func findTextView(in view: NSView) -> NSTextView? {
        view as? NSTextView ?? view.subviews.lazy.compactMap(findTextView).first
    }
}
