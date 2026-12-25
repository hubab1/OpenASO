import AppKit
import SwiftUI

/// The apps and folders in the sidebar.
///
/// It is an outline view of AppKit, because SwiftUI's `List` can't move rows into and out of folders with a line that
/// shows where they land. The arrow keys, the folders that open under a dragged app and VoiceOver work as in the Finder.
struct SidebarList<Row: View>: NSViewRepresentable {
    let tree: SidebarTree
    /// Nil while another page is open.
    let openApp: Int64?
    /// Scrolls to the open app when it changes.
    let openCount: Int
    let actions: SidebarListActions
    /// The state of the open app is the only thing that a row does not find out by itself.
    @ViewBuilder let row: (SidebarItem, _ showsOpenApp: Bool) -> Row

    func makeCoordinator() -> SidebarListCoordinator {
        SidebarListCoordinator()
    }

    func makeNSView(context: Context) -> NSScrollView {
        context.coordinator.makeScrollView()
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.actions = actions
        coordinator.makeRow = { item, showsOpenApp in AnyView(row(item, showsOpenApp)) }
        coordinator.show(tree, openApp: openApp, openCount: openCount)
    }

    static func dismantleNSView(_ scrollView: NSScrollView, coordinator: SidebarListCoordinator) {
        coordinator.stop()
    }
}

/// What a person does in the list.
@MainActor
struct SidebarListActions {
    var open: (Int64) -> Void = { _ in }
    var setOpen: (_ isOpen: Bool, _ folder: UUID) -> Void = { _, _ in }
    var move: (SidebarItem, SidebarTree.Place) -> Void = { _, _ in }
    var delete: (SidebarItem) -> Void = { _ in }
    var menu: (SidebarItem) -> [SidebarMenuItem] = { _ in [] }
}

@MainActor
final class SidebarListCoordinator: NSObject {
    /// The outline view compares its rows by identity.
    private final class Node: NSObject {
        let item: SidebarItem

        init(_ item: SidebarItem) {
            self.item = item
        }
    }

    private static let pasteboardType = NSPasteboard.PasteboardType("com.thirdtech.openaso.sidebar-row")

    var actions = SidebarListActions()
    var makeRow: (SidebarItem, _ showsOpenApp: Bool) -> AnyView = { _, _ in AnyView(EmptyView()) }

    let outlineView = SidebarOutlineView()
    private(set) var tree = SidebarTree(apps: [], folders: [], pinnedOrder: [])
    private var nodes: [SidebarItem: Node] = [:]
    /// The row that stands for the open app.
    private var openItem: SidebarItem?
    private var openCount: Int?
    /// When the list appeared or an app opened.
    private var lastOpening = Date.distantPast
    /// Whether the open app comes into view as soon as the list is high enough for a row.
    private var scrollsLater = false
    private var draggedItem: SidebarItem?
    private var isUpdating = false

    // MARK: - Setting up

    func makeScrollView() -> NSScrollView {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("row"))
        column.resizingMask = .autoresizingMask
        outlineView.addTableColumn(column)
        outlineView.outlineTableColumn = column
        outlineView.headerView = nil
        outlineView.style = .sourceList
        outlineView.rowSizeStyle = .custom
        outlineView.backgroundColor = .clear
        outlineView.intercellSpacing = .zero
        outlineView.indentationPerLevel = 14
        outlineView.floatsGroupRows = false
        outlineView.autoresizesOutlineColumn = false
        outlineView.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        outlineView.focusRingType = .none
        outlineView.setAccessibilityLabel("Apps")
        outlineView.setDraggingSourceOperationMask(.move, forLocal: true)
        outlineView.setDraggingSourceOperationMask([], forLocal: false)
        outlineView.registerForDraggedTypes([Self.pasteboardType])
        outlineView.dataSource = self
        outlineView.delegate = self
        outlineView.target = self
        outlineView.doubleAction = #selector(openClickedRow)
        outlineView.openSelection = { [weak self] in self?.openSelectedRow() ?? false }
        outlineView.deleteSelection = { [weak self] in self?.deleteSelectedRow() ?? false }
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        // Otherwise the system adds a separator for its own entries at the end.
        menu.allowsContextMenuPlugIns = false
        outlineView.menu = menu

