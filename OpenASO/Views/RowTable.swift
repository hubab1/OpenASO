import AppKit
import SwiftUI

struct RowTableColumn<Row> {
    enum Alignment {
        case leading
        /// For numbers and dates.
        case trailing
    }

    let title: String
    /// Drawn in place of the title, which VoiceOver and menus still use.
    let symbol: String?
    /// Nil for a column without sorting. Its order is the one of the first click.
    let comparator: KeyPathComparator<Row>?
    let minWidth: CGFloat
    let idealWidth: CGFloat
    let maxWidth: CGFloat
    let alignment: Alignment
    let help: String?
    let fillsWidth: Bool

    /// - Parameters:
    ///   - symbol: The SF Symbol of a column that is too narrow for its title.
    ///   - alignment: Of the title and the cells.
    ///   - help: The tooltip of the title. A column without a title needs one, because VoiceOver reads it.
    ///   - fillsWidth: Whether the column takes the width that the others leave, within its limits.
    init(
        _ title: String,
        symbol: String? = nil,
        sortedBy comparator: KeyPathComparator<Row>? = nil,
        min minWidth: CGFloat,
        ideal idealWidth: CGFloat,
        max maxWidth: CGFloat = .greatestFiniteMagnitude,
        alignment: Alignment = .leading,
        help: String? = nil,
        fillsWidth: Bool = false
    ) {
        self.title = title
        self.symbol = symbol
        self.comparator = comparator
        self.minWidth = minWidth
        self.idealWidth = idealWidth
        self.maxWidth = maxWidth
        self.alignment = alignment
        self.help = help
        self.fillsWidth = fillsWidth
    }
}

extension EnvironmentValues {
    /// Whether another page covers this one. Tables hide then, so that they do
    /// not get keyboard events.
    @Entry var isCovered = false
}

extension View {
    /// For what another view covers. `accessibilityHidden(false)` would bring back the symbols in it that hide
    /// themselves, and VoiceOver would read them out.
    func hiddenFromVoiceOver(_ isHidden: Bool) -> some View {
        accessibilityHidden(true, isEnabled: isHidden)
    }
}

