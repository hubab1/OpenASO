import AppKit
import SwiftUI

struct RowTableColumn<Row> {
    let title: String
    /// Nil for a column without sorting.
    let comparator: KeyPathComparator<Row>?
    let minWidth: CGFloat
    let idealWidth: CGFloat
    let maxWidth: CGFloat

    init(
        _ title: String,
        sortedBy comparator: KeyPathComparator<Row>? = nil,
        min minWidth: CGFloat,
        ideal idealWidth: CGFloat,
        max maxWidth: CGFloat = .greatestFiniteMagnitude
    ) {
        self.title = title
        self.comparator = comparator
        self.minWidth = minWidth
        self.idealWidth = idealWidth
        self.maxWidth = maxWidth
    }
}

extension EnvironmentValues {
    /// Whether another page covers this one. Tables hide then, so that they do
    /// not get keyboard events.
    @Entry var isCovered = false
}

indirect enum RowTableMenuItem {
    case action(String, isEnabled: Bool = true, perform: () -> Void)
    /// Its items are only made when the submenu opens.
    case submenu(String, items: () -> [RowTableMenuItem])
    case separator
}

/// A table for lists that change as a whole, such as the keywords of another
/// app or another sort order.
///
/// SwiftUI's `Table` rebuilds its outline and all visible cells for such a
/// change, which blocks the window for 100 ms and more. This one keeps a
/// hosting view for each visible row and only hands it the new row.
///
/// `cells` must make exactly one view for each column, in the same order. It
/// may only use its row and what is in `cellState`, because a visible row is
/// not made again before one of them changes. For the same reason cells hand
/// what a person does in them to `perform`, which always is the current one.
struct RowTable<Row: Identifiable & Equatable, CellState: Equatable, Action, Cells: View>: NSViewRepresentable {
    fileprivate let rows: [Row]
    fileprivate let columns: [RowTableColumn<Row>]
    fileprivate let selection: Binding<Set<Row.ID>>?
    fileprivate let selectedIDs: Set<Row.ID>
    fileprivate let sortOrder: Binding<[KeyPathComparator<Row>]>
    fileprivate let comparators: [KeyPathComparator<Row>]
    fileprivate let rowHeight: CGFloat
    fileprivate let listID: AnyHashable
    fileprivate let cellState: CellState
    fileprivate let menu: (([Row]) -> [RowTableMenuItem])?
    fileprivate let perform: (Action) -> Void
    fileprivate let cells: (Row, @escaping (Action) -> Void) -> Cells

    /// - Parameters:
    ///   - selection: Nil when rows cannot be selected.
    ///   - listID: Lists with different values keep separate scroll positions.
    init(
        _ rows: [Row],
        columns: [RowTableColumn<Row>],
        selection: Binding<Set<Row.ID>>?,
        sortOrder: Binding<[KeyPathComparator<Row>]>,
        rowHeight: CGFloat,
        listID: AnyHashable = 0,
        cellState: CellState,
        menu: (([Row]) -> [RowTableMenuItem])? = nil,
        perform: @escaping (Action) -> Void,
        @ViewBuilder cells: @escaping (Row, @escaping (Action) -> Void) -> Cells
    ) {
        self.rows = rows
        self.columns = columns
        self.selection = selection
        self.sortOrder = sortOrder
        self.rowHeight = rowHeight
        self.listID = listID
        self.cellState = cellState
        self.menu = menu
        self.perform = perform
        self.cells = cells
        // Reading them here updates the table when they change.
        selectedIDs = selection?.wrappedValue ?? []
        comparators = sortOrder.wrappedValue
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.documentView = context.coordinator.makeTableView()
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        scrollView.isHidden = context.environment.isCovered
        context.coordinator.update(to: self)
    }