        let scrollView = SidebarScrollView { [weak self] in self?.listDidResize() }
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.documentView = outlineView
        return scrollView
    }

    func stop() {
        outlineView.dataSource = nil
        outlineView.delegate = nil
    }

    // MARK: - Showing

    func show(_ newTree: SidebarTree, openApp: Int64?, openCount: Int) {
        let oldTree = tree
        let selectedItem = item(atRow: outlineView.selectedRow)
        tree = newTree
        isUpdating = true
        defer { isUpdating = false }

        // An app can leave its folder without changing the order of the rows.
        let hasOtherRows = oldTree.topLevel != newTree.topLevel
            || oldTree.folders.map(\.apps) != newTree.folders.map(\.apps)
        if hasOtherRows {
            let items = Set(newTree.allItems)
            nodes = nodes.filter { items.contains($0.key) }
            // Otherwise the window gets the focus when the row with it is made again.
            outlineView.takeFocusFromRows()
            outlineView.reloadData()
        }
        for folder in newTree.folders {
            let node = node(for: .folder(folder.id))
            if folder.isOpen { outlineView.expandItem(node) } else { outlineView.collapseItem(node) }
        }

        let oldOpenItem = openItem
        openItem = openApp.flatMap(newTree.shownItem)
        let opensApp = self.openCount != openCount
        if opensApp || openItem != oldOpenItem || openItem == nil {
            select(openItem)
        } else {
            // A folder that was reached with the arrow keys stays selected.
            let isShown = selectedItem.map { row(of: $0) != nil } ?? false
            select(isShown ? selectedItem : openItem)
        }
        updateMarks()

        if opensApp {
            self.openCount = openCount
            lastOpening = .now
            scroll(to: openItem)
        } else if hasOtherRows, !oldTree.folders.isEmpty || !oldTree.topLevel.isEmpty {
            let oldFolders = Set(oldTree.folders.map(\.id))
            scroll(to: newTree.folders.first { !oldFolders.contains($0.id) }.map { .folder($0.id) })
        }
    }

    /// The progress of a new app appears below the list a moment later and would cover the app.
    private func listDidResize() {
        // Otherwise the rows stay narrow on macOS 15.
        outlineView.sizeLastColumnToFit()
        if scrollsLater || lastOpening.timeIntervalSinceNow > -3 { scroll(to: openItem) }
    }

    private func scroll(to item: SidebarItem?) {
        guard let row = item.flatMap(row(of:)) else { return }
        // While the window opens, the list has almost no height. It would start further down than it has to.
        let height = outlineView.enclosingScrollView?.contentView.bounds.height ?? 0
        scrollsLater = height < outlineView.rect(ofRow: row).height
        guard !scrollsLater else { return }
        // The first row comes into view with the title above it.
        if row == 1 { outlineView.scrollRowToVisible(0) }
        outlineView.scrollRowToVisible(row)
    }

    private func select(_ item: SidebarItem?) {
        outlineView.selectDuringUpdate(item.flatMap(row(of:)).map { IndexSet(integer: $0) } ?? [])
    }

    /// The open app stays marked while the arrow keys are on a folder.
    private func updateMarks() {
        outlineView.enumerateAvailableRowViews { rowView, row in
            guard let rowView = rowView as? SidebarRowView, let item = item(atRow: row) else { return }
            rowView.showsOpenApp = item == openItem
            (rowView.view(atColumn: 0) as? SidebarCellView)?.show(makeRow(item, item == openItem))
        }
    }

    // MARK: - Rows

    private func node(for item: SidebarItem) -> Node {
        if let node = nodes[item] { return node }
        let node = Node(item)
        nodes[item] = node
        return node
    }

    private func item(atRow row: Int) -> SidebarItem? {
        row >= 0 ? (outlineView.item(atRow: row) as? Node)?.item : nil
    }

    func row(of item: SidebarItem) -> Int? {
        guard let node = nodes[item] else { return nil }
        let row = outlineView.row(forItem: node)
        return row >= 0 ? row : nil
    }

    private func children(of item: Any?) -> [SidebarItem] {
        (item as? Node).map { tree.children(of: $0.item) } ?? tree.topLevel
    }

    // MARK: - Mouse and keyboard

    @objc private func openClickedRow() {
        guard let item = item(atRow: outlineView.clickedRow) else { return }
        open(item)
    }

    private func openSelectedRow() -> Bool {
        guard let item = item(atRow: outlineView.selectedRow) else { return false }
        open(item)
        return true
    }

    private func open(_ item: SidebarItem) {
        switch item {
        case .pinnedTitle, .appsTitle: break
        case .app(let id): actions.open(id)
        case .folder(let id): actions.setOpen(tree.folders.first { $0.id == id }?.isOpen == false, id)
        }
    }

    private func deleteSelectedRow() -> Bool {
        guard let item = item(atRow: outlineView.selectedRow) else { return false }
        actions.delete(item)
        return true
    }
}

// MARK: - Content

