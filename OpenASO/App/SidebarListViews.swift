import AppKit
import SwiftUI

final class SidebarOutlineView: NSOutlineView {
    /// False when there is nothing to open.
    var openSelection: (() -> Bool)?
    /// False when there is nothing to delete.
    var deleteSelection: (() -> Bool)?

    /// Clicks and drags belong to the list, except on the buttons in a row. Otherwise the views made with SwiftUI
    /// would keep all of them.
    override func validateProposedFirstResponder(_ responder: NSResponder, for event: NSEvent?) -> Bool {
        guard let event, let cell = (responder as? NSView)?.superview as? SidebarCellView else {
            return super.validateProposedFirstResponder(responder, for: event)
        }
        return cell.convert(event.locationInWindow, from: nil).x >= cell.bounds.maxX - cell.buttonWidth
    }

    /// Whether the menu was opened with the keyboard.
    private(set) var showsMenuOfSelection = false

    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control), event.charactersIgnoringModifiers == "\r", selectedRow >= 0 {
            return showMenuOfSelection()
        }
        let isPlain = event.modifierFlags.isDisjoint(with: [.command, .option, .control])
        let isHandled = switch event.charactersIgnoringModifiers {
        case "\r", "\u{3}": isPlain && openSelection?() == true
        case "\u{7f}", "\u{F728}": isPlain && deleteSelection?() == true
        default: false
        }
        if !isHandled { super.keyDown(with: event) }
    }

    /// Control-Return, as in other apps.
    private func showMenuOfSelection() {
        showsMenuOfSelection = true
        defer { showsMenuOfSelection = false }
        let row = rect(ofRow: selectedRow)
        menu?.popUp(positioning: nil, at: NSPoint(x: row.minX + 40, y: row.maxY), in: self)
    }

    /// "Delete" in the Edit menu.
    @objc func delete(_ sender: Any?) {
        _ = deleteSelection?()
    }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        item.action == #selector(delete(_:)) ? selectedRow >= 0 : super.validateUserInterfaceItem(item)
    }
}

/// Tells when the list gets another size.
final class SidebarScrollView: NSScrollView {
    private let didResize: () -> Void
    private var lastSize = CGSize.zero

    init(didResize: @escaping () -> Void) {
        self.didResize = didResize
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        guard contentView.bounds.size != lastSize else { return }
        lastSize = contentView.bounds.size
        didResize()
    }
}

final class SidebarRowView: NSTableRowView {
    /// Marks the open app while another row is selected.
    var showsOpenApp = false {
        didSet { if showsOpenApp != oldValue { needsDisplay = true } }
    }

    override var isSelected: Bool {
        didSet { needsDisplay = true }
    }

    override func drawBackground(in dirtyRect: NSRect) {
        super.drawBackground(in: dirtyRect)
        guard showsOpenApp, !isSelected else { return }
        NSColor.quaternarySystemFill.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 10, dy: 0), xRadius: 8, yRadius: 8).fill()
    }
}

/// Shows a row made with SwiftUI.
final class SidebarCellView: NSTableCellView {
    private struct Content: View {
        let row: AnyView
        let isHighlighted: Bool

        var body: some View {
            row.environment(\.backgroundProminence, isHighlighted ? .increased : .standard)
                .foregroundStyle(isHighlighted ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
        }
    }

    /// The space at the end of the row that reacts to clicks by itself.
    var buttonWidth: CGFloat = 0
    private var row = AnyView(EmptyView())
    private let hostingView = NSHostingView(rootView: Content(row: AnyView(EmptyView()), isHighlighted: false))

    init() {
        super.init(frame: .zero)
        // The list decides the size, so the content needs no constraints.
        hostingView.sizingOptions = []
        hostingView.safeAreaRegions = []
        hostingView.autoresizingMask = [.width, .height]
        hostingView.frame = bounds
        addSubview(hostingView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show(_ row: AnyView) {
        self.row = row
        update()
    }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { if backgroundStyle != oldValue { update() } }
    }

    private func update() {
        hostingView.rootView = Content(row: row, isHighlighted: backgroundStyle == .emphasized)
    }
}
