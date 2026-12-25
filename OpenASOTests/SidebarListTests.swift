import AppKit
import os
import SwiftUI
import Testing
@testable import OpenASO

/// The list in the sidebar: what is selected, and what the mouse and the keyboard do.
@MainActor
struct SidebarListTests {
    private final class Recorder {
        var opened: [Int64] = []
        var folderStates: [Bool] = []
        var moves: [(SidebarItem, SidebarTree.Place)] = []
        var deleted: [SidebarItem] = []
    }

    private let folder = UUID()
    private let recorder = Recorder()
    private let list = SidebarListCoordinator()
    private let window: NSWindow

    private var outlineView: SidebarOutlineView { list.outlineView }

    init() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 600), styleMask: [], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = list.makeScrollView()
        list.actions = SidebarListActions(
            open: { [recorder] in recorder.opened.append($0) },
            setOpen: { [recorder] isOpen, _ in recorder.folderStates.append(isOpen) },
            move: { [recorder] in recorder.moves.append(($0, $1)) },
            delete: { [recorder] in recorder.deleted.append($0) }
        )
    }

    /// Apps 1 and 2 are in a folder, 3 and 4 are below it.
    private func tree(isOpen: Bool = true, extraFolder: UUID? = nil) -> SidebarTree {
        SidebarTree(
            apps: (Int64(1)...4).map {
                .init(id: $0, name: "App", folderID: $0 < 3 ? folder : nil, isPinned: false, position: Int($0))
            },
            folders: [SidebarTree.Folder(id: folder, isOpen: isOpen)] + (extraFolder.map { [.init(id: $0, isOpen: true)] } ?? []),
            pinnedOrder: []
        )
    }

    private func show(_ tree: SidebarTree, openApp: Int64?, openCount: Int = 1) {
        list.show(tree, openApp: openApp, openCount: openCount)
        window.layoutIfNeeded()
    }

    private func isSelected(_ item: SidebarItem) -> Bool {
        list.row(of: item) == outlineView.selectedRow
    }

    private func press(_ key: Int, _ characters: String = "") throws {
        let event = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false,
            keyCode: UInt16(key)
        ))
        outlineView.keyDown(with: event)
    }

    private func arrow(_ key: Int, _ function: Int) throws {
        try press(key, String(UnicodeScalar(UInt32(function))!))
    }

    // MARK: - Selection

    @Test
    func theFolderIsSelectedWhileItHidesTheOpenApp() {
        show(tree(), openApp: 2)
        #expect(isSelected(.app(2)))
        show(tree(isOpen: false), openApp: 2)
        #expect(isSelected(.folder(folder)))
        show(tree(), openApp: 2)
        #expect(isSelected(.app(2)))
        // Another page is open.
        show(tree(), openApp: nil)
        #expect(outlineView.selectedRow == -1)
        #expect(recorder.opened.isEmpty)
        #expect(recorder.folderStates.isEmpty)
    }

    @Test
    func theArrowKeysMoveThroughAppsAndFolders() throws {
        show(tree(), openApp: 1)
        try arrow(126, NSUpArrowFunctionKey)
        #expect(isSelected(.folder(folder)))
        #expect(recorder.opened.isEmpty)
        // The selection stays on the folder when something else changes.
        show(tree(extraFolder: UUID()), openApp: 1)
        #expect(isSelected(.folder(folder)))

        try arrow(125, NSDownArrowFunctionKey)
        try arrow(125, NSDownArrowFunctionKey)
        #expect(recorder.opened == [1, 2])
    }

    @Test
    func theArrowKeysOpenAndCloseFolders() throws {
        show(tree(), openApp: 3)
        try arrow(126, NSUpArrowFunctionKey)
        try arrow(123, NSLeftArrowFunctionKey)
        #expect(isSelected(.folder(folder)))
        try arrow(123, NSLeftArrowFunctionKey)
        #expect(recorder.folderStates == [false])
        try arrow(124, NSRightArrowFunctionKey)
        #expect(recorder.folderStates == [false, true])
    }

    @Test
    func returnOpensAndDeleteAsks() throws {
        show(tree(), openApp: 3)
        try press(36, "\r")
        #expect(recorder.opened == [3])
        try press(51, "\u{7f}")
        #expect(recorder.deleted == [.app(3)])
    }

    /// Whether the row's own content gets a click at this distance from the end of the row. If not, the list gets it.
    private func rowKeepsClick(_ item: SidebarItem, fromEnd distance: CGFloat) throws -> Bool {
        let row = try #require(list.row(of: item))
        let cell = try #require(outlineView.view(atColumn: 0, row: row, makeIfNecessary: true) as? SidebarCellView)
        let content = try #require(cell.subviews.first)
        let point = cell.convert(NSPoint(x: cell.bounds.maxX - distance, y: cell.bounds.midY), to: nil)
        let event = try #require(NSEvent.mouseEvent(
            with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, eventNumber: 1, clickCount: 1, pressure: 1
        ))
        return outlineView.validateProposedFirstResponder(content, for: event)
    }

    @Test
    func onlyThePinKeepsClicksFromTheList() throws {
        show(tree(), openApp: 1)
        #expect(try rowKeepsClick(.app(4), fromEnd: SidebarAppRow.pinSize / 2))
        #expect(try !rowKeepsClick(.app(4), fromEnd: SidebarAppRow.pinSize + 5))
        #expect(try !rowKeepsClick(.folder(folder), fromEnd: 5))
    }

    @Test
    func titlesAreNotSelected() throws {
        show(tree(), openApp: 1)
        let node = try #require(outlineView.item(atRow: 0))
        #expect(!list.outlineView(outlineView, shouldSelectItem: node))
    }

    /// The rows stay in the same order, but the app is no longer in the folder.
    @Test
    func anAppMovesOutOfTheFolderAboveIt() throws {
        func tree(appFolder: UUID?) -> SidebarTree {
            SidebarTree(
                apps: [.init(id: 1, name: "App", folderID: appFolder, isPinned: false, position: 0)],
                folders: [SidebarTree.Folder(id: folder, isOpen: true)], pinnedOrder: []
            )
        }
        show(tree(appFolder: folder), openApp: 1)
        let row = try #require(list.row(of: .app(1)))
        #expect(outlineView.level(forRow: row) == 1)
        show(tree(appFolder: nil), openApp: 1)
        #expect(list.row(of: .app(1)) == row)
        #expect(outlineView.level(forRow: row) == 0)
        show(tree(appFolder: folder), openApp: 1)
        #expect(outlineView.level(forRow: row) == 1)
    }

    // MARK: - Keyboard focus

    /// Stands for the pin in a row.
    private struct Pin: NSViewRepresentable {
        final class FocusableView: NSView {
            override var acceptsFirstResponder: Bool { true }
            override var canBecomeKeyView: Bool { true }
        }

        func makeNSView(context: Context) -> FocusableView { FocusableView() }
        func updateNSView(_ view: FocusableView, context: Context) {}
    }

    private func findPin(in view: NSView) -> NSView? {
        view as? Pin.FocusableView ?? view.subviews.lazy.compactMap(findPin).first
    }

    private func focusPin(of item: SidebarItem) throws {
        let row = try #require(list.row(of: item))
        let rowView = try #require(outlineView.rowView(atRow: row, makeIfNecessary: true))
        window.layoutIfNeeded()
        let pin = try #require(findPin(in: rowView))
        #expect(window.makeFirstResponder(pin))
    }

    /// Otherwise AppKit looks for a control in the newly selected row. On macOS 15 this never ended.
    @Test
    func theListTakesTheFocusFromAPinBeforeItSelectsAnotherRow() throws {
        list.makeRow = { _, _ in AnyView(Pin()) }
        show(tree(isOpen: false), openApp: 2)
        let folderRow = outlineView.selectedRowIndexes
        try focusPin(of: .folder(folder))
        show(tree(isOpen: false), openApp: 2)
        #expect(window.firstResponder is Pin.FocusableView)

        let selectedRows = OSAllocatedUnfairLock<IndexSet?>(initialState: nil)
        let observation = window.observe(\.firstResponder) { [outlineView] _, _ in
            MainActor.assumeIsolated { selectedRows.withLock { [rows = outlineView.selectedRowIndexes] in $0 = rows } }
        }
        defer { observation.invalidate() }
        // The app is selected in place of its folder.
        show(tree(), openApp: 2)
        #expect(isSelected(.app(2)))
        #expect(window.firstResponder === outlineView)
        #expect(selectedRows.withLock { $0 } == folderRow)
    }

    @Test
    func theListTakesTheFocusFromAPinWhenRowsChangeTheirPlaces() throws {
        list.makeRow = { _, _ in AnyView(Pin()) }
        show(tree(), openApp: 3)
        try focusPin(of: .app(4))
        show(tree(extraFolder: UUID()), openApp: 3)
        #expect(isSelected(.app(3)))
        #expect(window.firstResponder === outlineView)
    }

    // MARK: - Scrolling

    /// The app opens before the window has given the list its height.
    @Test(arguments: [0.0, 9])
    func theListStartsAtTheTopWhenTheOpenAppFits(firstHeight: Double) {
        window.setContentSize(NSSize(width: 300, height: firstHeight))
        show(tree(), openApp: 3)
        #expect(outlineView.visibleRect.minY == 0)
        window.setContentSize(NSSize(width: 300, height: outlineView.frame.height - 30))
        window.layoutIfNeeded()
        #expect(outlineView.visibleRect.minY == 0)
    }

    @Test
    func theOpenAppComesIntoViewWhenTheListIsShort() throws {
        window.setContentSize(.zero)
        show(tree(), openApp: 4)
        // The cards below the list appear a moment later.
        for height in [170.0, 150] {
            window.setContentSize(NSSize(width: 300, height: height))
            window.layoutIfNeeded()
        }
        let row = outlineView.rect(ofRow: try #require(list.row(of: .app(4))))
        #expect(outlineView.visibleRect.height > 0)
        #expect(outlineView.visibleRect.minY <= row.minY)
        #expect(outlineView.visibleRect.maxY >= row.maxY)
    }

    // MARK: - Dragging

    /// Drags a row to the height of another one, where 0 is its upper edge and 1 its lower one.
    private func drag(_ item: SidebarItem, onto target: SidebarItem, height: CGFloat = 0.5, index: Int? = nil) throws -> Bool {
        let draggedRow = try #require(list.row(of: item))
        let targetRow = try #require(list.row(of: target))
        let draggedNode = try #require(outlineView.item(atRow: draggedRow))
        let targetNode = try #require(outlineView.item(atRow: targetRow))
        #expect(list.outlineView(outlineView, pasteboardWriterForItem: draggedNode) != nil)
        list.outlineView(outlineView, draggingSession: NSDraggingSession(), willBeginAt: .zero, forItems: [draggedNode])
        let rect = outlineView.rect(ofRow: targetRow)
        let point = NSPoint(x: rect.midX, y: rect.minY + rect.height * height)
        let info = FakeDrag(source: outlineView, location: outlineView.convert(point, to: nil))
        let index = index ?? NSOutlineViewDropOnItemIndex
        guard list.outlineView(outlineView, validateDrop: info, proposedItem: targetNode, proposedChildIndex: index) == .move
        else { return false }
        return list.outlineView(outlineView, acceptDrop: info, item: targetNode, childIndex: index)
    }

    @Test
    func aDraggedAppGoesIntoAFolderOrNextToAnApp() throws {
        show(tree(), openApp: 3)
        #expect(try drag(.app(3), onto: .folder(folder)))
        #expect(try drag(.app(3), onto: .folder(folder), index: 1))
        #expect(try drag(.app(1), onto: .app(4), height: 0.9))
        #expect(try drag(.app(1), onto: .app(4), height: 0.1))
        #expect(recorder.moves.map(\.1) == [.folder(folder, 2), .folder(folder, 1), .withoutFolder(2), .withoutFolder(1)])
        #expect(recorder.moves.map(\.0) == [.app(3), .app(3), .app(1), .app(1)])
    }

    @Test
    func titlesAreNotDragged() throws {
        show(tree(), openApp: 1)
        let node = try #require(outlineView.item(atRow: 0))
        #expect(list.outlineView(outlineView, pasteboardWriterForItem: node) == nil)
    }
}

@MainActor
private final class FakeDrag: NSObject, @MainActor NSDraggingInfo {
    let draggingSource: Any?
    let draggingLocation: NSPoint

    init(source: Any, location: NSPoint) {
        draggingSource = source
        draggingLocation = location
    }

    var draggingDestinationWindow: NSWindow? { nil }
    var draggingSourceOperationMask: NSDragOperation { .move }
    var draggedImageLocation: NSPoint { draggingLocation }
    var draggedImage: NSImage? { nil }
    var draggingPasteboard: NSPasteboard { NSPasteboard.withUniqueName() }
    var draggingSequenceNumber: Int { 1 }
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }

    func slideDraggedImage(to screenPoint: NSPoint) {}
    func resetSpringLoading() {}
    func enumerateDraggingItems(
        options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass],
        searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
    ) {}
}