extension SidebarListCoordinator: NSOutlineViewDataSource, NSOutlineViewDelegate {
    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        children(of: item).count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        node(for: children(of: item)[index])
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        if case .folder = (item as? Node)?.item { true } else { false }
    }

    func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
        switch (item as? Node)?.item {
        case .pinnedTitle: 28
        // Keeps a distance from the pinned apps.
        case .appsTitle: tree.pinned.isEmpty ? 28 : 38
        case .folder: 32
        case .app, nil: 56
        }
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let item = (item as? Node)?.item else { return nil }
        // Every row keeps its view, so that icons don't load again when the order changes.
        let identifier = NSUserInterfaceItemIdentifier("\(item)")
        let view = outlineView.makeView(withIdentifier: identifier, owner: nil) as? SidebarCellView ?? SidebarCellView()
        view.identifier = identifier
        view.buttonWidth = if case .folder = item { 0 } else { SidebarAppRow.pinSize }
        view.show(makeRow(item, item == openItem))
        return view
    }

    func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
        let rowView = SidebarRowView()
        rowView.showsOpenApp = (item as? Node)?.item == openItem && openItem != nil
        return rowView
    }

    // MARK: Selecting

    func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
        switch (item as? Node)?.item {
        case .pinnedTitle, .appsTitle, nil: false
        case .app, .folder: true
        }
    }

    /// A click below the last row keeps the open app.
    func outlineView(_ outlineView: NSOutlineView, selectionIndexesForProposedSelection indexes: IndexSet) -> IndexSet {
        indexes.isEmpty && openItem != nil ? outlineView.selectedRowIndexes : indexes
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard !isUpdating, case .app(let id) = item(atRow: outlineView.selectedRow) else { return }
        actions.open(id)
    }

    // MARK: Folders

    func outlineViewItemDidExpand(_ notification: Notification) {
        setOpen(true, notification)
    }

    func outlineViewItemDidCollapse(_ notification: Notification) {
        setOpen(false, notification)
    }

    private func setOpen(_ isOpen: Bool, _ notification: Notification) {
        guard !isUpdating, case .folder(let id) = (notification.userInfo?["NSObject"] as? Node)?.item else { return }
        actions.setOpen(isOpen, id)
    }

    // MARK: Dragging

    func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> (any NSPasteboardWriting)? {
        guard let item = (item as? Node)?.item, tree.place(of: item) != nil else { return nil }
        let pasteboardItem = NSPasteboardItem()
        pasteboardItem.setString("\(item)", forType: Self.pasteboardType)
        return pasteboardItem
    }

    func outlineView(
        _ outlineView: NSOutlineView, draggingSession session: NSDraggingSession,
        willBeginAt screenPoint: NSPoint, forItems draggedItems: [Any]
    ) {
        draggedItem = (draggedItems.first as? Node)?.item
    }

    func outlineView(
        _ outlineView: NSOutlineView, draggingSession session: NSDraggingSession,
        endedAt screenPoint: NSPoint, operation: NSDragOperation
    ) {
        draggedItem = nil
    }

    func outlineView(
        _ outlineView: NSOutlineView, validateDrop info: any NSDraggingInfo,
        proposedItem item: Any?, proposedChildIndex index: Int
    ) -> NSDragOperation {
        guard let drop = drop(info, item: item, index: index) else { return [] }
        outlineView.setDropItem(drop.parent.map(node(for:)), dropChildIndex: drop.childIndex)
        return .move
    }

    func outlineView(
        _ outlineView: NSOutlineView, acceptDrop info: any NSDraggingInfo, item: Any?, childIndex index: Int
    ) -> Bool {
        guard let draggedItem, let drop = drop(info, item: item, index: index) else { return false }
        actions.move(draggedItem, drop.place)
        return true
    }

    private func drop(_ info: any NSDraggingInfo, item: Any?, index: Int) -> SidebarDrop? {
        guard info.draggingSource as? NSOutlineView === outlineView, let draggedItem else { return nil }
        let point = outlineView.convert(info.draggingLocation, from: nil)
        let row = item.map(outlineView.row(forItem:)) ?? -1
        return tree.drop(
            draggedItem,
            on: (item as? Node)?.item,
            at: index == NSOutlineViewDropOnItemIndex ? .on : .gap(index),
            isLowerHalf: row >= 0 && point.y > outlineView.rect(ofRow: row).midY
        )
    }
}

private extension SidebarDrop {
    var childIndex: Int {
        switch position {
        case .on: NSOutlineViewDropOnItemIndex
        case .gap(let index): index
        }
    }
}

// MARK: - Menu

extension SidebarListCoordinator: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        let row = outlineView.showsMenuOfSelection ? outlineView.selectedRow : outlineView.clickedRow
        menu.items = item(atRow: row).map(actions.menu)?.map(\.menuItem) ?? []
    }
}