indirect enum RowTableMenuItem {
    /// - Parameter isOn: Draws a tick in front of the title.
    case action(String, isOn: Bool = false, isEnabled: Bool = true, perform: () -> Void)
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
    fileprivate var open: (([Row]) -> Void)?
    fileprivate var delete: (([Row]) -> Void)?
    fileprivate var space: (([Row]) -> Void)?
    fileprivate var copiedText: (([Row]) -> String)?
    fileprivate var headerMenu: (() -> [RowTableMenuItem])?
    fileprivate var name: String?
    fileprivate var rowLabel: ((Row) -> String)?
    fileprivate var scrollTarget: Row.ID?
    fileprivate var takesFocus = false
    fileprivate var columnSpacing: CGFloat = 17
    fileprivate var shrinksColumns = false
    fileprivate var selectsOneRow = false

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

    /// What Return and a double-click do with the selected rows.
    func onOpen(_ open: @escaping ([Row]) -> Void) -> Self {
        var table = self
        table.open = open
        return table
    }

    /// What the Delete key does with the selected rows.
    func onDelete(_ delete: @escaping ([Row]) -> Void) -> Self {
        var table = self
        table.delete = delete
        return table
    }

    /// What the Space bar does with the selected rows.
    func onSpace(_ space: @escaping ([Row]) -> Void) -> Self {
        var table = self
        table.space = space
        return table
    }

    /// What ⌘C copies for the selected rows.
    func copying(_ text: @escaping ([Row]) -> String) -> Self {
        var table = self
        table.copiedText = text
        return table
    }

    /// The menu that opens with a right-click on the column titles.
    func headerMenu(_ items: @escaping () -> [RowTableMenuItem]) -> Self {
        var table = self
        table.headerMenu = items
        return table
    }

    /// What VoiceOver calls the table.
    func named(_ name: String) -> Self {
        var table = self
        table.name = name
        return table
    }

    /// What VoiceOver calls the cells of a row that have no name themselves.
    func rowLabel(_ label: @escaping (Row) -> String) -> Self {
        var table = self
        table.rowLabel = label
        return table
    }

    /// Scrolls to this row when the table appears and whenever the ID changes.
    func scrolls(to id: Row.ID?) -> Self {
        var table = self
        table.scrollTarget = id
        return table
    }

    /// Lets the arrow keys move the selection as soon as the table appears.
    func takingFocus(_ takesFocus: Bool = true) -> Self {
        var table = self
        table.takesFocus = takesFocus
        return table
    }

    /// For a list where a row is a choice, such as a country that limits the
    /// page: at most one is selected. Another click on it or Escape ends that.
    func selectingOneRow() -> Self {
        var table = self
        table.selectsOneRow = true
        return table
    }

    /// Makes the columns narrower, down to their smallest width, before the
    /// table has to scroll sideways.
    func shrinkingColumns(spacing: CGFloat) -> Self {
        var table = self
        table.shrinksColumns = true
        table.columnSpacing = spacing
        return table
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let coordinator = context.coordinator
        let scrollView = RowTableScrollView { [weak coordinator] in coordinator?.finishLayout() }
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.documentView = context.coordinator.makeTableView()
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.isCovered = context.environment.isCovered
        if !coordinator.isCovered {
            if scrollView.isHidden { coordinator.comesBack() }
            // A hidden table must not lose rows: AppKit then asks the page around it
            // for its VoiceOver elements, and the page waits for this update forever.
            scrollView.isHidden = false
        }
        coordinator.update(to: self)
        if coordinator.isCovered, !scrollView.isHidden {
            // Not in this update: when the table has the keyboard focus, AppKit asks
            // the page for the next view that takes it, with the same endless wait.
            Task { coordinator.hideIfCovered() }
        }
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
        private let tableView = RowTableView()
        private let cellFrames = RowTableCellFrames()
        private var scrollPositions: [AnyHashable: CGPoint] = [:]
        private var pendingScrollTarget: Row.ID?
        private var needsColumnFit = true
        /// The width of the page when the columns were made to fill it.
        private var filledWidth: CGFloat?
        private var needsFocus: Bool
        private var isUpdating = false
        fileprivate(set) var isCovered = false

        private var content: RowTable { source.content }

        init(_ content: RowTable) {
            source = Source(content)
            pendingScrollTarget = content.scrollTarget
            needsFocus = content.takesFocus
        }

        func makeTableView() -> NSTableView {
            tableView.style = .inset
            tableView.rowHeight = content.rowHeight
            tableView.intercellSpacing = NSSize(width: content.columnSpacing, height: 0)
            tableView.usesAlternatingRowBackgroundColors = true
            tableView.allowsColumnReordering = false
            tableView.allowsMultipleSelection = !content.selectsOneRow
            tableView.selectionHighlightStyle = content.selection == nil ? .none : .regular
            tableView.setAccessibilityLabel(content.name)
            if content.menu != nil { tableView.menu = makeMenu() }
            if content.headerMenu != nil { tableView.headerView?.menu = makeMenu() }
            tableView.target = self
            if content.selectsOneRow { tableView.action = #selector(chooseClickedRow) }
            tableView.doubleAction = #selector(openClickedRow)
            tableView.commands = { [weak self] command in self?.action(for: command) }
            isUpdating = true
            updateColumns()
            updateSortDescriptors()
            isUpdating = false
            tableView.dataSource = self
            tableView.delegate = self
            updateCellFrames()
            return tableView
        }

        private func makeMenu() -> NSMenu {
            let menu = NSMenu()
            // Otherwise the system adds a separator for its own entries at the end.
            menu.allowsContextMenuPlugIns = false
            menu.autoenablesItems = false
            menu.delegate = self
            return menu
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
                // Tables that shrink or fill their columns do so at the end.
                if !content.shrinksColumns, !content.columns.contains(where: \.fillsWidth) { fitColumns() }
            }
            if oldContent.rowHeight != newContent.rowHeight {
                changeRowHeight(to: newContent.rowHeight)
            }
            updateSortDescriptors()
            if oldContent.rows.count != newContent.rows.count {
                tableView.noteNumberOfRowsChanged()
                if newContent.rows.count < oldContent.rows.count { scrollBackToRows() }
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
            if oldContent.scrollTarget != newContent.scrollTarget {
                pendingScrollTarget = newContent.scrollTarget
            }
            finishLayout()
        }

        /// The keyboard focus goes to the window, because macOS 15 gives it to the next control and the table would not
        /// get it back.
        func hideIfCovered() {
            guard isCovered, let scrollView = tableView.enclosingScrollView else { return }
            if let window = tableView.window, (window.firstResponder as? NSView)?.isDescendant(of: scrollView) == true {
                window.makeFirstResponder(nil)
            }
            scrollView.isHidden = true
        }

        /// When the page that covered the table is gone. Somebody who goes through the pages with the keyboard keeps the
        /// focus where it is.
        func comesBack() {
            needsFocus = content.takesFocus && tableView.window?.firstResponder === tableView.window
        }

        /// What has to wait until the table has a size, a window or rows.
        func finishLayout() {
            shrinkColumns()
            fillWidth()
            showScrollTarget()
            takeFocus()
        }

        /// Does not take the focus from a field in which a person types already. Any other control only has it because
        /// the system gives it to the first one of a window.
        private func takeFocus() {
            guard needsFocus, !isCovered, let window = tableView.window else { return }
            needsFocus = false
            if !(window.firstResponder is NSText) { window.makeFirstResponder(tableView) }
        }

        /// Puts the row in the middle, as soon as the table has it and has a size. The first rows stay at the top.
        private func showScrollTarget() {
            guard let pendingScrollTarget,
                  let clipView = tableView.enclosingScrollView?.contentView, clipView.bounds.height > 0,
                  let index = content.rows.firstIndex(where: { $0.id == pendingScrollTarget })
            else { return }
            self.pendingScrollTarget = nil
            tableView.tile()
            let rowsHeight = clipView.bounds.inset(by: clipView.contentInsets).height
            let row = tableView.rect(ofRow: index)
            if row.maxY <= rowsHeight {
                tableView.scroll(topPosition)
            } else {
                scroll(toRow: index, below: (rowsHeight - row.height) / 2)
            }
        }

        /// Keeps the selected row in its place, or else the first visible one. A list that shows its beginning goes on
        /// showing it when the selected row still fits below.
        private func changeRowHeight(to height: CGFloat) {
            let clipView = tableView.enclosingScrollView?.contentView
            let visibleArea = clipView.map { $0.bounds.inset(by: $0.contentInsets) } ?? .zero
            let visibleRows = tableView.rows(in: visibleArea)
            guard visibleRows.length > 0 else {
                tableView.rowHeight = height
                return
            }
            let row = tableView.selectedRowIndexes.first(where: visibleRows.contains) ?? visibleRows.location
            let distance = tableView.rect(ofRow: row).minY - visibleArea.minY
            tableView.rowHeight = height
            tableView.tile()
            if visibleArea.minY <= 0, tableView.rect(ofRow: row).maxY <= visibleArea.height {
                tableView.scroll(topPosition)
            } else {
                scroll(toRow: row, below: max(0, min(distance, visibleArea.height - height)))
            }
        }

        /// - Parameter distance: From the column titles to the row.
        private func scroll(toRow row: Int, below distance: CGFloat) {
            guard let clipView = tableView.enclosingScrollView?.contentView else { return }
            let insets = clipView.contentInsets
            let y = tableView.rect(ofRow: row).minY - distance - insets.top
            tableView.scroll(CGPoint(x: clipView.bounds.minX, y: min(y, endPosition)))
        }

        /// A list that was scrolled down and got shorter would otherwise show the empty space below its last row.
        private func scrollBackToRows() {
            guard let clipView = tableView.enclosingScrollView?.contentView else { return }
            tableView.tile()
            if clipView.bounds.minY > endPosition {
                tableView.scroll(CGPoint(x: clipView.bounds.minX, y: endPosition))
            }
        }

        /// How far down the table can be scrolled.
        private var endPosition: CGFloat {
            guard let clipView = tableView.enclosingScrollView?.contentView else { return topPosition.y }
            let rowsEnd = tableView.numberOfRows > 0 ? tableView.rect(ofRow: tableView.numberOfRows - 1).maxY : 0
            return max(rowsEnd - clipView.bounds.height + clipView.contentInsets.bottom, topPosition.y)
        }

        /// The header lies above the rows, so the top is above the first row.
        private var topPosition: CGPoint {
            let insets = tableView.enclosingScrollView?.contentView.contentInsets ?? NSEdgeInsetsZero
            return CGPoint(x: -insets.left, y: -insets.top)
        }

        /// Columns that stay keep their width, because a person can have
        /// changed it, as far as the new list allows it.
        private func updateColumns() {
            let titles = content.columns.map(\.title)
            for tableColumn in tableView.tableColumns where !titles.contains(tableColumn.title) {
                tableView.removeTableColumn(tableColumn)
            }
            for (index, column) in content.columns.enumerated() {
                if let tableColumn = tableView.tableColumns.first(where: { $0.title == column.title }) {
                    tableColumn.minWidth = column.minWidth
                    tableColumn.maxWidth = column.maxWidth
                    continue
                }
                let tableColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(column.title))
                tableColumn.title = column.title
                tableColumn.minWidth = column.minWidth
                tableColumn.maxWidth = column.maxWidth
                tableColumn.width = column.idealWidth
                // VoiceOver reads the title, and a column of tick boxes has none.
                if column.title.allSatisfy(\.isWhitespace) {
                    tableColumn.headerCell.setAccessibilityTitle(column.help)
                }
                tableColumn.headerToolTip = column.help
                tableColumn.headerCell.alignment = column.alignment == .trailing ? .right : .left
                if let symbol = column.symbol { tableColumn.headerCell.show(symbol, title: column.title) }
                if let comparator = column.comparator {
                    tableColumn.sortDescriptorPrototype = NSSortDescriptor(
                        key: column.title, ascending: comparator.order == .forward
                    )
                }
                tableView.addTableColumn(tableColumn)
                tableView.moveColumn(tableView.numberOfColumns - 1, toColumn: index)
            }
            needsColumnFit = true
            filledWidth = nil
            tableView.columnAutoresizingStyle = content.columns.contains(where: \.fillsWidth)
                ? .noColumnAutoresizing
                : .uniformColumnAutoresizingStyle
        }

        /// `sizeToFit` can leave the columns half a point too wide, which would
        /// show a horizontal scroll bar.
        private func fitColumns() {
            tableView.sizeToFit()
            for tableColumn in tableView.tableColumns {
                tableColumn.width = tableColumn.width.rounded(.down)
            }
        }

        /// Only once, because the table itself follows when the page changes its width later.
        private func shrinkColumns() {
            guard content.shrinksColumns, needsColumnFit,
                  let pageWidth = tableView.enclosingScrollView?.contentView.bounds.width, pageWidth > 0
            else { return }
            needsColumnFit = false
            fitColumns()
        }

        /// Makes the rows as wide as the page, whenever that has changed its width.
        private func fillWidth() {
            // The table only knows where cells are when it has a row.
            guard tableView.columnAutoresizingStyle == .noColumnAutoresizing, tableView.numberOfRows > 0,
                  let pageWidth = tableView.enclosingScrollView?.contentView.bounds.width, pageWidth > 0,
                  pageWidth != filledWidth
            else { return }
            filledWidth = pageWidth
            for (column, tableColumn) in zip(content.columns, tableView.tableColumns) where column.fillsWidth {
                let margin = tableView.frameOfCell(atColumn: 0, row: 0).minX
                let rowWidth = tableView.frameOfCell(atColumn: tableView.numberOfColumns - 1, row: 0).maxX + margin
                tableColumn.width += pageWidth - rowWidth
            }
            updateCellFrames()
        }

        private func updateCellFrames() {
            // The table only knows where cells are when it has a row.
            guard tableView.numberOfRows > 0 else { return }
            let frames = tableView.tableColumns.indices.map { index in
                let frame = tableView.frameOfCell(atColumn: index, row: 0)
                let isTrailing = content.columns[index].alignment == .trailing
                return RowTableCellFrames.Frame(x: frame.minX, width: frame.width, isTrailing: isTrailing)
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
            tableView.selectDuringUpdate(indexes)
        }

        /// `chooseClickedRow` decides about a click on a choice.
        func tableView(
            _ tableView: NSTableView, selectionIndexesForProposedSelection proposedIndexes: IndexSet
        ) -> IndexSet {
            let isClickOnChoice = content.selectsOneRow && tableView.clickedRow >= 0
            return content.selection == nil || isClickOnChoice ? tableView.selectedRowIndexes : proposedIndexes
        }

        /// The table itself would keep a row selected that is clicked again.
        @objc private func chooseClickedRow() {
            let row = tableView.clickedRow
            guard row >= 0, !isSecondClick else { return }
            if tableView.selectedRow == row {
                tableView.deselectAll(nil)
            } else {
                tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            }
        }

        /// A double-click on a choice counts as one click.
        private var isSecondClick: Bool {
            guard let event = NSApp.currentEvent, [.leftMouseDown, .leftMouseUp].contains(event.type) else { return false }
            return event.clickCount > 1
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

        // MARK: Commands

        @objc private func openClickedRow() {
            guard tableView.clickedRow >= 0 else { return }
            content.open?(rows(at: IndexSet(integer: tableView.clickedRow)))
        }

        /// Nil when the table can't do it now.
        private func action(for command: RowTableView.Command) -> (() -> Void)? {
            let rows = rows(at: tableView.selectedRowIndexes)
            guard !rows.isEmpty else { return nil }
            switch command {
            case .open:
                return content.open.map { open in { open(rows) } }
            case .delete:
                return content.delete.map { delete in { delete(rows) } }
            case .space:
                return content.space.map { space in { space(rows) } }
            case .copy:
                return content.copiedText.map { text in
                    {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(text(rows), forType: .string)
                    }
                }
            case .deselect:
                return content.selectsOneRow ? { [tableView] in tableView.deselectAll(nil) } : nil
            }
        }

        func tableViewColumnDidResize(_ notification: Notification) {
            updateCellFrames()
        }

        // MARK: Context menu

        func menuNeedsUpdate(_ menu: NSMenu) {
            if menu === tableView.headerView?.menu {
                menu.items = content.headerMenu?().map(RowTableMenuBuilder.makeItem) ?? []
                return
            }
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
        /// SwiftUI only makes the cells again when a value in here has changed.
        private let cellState: CellState

        init(row: Row, source: Source, cellFrames: RowTableCellFrames, isHighlighted: Bool) {
            self.row = row
            self.source = source
            self.cellFrames = cellFrames
            self.isHighlighted = isHighlighted
            cellState = source.content.cellState
        }

        var body: some View {
            RowTableCellLayout(frames: cellFrames.frames) {
                source.content.cells(row) { source.content.perform($0) }
            }
            .environment(\.backgroundProminence, isHighlighted ? .increased : .standard)
        }
    }

    fileprivate final class RowView: NSTableRowView, RowTableAccessibleRow {
        static var reuseIdentifier: NSUserInterfaceItemIdentifier { NSUserInterfaceItemIdentifier("row") }

        private var row: Row
        private let source: Source
        private let cellFrames: RowTableCellFrames
        private let hostingView: RowTableHostingView<RowContent>
        private var accessibilityCells: [Int: RowTableAccessibilityCell] = [:]
        private var isHighlighted = false

        init(_ row: Row, source: Source, cellFrames: RowTableCellFrames) {
            self.row = row
            self.source = source
            self.cellFrames = cellFrames
            hostingView = RowTableHostingView(rootView: RowContent(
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
            updateLabel()
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        func show(_ row: Row, always: Bool) {
            guard always || row != self.row else { return }
            self.row = row
            updateContent()
            updateLabel()
        }

        func accessibilityCell(atColumn column: Int, frame: NSRect) -> NSView? {
            let cell = accessibilityCells[column] ?? RowTableAccessibilityCell(content: hostingView)
            if cell.superview == nil {
                accessibilityCells[column] = cell
                addSubview(cell)
            }
            cell.frame = frame
            return cell.isEmpty ? nil : cell
        }

        /// On macOS 15 a row that grows before it was drawn would show only its former part.
        override func setFrameSize(_ newSize: NSSize) {
            let isTaller = newSize.height > frame.height
            super.setFrameSize(newSize)
            if isTaller { needsDisplay = true }
        }

        private func updateLabel() {
            if let rowLabel = source.content.rowLabel { setAccessibilityLabel(rowLabel(row)) }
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
        let isTrailing: Bool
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
                at: CGPoint(x: bounds.minX + frame.x + (frame.isTrailing ? frame.width : 0), y: bounds.midY),
                anchor: frame.isTrailing ? .trailing : .leading,
                proposal: ProposedViewSize(width: frame.width, height: bounds.height)
            )
        }
    }
}

private extension NSTableHeaderCell {
    /// Draws a symbol in place of the title.
    func show(_ symbol: String, title: String) {
        let attachment = NSTextAttachment()
        attachment.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        let text = NSMutableAttributedString(attachment: attachment)
        text.addAttributes(
            [.font: font ?? .systemFont(ofSize: NSFont.smallSystemFontSize), .foregroundColor: NSColor.headerTextColor],
            range: NSRange(location: 0, length: text.length)
        )
        attributedStringValue = text
        setAccessibilityTitle(title)
    }
}

/// Columns of a table that people have switched off. `@AppStorage` keeps them.
struct HiddenColumns: RawRepresentable, Equatable {
    private var titles: Set<String>

    init(_ titles: Set<String> = []) {
        self.titles = titles
    }

    init(rawValue: String) {
        titles = Set(rawValue.split(separator: "\n").map(String.init))
    }

    var rawValue: String {
        titles.sorted().joined(separator: "\n")
    }

    func contains(_ title: String) -> Bool {
        titles.contains(title)
    }

    mutating func toggle(_ title: String) {
        titles.formSymmetricDifference([title])
    }
}

extension Binding<HiddenColumns> {
    /// Items for the menu of the column titles, with a tick for each column that is shown.
    func menuItems(for titles: [String]) -> [RowTableMenuItem] {
        titles.map { title in
            .action(title, isOn: !wrappedValue.contains(title)) { wrappedValue.toggle(title) }
        }
    }
}

/// Adds Return, Delete, Space, Escape and the commands of the Edit menu.
private final class RowTableView: NSTableView {
    enum Command {
        case open, delete, space, copy, deselect
    }

    /// Gives what a command does right now.
    var commands: ((Command) -> (() -> Void)?)?

    /// As wide as the page or, when they need more, as the columns. When a permanent scroll bar comes or goes, the system
    /// counts its width twice.
    override func setFrameSize(_ newSize: NSSize) {
        var size = newSize
        // The table only knows where cells are when it has a row.
        if let pageWidth = enclosingScrollView?.contentView.bounds.width, pageWidth > 0, numberOfRows > 0, numberOfColumns > 0 {
            let margin = frameOfCell(atColumn: 0, row: 0).minX
            size.width = max(pageWidth, frameOfCell(atColumn: numberOfColumns - 1, row: 0).maxX + margin)
        }
        super.setFrameSize(size)
    }

    /// Rows can keep the width that the table had when they were made.
    override func layout() {
        super.layout()
        enumerateAvailableRowViews { rowView, _ in
            if rowView.frame.width != frame.width { rowView.frame.size.width = frame.width }
        }
    }

    /// The rows have no views for their cells. VoiceOver and other assistive apps get stand-ins when they ask for them.
    override func view(atColumn column: Int, row: Int, makeIfNecessary: Bool) -> NSView? {
        guard tableColumns.indices.contains(column),
              let rowView = rowView(atRow: row, makeIfNecessary: makeIfNecessary),
              let accessibleRow = rowView as? any RowTableAccessibleRow
        else { return nil }
        let frame = rowView.convert(frameOfCell(atColumn: column, row: row), from: self)
        return accessibleRow.accessibilityCell(atColumn: column, frame: frame)
    }

    override func keyDown(with event: NSEvent) {
        let isPlain = event.modifierFlags.isDisjoint(with: [.command, .option, .control])
        let command: Command? = switch event.charactersIgnoringModifiers {
        case "\r", "\u{3}": .open
        case "\u{7f}", "\u{F728}": .delete
        case " ": .space
        case "\u{1b}": .deselect
        default: nil
        }
        if isPlain, let command, let run = commands?(command) {
            run()
        } else {
            super.keyDown(with: event)
        }
    }

    @objc func copy(_ sender: Any?) {
        commands?(.copy)?()
    }

    @objc func delete(_ sender: Any?) {
        commands?(.delete)?()
    }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        switch item.action {
        case #selector(copy(_:)): commands?(.copy) != nil
        case #selector(delete(_:)): commands?(.delete) != nil
        default: super.validateUserInterfaceItem(item)
        }
    }
}

extension NSTableView {
    /// Selects these rows while SwiftUI updates the page around the table.
    ///
    /// When a control in another row has the keyboard focus, AppKit looks for one in the newly selected row. On macOS 15
    /// SwiftUI never answers that during an update, so the table takes the focus before.
    func selectDuringUpdate(_ rows: IndexSet) {
        guard selectedRowIndexes != rows else { return }
        takeFocusFromRows(except: rows)
        selectRowIndexes(rows, byExtendingSelection: false)
    }

    /// Gives the table the keyboard focus that a control in one of its rows has.
    func takeFocusFromRows(except keptRows: IndexSet = []) {
        guard let window, let control = window.firstResponder as? NSView, control !== self, control.isDescendant(of: self),
              !keptRows.contains(row(for: control))
        else { return }
        window.makeFirstResponder(self)
    }
}

private final class RowTableScrollView: NSScrollView {
    private let didLayout: () -> Void

    init(didLayout: @escaping () -> Void) {
        self.didLayout = didLayout
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        didLayout()
    }

    /// Scroll bars that are always visible take their width from the page without a new layout.
    override func tile() {
        let width = contentView.bounds.width
        super.tile()
        if contentView.bounds.width != width { needsLayout = true }
    }
}

@MainActor
private enum RowTableMenuBuilder {
    static func makeItem(_ item: RowTableMenuItem) -> NSMenuItem {
        switch item {
        case .action(let title, let isOn, let isEnabled, let perform):
            let menuItem = ActionItem(title: title, perform: perform)
            menuItem.isEnabled = isEnabled
            menuItem.state = isOn ? .on : .off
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

private extension NSRect {
    /// The part that insets leave free, in a flipped view.
    func inset(by insets: NSEdgeInsets) -> NSRect {
        NSRect(
            x: minX + insets.left, y: minY + insets.top,
            width: width - insets.left - insets.right, height: height - insets.top - insets.bottom
        )
    }
}