    static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        coordinator.stop()
    }

    /// The current content, shared by the coordinator and all rows.
    @MainActor
    fileprivate final class Source {
        var content: RowTable

        init(_ content: RowTable) {
            self.content = content
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
        private let source: Source
        private let tableView = NSTableView()
        private let cellFrames = RowTableCellFrames()
        private var scrollPositions: [AnyHashable: CGPoint] = [:]
        private var isUpdating = false

        private var content: RowTable { source.content }

        init(_ content: RowTable) {
            source = Source(content)
        }

        func makeTableView() -> NSTableView {
            tableView.style = .inset
            tableView.rowHeight = content.rowHeight
            tableView.intercellSpacing = NSSize(width: 17, height: 0)
            tableView.usesAlternatingRowBackgroundColors = true
            tableView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
            tableView.allowsColumnReordering = false
            tableView.allowsMultipleSelection = true
            tableView.selectionHighlightStyle = content.selection == nil ? .none : .regular
            if content.menu != nil {
                let menu = NSMenu()
                menu.autoenablesItems = false
                menu.delegate = self
                tableView.menu = menu
            }
            isUpdating = true
            updateColumns()
            updateSortDescriptors()
            isUpdating = false
            tableView.dataSource = self
            tableView.delegate = self
            updateCellFrames()
            return tableView
        }

        func stop() {
            tableView.dataSource = nil
            tableView.delegate = nil
        }

        func update(to newContent: RowTable) {
            let oldContent = content
            source.content = newContent
            isUpdating = true
            defer { isUpdating = false }

            let showsOtherList = oldContent.listID != newContent.listID
            if showsOtherList, let position = tableView.enclosingScrollView?.contentView.bounds.origin {
                scrollPositions[oldContent.listID] = position
            }
            if oldContent.columns.map(\.title) != newContent.columns.map(\.title) {
                updateColumns()
                fitColumns()
            }
            updateSortDescriptors()
            if oldContent.rows.count != newContent.rows.count {
                tableView.noteNumberOfRowsChanged()
            }
            updateCellFrames()
            updateSelection()
            if showsOtherList {
                // A position is only possible once the table has the height of its new rows.
                tableView.tile()
                tableView.scroll(scrollPositions[newContent.listID] ?? topPosition)
            }
            let changesCells = oldContent.cellState != newContent.cellState
            tableView.enumerateAvailableRowViews { rowView, index in
                guard let rowView = rowView as? RowView, newContent.rows.indices.contains(index) else { return }
                rowView.show(newContent.rows[index], always: changesCells)
            }
        }

        /// The header lies above the rows, so the top is above the first row.
        private var topPosition: CGPoint {
            let insets = tableView.enclosingScrollView?.contentView.contentInsets ?? NSEdgeInsetsZero
            return CGPoint(x: -insets.left, y: -insets.top)
        }

        /// Columns that stay keep their width, because a person can have
        /// changed it.
        private func updateColumns() {
            let titles = content.columns.map(\.title)
            for tableColumn in tableView.tableColumns where !titles.contains(tableColumn.title) {
                tableView.removeTableColumn(tableColumn)
            }
            for (index, column) in content.columns.enumerated() {
                guard !tableView.tableColumns.contains(where: { $0.title == column.title }) else { continue }
                let tableColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(column.title))
                tableColumn.title = column.title
                tableColumn.minWidth = column.minWidth
                tableColumn.maxWidth = column.maxWidth
                tableColumn.width = column.idealWidth
                if column.comparator != nil {
                    tableColumn.sortDescriptorPrototype = NSSortDescriptor(key: column.title, ascending: true)
                }
                tableView.addTableColumn(tableColumn)
                tableView.moveColumn(tableView.numberOfColumns - 1, toColumn: index)
            }
        }

        /// `sizeToFit` can leave the columns half a point too wide, which would
        /// show a horizontal scroll bar.
        private func fitColumns() {
            tableView.sizeToFit()
            for tableColumn in tableView.tableColumns {
                tableColumn.width = tableColumn.width.rounded(.down)
            }
        }

        private func updateCellFrames() {
            // The table only knows where cells are when it has a row.
            guard tableView.numberOfRows > 0 else { return }
            let frames = tableView.tableColumns.indices.map { index in
                let frame = tableView.frameOfCell(atColumn: index, row: 0)
                return RowTableCellFrames.Frame(x: frame.minX, width: frame.width)
            }
            if cellFrames.frames != frames { cellFrames.frames = frames }
        }

        // MARK: Sorting

        private func updateSortDescriptors() {
            let descriptors = content.comparators.compactMap { comparator -> NSSortDescriptor? in
                let column = content.columns.first { $0.comparator?.keyPath == comparator.keyPath }
                return column.map { NSSortDescriptor(key: $0.title, ascending: comparator.order == .forward) }
            }
            if tableView.sortDescriptors != descriptors {
                tableView.sortDescriptors = descriptors
            }
        }

        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            guard !isUpdating else { return }
            content.sortOrder.wrappedValue = tableView.sortDescriptors.compactMap { descriptor in
                guard var comparator = content.columns.first(where: { $0.title == descriptor.key })?.comparator else { return nil }
                comparator.order = descriptor.ascending ? .forward : .reverse
                return comparator
            }
        }

        // MARK: Selection

        private func updateSelection() {
            let selectedIDs = content.selectedIDs
            let indexes = selectedIDs.isEmpty
                ? IndexSet()
                : IndexSet(content.rows.indices.filter { selectedIDs.contains(content.rows[$0].id) })
            if tableView.selectedRowIndexes != indexes {
                tableView.selectRowIndexes(indexes, byExtendingSelection: false)
            }
        }

        func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
            content.selection != nil
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !isUpdating else { return }
            content.selection?.wrappedValue = Set(rows(at: tableView.selectedRowIndexes).map(\.id))
        }

        private func rows(at indexes: IndexSet) -> [Row] {
            indexes.filter(content.rows.indices.contains).map { content.rows[$0] }
        }

        // MARK: Rows

        func numberOfRows(in tableView: NSTableView) -> Int {
            content.rows.count
        }

        /// The row view shows the cells of all columns.
        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            nil
        }

        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            guard content.rows.indices.contains(row) else { return nil }
            let row = content.rows[row]
            if let rowView = tableView.makeView(withIdentifier: RowView.reuseIdentifier, owner: nil) as? RowView {
                rowView.show(row, always: true)
                return rowView
            }
            return RowView(row, source: source, cellFrames: cellFrames)
        }

        func tableViewColumnDidResize(_ notification: Notification) {
            updateCellFrames()
        }

        // MARK: Context menu

        func menuNeedsUpdate(_ menu: NSMenu) {
            let selected = tableView.selectedRowIndexes
            let clicked = tableView.clickedRow
            let targets = clicked >= 0 && !selected.contains(clicked) ? IndexSet(integer: clicked) : selected
            menu.items = content.menu?(rows(at: targets)).map(RowTableMenuBuilder.makeItem) ?? []
        }
    }

    // MARK: - Row

    fileprivate struct RowContent: View {
        let row: Row
        let source: Source
        let cellFrames: RowTableCellFrames
        let isHighlighted: Bool

        var body: some View {
            RowTableCellLayout(frames: cellFrames.frames) {
                source.content.cells(row) { source.content.perform($0) }
            }
            .environment(\.backgroundProminence, isHighlighted ? .increased : .standard)
        }
    }

    fileprivate final class RowView: NSTableRowView {
        static var reuseIdentifier: NSUserInterfaceItemIdentifier { NSUserInterfaceItemIdentifier("row") }

        private var row: Row
        private let source: Source
        private let cellFrames: RowTableCellFrames
        private let hostingView: NSHostingView<RowContent>
        private var isHighlighted = false

        init(_ row: Row, source: Source, cellFrames: RowTableCellFrames) {
            self.row = row
            self.source = source
            self.cellFrames = cellFrames
            hostingView = NSHostingView(rootView: RowContent(
                row: row, source: source, cellFrames: cellFrames, isHighlighted: false
            ))
            super.init(frame: .zero)
            identifier = Self.reuseIdentifier
            // The table decides the size, so the content needs no constraints.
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

        func show(_ row: Row, always: Bool) {
            guard always || row != self.row else { return }
            self.row = row
            updateContent()
        }

        override var isSelected: Bool {
            didSet { updateHighlight() }
        }

        override var isEmphasized: Bool {
            didSet { updateHighlight() }
        }

        private func updateHighlight() {
            guard isHighlighted != (isSelected && isEmphasized) else { return }
            isHighlighted.toggle()
            updateContent()
        }

        private func updateContent() {
            hostingView.rootView = RowContent(
                row: row, source: source, cellFrames: cellFrames, isHighlighted: isHighlighted
            )
        }
    }
}

