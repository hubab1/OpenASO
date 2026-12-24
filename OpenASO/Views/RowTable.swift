import AppKit
import SwiftUI

struct RowTableColumn<Row> {
    enum Alignment {
        case leading
        /// For numbers and dates.
        case trailing
    }

    let title: String
    /// Nil for a column without sorting.
    let comparator: KeyPathComparator<Row>?
    let minWidth: CGFloat
    let idealWidth: CGFloat
    let maxWidth: CGFloat
    let alignment: Alignment
    let help: String?

    /// - Parameters:
    ///   - alignment: Of the title and the cells.
    ///   - help: The tooltip of the title.
    init(
        _ title: String,
        sortedBy comparator: KeyPathComparator<Row>? = nil,
        min minWidth: CGFloat,
        ideal idealWidth: CGFloat,
        max maxWidth: CGFloat = .greatestFiniteMagnitude,
        alignment: Alignment = .leading,
        help: String? = nil
    ) {
        self.title = title
        self.comparator = comparator
        self.minWidth = minWidth
        self.idealWidth = idealWidth
        self.maxWidth = maxWidth
        self.alignment = alignment
        self.help = help
    }
}

extension EnvironmentValues {
    /// Whether another page covers this one. Tables hide then, so that they do
    /// not get keyboard events.
    @Entry var isCovered = false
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
    fileprivate var rowLabel: ((Row) -> String)?
    fileprivate var scrollTarget: Row.ID?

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

    /// What the space bar does with the selected rows, such as ticking them.
    func onSpace(_ action: @escaping ([Row]) -> Void) -> Self {
        var table = self
        table.space = action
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

    /// What VoiceOver calls a row.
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

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let coordinator = context.coordinator
        let scrollView = RowTableScrollView { [weak coordinator] in coordinator?.showScrollTarget() }
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.documentView = context.coordinator.makeTableView()
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        // A hidden table must not lose rows: AppKit then asks the page around it
        // for its VoiceOver elements, and the page waits for this update forever.
        let isCovered = context.environment.isCovered
        if !isCovered { scrollView.isHidden = false }
        context.coordinator.update(to: self)
        if isCovered { scrollView.isHidden = true }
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
        private var isUpdating = false

        private var content: RowTable { source.content }

        init(_ content: RowTable) {
            source = Source(content)
            pendingScrollTarget = content.scrollTarget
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
            if content.menu != nil { tableView.menu = makeMenu() }
            if content.headerMenu != nil { tableView.headerView?.menu = makeMenu() }
            tableView.target = self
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
                fitColumns()
            }
            if oldContent.rowHeight != newContent.rowHeight {
                changeRowHeight(to: newContent.rowHeight)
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
            if oldContent.scrollTarget != newContent.scrollTarget {
                pendingScrollTarget = newContent.scrollTarget
            }
            showScrollTarget()
        }

        /// Puts the row in the middle, as soon as the table has it and has a size.
        func showScrollTarget() {
            guard let pendingScrollTarget,
                  let clipView = tableView.enclosingScrollView?.contentView, clipView.bounds.height > 0,
                  let index = content.rows.firstIndex(where: { $0.id == pendingScrollTarget })
            else { return }
            self.pendingScrollTarget = nil
            tableView.tile()
            let rowsHeight = clipView.bounds.inset(by: clipView.contentInsets).height
            scroll(toRow: index, below: (rowsHeight - tableView.rect(ofRow: index).height) / 2)
        }

        /// Keeps the selected row in its place, or else the first visible one.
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
            scroll(toRow: row, below: max(0, min(distance, visibleArea.height - height)))
        }

        /// - Parameter distance: From the column titles to the row.
        private func scroll(toRow row: Int, below distance: CGFloat) {
            guard let clipView = tableView.enclosingScrollView?.contentView else { return }
            let insets = clipView.contentInsets
            let y = tableView.rect(ofRow: row).minY - distance - insets.top
            let end = tableView.frame.height - clipView.bounds.height + insets.bottom
            tableView.scroll(CGPoint(x: clipView.bounds.minX, y: max(min(y, end), topPosition.y)))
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
                tableColumn.headerToolTip = column.help
                tableColumn.headerCell.alignment = column.alignment == .trailing ? .right : .left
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

/// Adds Return, Delete, the space bar and the commands of the Edit menu.
private final class RowTableView: NSTableView {
    enum Command {
        case open, delete, space, copy
    }

    /// Gives what a command does right now.
    var commands: ((Command) -> (() -> Void)?)?

    override func keyDown(with event: NSEvent) {
        let isPlain = event.modifierFlags.isDisjoint(with: [.command, .option, .control])
        let command: Command? = switch event.charactersIgnoringModifiers {
        case "\r", "\u{3}": .open
        case "\u{7f}", "\u{F728}": .delete
        case " ": .space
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
