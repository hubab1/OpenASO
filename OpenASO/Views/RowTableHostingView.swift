import AppKit
import SwiftUI

/// Shows all cells of a row of a `RowTable`.
final class RowTableHostingView<Content: View>: NSHostingView<Content> {
    // MARK: Scrolling

    /// A row can have pictures that scroll sideways. SwiftUI swallows all events there, also those that should scroll the
    /// table, so the row takes them and hands them on.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard NSApp.currentEvent?.type == .scrollWheel else { return super.hitTest(point) }
        return frame.contains(point) ? self : nil
    }

    override func scrollWheel(with event: NSEvent) {
        // A strip that has nothing to scroll hands the event back.
        guard !ScrollGesture.isInStrip else { return super.scrollWheel(with: event) }
        if event.beginsToScroll {
            let isSideways = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
            ScrollGesture.strip = isSideways ? strip(at: event.locationInWindow, in: self) : nil
        }
        guard let strip = ScrollGesture.strip else { return super.scrollWheel(with: event) }
        ScrollGesture.isInStrip = true
        strip.scrollWheel(with: event)
        ScrollGesture.isInStrip = false
    }

    private func strip(at point: NSPoint, in view: NSView) -> NSScrollView? {
        if let strip = view as? NSScrollView {
            return strip.bounds.contains(strip.convert(point, from: nil)) ? strip : nil
        }
        return view.subviews.lazy.compactMap { self.strip(at: point, in: $0) }.first
    }

    // MARK: Accessibility

    /// Assistive apps find what the row shows in the cells of the table, so the view itself is no element.
    override func isAccessibilityElement() -> Bool { false }

    override func accessibilityParent() -> Any? {
        superview?.accessibilityParent()
    }
}

/// The gesture that scrolls at the moment. The direction in which it begins decides who gets all its events, also when
/// other rows come below the pointer meanwhile.
@MainActor
private enum ScrollGesture {
    /// The pictures that scroll sideways. Nil when the table scrolls.
    static weak var strip: NSScrollView?
    static var isInStrip = false
}

private extension NSEvent {
    /// Every step of a mouse wheel stands for itself.
    var beginsToScroll: Bool {
        phase.isEmpty && momentumPhase.isEmpty || !phase.isDisjoint(with: [.mayBegin, .began])
    }
}

protocol RowTableAccessibleRow: AnyObject {
    /// Nil when the cell shows nothing that has a name.
    @MainActor
    func accessibilityCell(atColumn column: Int, frame: NSRect) -> NSView?
}

/// Lends one cell of the table the elements that its row shows there.
final class RowTableAccessibilityCell: NSView {
    private let content: NSView

    init(content: NSView) {
        self.content = content
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var isEmpty: Bool { accessibilityChildren()?.isEmpty ?? true }

    /// The pointer reaches the content below.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        content.accessibilityHitTest(point)
    }

    override func accessibilityChildren() -> [Any]? {
        guard let window else { return nil }
        let frame = window.convertToScreen(convert(bounds, to: nil))
        return content.accessibilityChildren()?.filter { child in
            guard let element = child as? any NSAccessibilityElementProtocol else { return false }
            return (frame.minX ... frame.maxX).contains(element.accessibilityFrame().midX)
        }
        .flatMap { child in
            // The system leaves out views that belong to another view, such as pictures that scroll sideways.
            (child as? NSScrollView)?.accessibilityChildren() ?? [child]
        }
    }
}