extension RowTable where CellState == Int, Action == Never {
    /// A table that only shows its rows.
    init(
        _ rows: [Row],
        columns: [RowTableColumn<Row>],
        sortOrder: Binding<[KeyPathComparator<Row>]>,
        rowHeight: CGFloat,
        listID: AnyHashable = 0,
        @ViewBuilder cells: @escaping (Row) -> Cells
    ) {
        self.init(
            rows, columns: columns, selection: nil, sortOrder: sortOrder, rowHeight: rowHeight, listID: listID,
            cellState: 0, perform: { _ in }
        ) { row, _ in
            cells(row)
        }
    }
}

/// Where the cells of each column lie in a row. Every row reads this, so they
/// all follow when a column changes its width.
@Observable
@MainActor
private final class RowTableCellFrames {
    struct Frame: Equatable {
        let x: CGFloat
        let width: CGFloat
    }

    var frames: [Frame] = []
}

private struct RowTableCellLayout: Layout {
    let frames: [RowTableCellFrames.Frame]

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, frames) {
            subview.place(
                at: CGPoint(x: bounds.minX + frame.x, y: bounds.midY),
                anchor: .leading,
                proposal: ProposedViewSize(width: frame.width, height: bounds.height)
            )
        }
    }
}

@MainActor
private enum RowTableMenuBuilder {
    static func makeItem(_ item: RowTableMenuItem) -> NSMenuItem {
        switch item {
        case .action(let title, let isEnabled, let perform):
            let menuItem = ActionItem(title: title, perform: perform)
            menuItem.isEnabled = isEnabled
            return menuItem
        case .submenu(let title, let items):
            return SubmenuItem(title: title, items: items)
        case .separator:
            return .separator()
        }
    }

    private final class ActionItem: NSMenuItem {
        private let perform: () -> Void

        init(title: String, perform: @escaping () -> Void) {
            self.perform = perform
            super.init(title: title, action: #selector(run), keyEquivalent: "")
            target = self
        }

        @available(*, unavailable)
        required init(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        @objc private func run() {
            perform()
        }
    }

    private final class SubmenuItem: NSMenuItem, NSMenuDelegate {
        private let items: () -> [RowTableMenuItem]

        init(title: String, items: @escaping () -> [RowTableMenuItem]) {
            self.items = items
            super.init(title: title, action: nil, keyEquivalent: "")
            let menu = NSMenu(title: title)
            menu.autoenablesItems = false
            menu.delegate = self
            submenu = menu
        }

        @available(*, unavailable)
        required init(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        func menuNeedsUpdate(_ menu: NSMenu) {
            guard menu.items.isEmpty else { return }
            menu.items = items().map(RowTableMenuBuilder.makeItem)
        }
    }
}
