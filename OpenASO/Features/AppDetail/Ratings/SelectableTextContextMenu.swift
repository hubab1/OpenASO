import AppKit
import SwiftUI

extension View {
    /// The context menu of a view whose texts can be selected. With `contextMenu`
    /// alone, a right-click on such a text opens the long menu of a text editor.
    /// That one now only appears on text that is selected.
    func contextMenuAboveSelectableText(@ViewBuilder _ items: () -> some View) -> some View {
        let items = items()
        return overlay { RightClickArea(items: items).accessibilityHidden(true) }
            // Keyboard and VoiceOver open this one.
            .contextMenu { items }
    }
}

/// Lies above a view and takes nothing but right-clicks and control-clicks.
private struct RightClickArea<Items: View>: NSViewRepresentable {
    let items: Items

    func makeNSView(context: Context) -> RightClickView { RightClickView() }

    func updateNSView(_ view: RightClickView, context: Context) {
        view.makeMenu = { NSHostingMenu(rootView: items) }
    }
}

private final class RightClickView: NSView {
    var makeMenu: () -> NSMenu? = { nil }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let event = NSApp.currentEvent, opensMenu(event), !isOnSelectedText(event) else { return nil }
        return super.hitTest(point)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        makeMenu()
    }

    private func opensMenu(_ event: NSEvent) -> Bool {
        event.type == .rightMouseDown || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
    }

    /// SwiftUI draws selectable text with different views on macOS 15 and later,
    /// but all of them tell VoiceOver what is selected.
    private func isOnSelectedText(_ event: NSEvent) -> Bool {
        guard let text = window?.firstResponder as? NSView, text.accessibilitySelectedText()?.isEmpty == false else {
            return false
        }
        return text.bounds.contains(text.convert(event.locationInWindow, from: nil))
    }
}
