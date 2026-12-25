import AppKit
import os
import SwiftUI
import Testing
@testable import OpenASO

/// The table in a window that is not on screen.
@MainActor
struct RowTableTests {
    fileprivate struct Item: Identifiable, Equatable {
        let id: Int
    }

    @Observable
    @MainActor
    fileprivate final class Content {
        var ids = Array(0..<100)
        var listID = "first"
        var selection: Set<Int> = []
        var sortOrder = [KeyPathComparator(\Item.id)]
        var isCovered = false
        var scrollTarget: Int?
        var hiddenColumns = HiddenColumns()
        var opened: [Int] = []
        var deleted: [Int] = []
        var ticked: [Int] = []
        var rowHeight: CGFloat = 20
        /// Of the text column, which has none in most tests.
        var idealTextWidth: CGFloat = 100
        var minimumTextWidth: CGFloat = 50
        var textFillsWidth = false
        var takesFocus = false
        var hasThirdColumn = false
        var hasControls = false
        var cellState = 0
    }

    /// A cell whose number tests can read.
    private struct NumberCell: NSViewRepresentable {
        let number: Int

        func makeNSView(context: Context) -> NSTextField {
            NSTextField(labelWithString: "")
        }

        func updateNSView(_ field: NSTextField, context: Context) {
            field.integerValue = number
        }
    }

    /// Stands for a button in a cell.
    private struct ControlCell: NSViewRepresentable {
        func makeNSView(context: Context) -> FocusableView { FocusableView() }
        func updateNSView(_ view: FocusableView, context: Context) {}
    }

    private struct TestView: View {
        @Bindable var content: Content
        let allowsSelection: Bool
        var selectsOneRow = false

        var body: some View {
            let cellState = content.cellState

            let table = RowTable(
                content.ids.map(Item.init),
                columns: [
                    RowTableColumn("Number", sortedBy: KeyPathComparator(\Item.id), min: 50, ideal: 100, alignment: .trailing)
                ]
                    + (content.hasThirdColumn ? [RowTableColumn("Third", min: 50, ideal: 90)] : [])
                    + [RowTableColumn(
                        "Text", min: content.minimumTextWidth, ideal: content.idealTextWidth,
                        fillsWidth: content.textFillsWidth
                    )],
                selection: allowsSelection ? $content.selection : nil,
                sortOrder: $content.sortOrder,
                rowHeight: content.rowHeight,
                listID: content.listID,
                cellState: [cellState, content.hasThirdColumn ? 1 : 0],
                perform: { (_: Never) in }
            ) { item, _ in
                Text(item.id, format: .number)
                if content.hasThirdColumn { Text("Third") }
                NumberCell(number: cellState)
                    .background { if content.hasControls { ControlCell() } }
            }
            .onOpen { content.opened = $0.map(\.id) }
            .onDelete { content.deleted = $0.map(\.id) }
            .onSpace { content.ticked = $0.map(\.id) }
            .copying { $0.map { "Row \($0.id)" }.joined(separator: "\n") }
            .headerMenu { $content.hiddenColumns.menuItems(for: ["Number", "Text"]) }
            .rowLabel { "Row \($0.id)" }
            .scrolls(to: content.scrollTarget)
            .takingFocus(content.takesFocus)

            return (selectsOneRow ? table.selectingOneRow() : table)
                .environment(\.isCovered, content.isCovered)
        }
    }

    /// Tables ignore a click in a window that is not in front, and this one never is.
    private final class FrontWindow: NSWindow {
        override var isKeyWindow: Bool { true }
    }

    private final class FocusableView: NSView {
        override var acceptsFirstResponder: Bool { true }
        override var canBecomeKeyView: Bool { true }
    }

    private let content = Content()
    private let window = FrontWindow(
        contentRect: CGRect(x: 0, y: 0, width: 400, height: 300), styleMask: .titled, backing: .buffered, defer: false
    )

    /// Shows the table and returns its views.
    private func show(
        allowsSelection: Bool = true, selectsOneRow: Bool = false
    ) throws -> (table: NSTableView, scrollView: NSScrollView) {
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: TestView(
            content: content, allowsSelection: allowsSelection, selectsOneRow: selectsOneRow
        ))
        window.layoutIfNeeded()
        let table = try #require(window.contentView.flatMap(findTable))
        return (table, try #require(table.enclosingScrollView))
    }

    private func findTable(in view: NSView) -> NSTableView? {
        view as? NSTableView ?? view.subviews.lazy.compactMap(findTable).first
    }

    /// How far the first row is below the lower edge of the header.
    private func offset(of table: NSTableView, in scrollView: NSScrollView) -> CGFloat {
        scrollView.contentView.bounds.minY + scrollView.contentView.contentInsets.top
    }

    /// How far a row is below the lower edge of the header.
    private func distance(ofRow row: Int, in table: NSTableView, _ scrollView: NSScrollView) -> CGFloat {
        table.rect(ofRow: row).minY - offset(of: table, in: scrollView)
    }

    @Test
    func everyListBeginsAtItsTopAndKeepsItsPosition() async throws {
        let (table, scrollView) = try show()
        try await eventually { table.numberOfRows == 100 }
        #expect(offset(of: table, in: scrollView) == 0)

        table.scrollRowToVisible(60)
        let position = scrollView.contentView.bounds.origin
        #expect(offset(of: table, in: scrollView) > 0)

        // The position of the first list is far below the end of this one.
        content.listID = "second"
        content.ids = [200, 201]
        try await eventually { table.numberOfRows == 2 }
        #expect(offset(of: table, in: scrollView) == 0)

        content.listID = "first"
        content.ids = Array(0..<100)
        try await eventually { table.numberOfRows == 100 }
        #expect(scrollView.contentView.bounds.origin == position)

        // The first list gets shorter while the other one is shown.
        content.listID = "second"
        content.ids = Array(200..<290)
        try await eventually { table.numberOfRows == 90 }
        content.listID = "first"
        content.ids = [1, 2]
        try await eventually { table.numberOfRows == 2 }
        #expect(offset(of: table, in: scrollView) == 0)
    }

    @Test(arguments: [0, 3, 30])
    func aScrolledListThatGetsShorterShowsItsRows(count: Int) async throws {
        let (table, scrollView) = try show()
        try await eventually { table.numberOfRows == 100 }
        table.scrollRowToVisible(99)

        content.ids = Array(0..<count)
        try await eventually { table.numberOfRows == count }
        if count == 30 {
            #expect(table.rows(in: table.visibleRect).contains(29))
            #expect(offset(of: table, in: scrollView) > 0)
        } else {
            #expect(offset(of: table, in: scrollView) == 0)
        }

        content.ids = Array(0..<100)
        try await eventually { table.numberOfRows == 100 }
        #expect(table.rows(in: table.visibleRect).length > 0)
    }

    @Test
    func theSelectionFollowsItsRowsAndReportsClicks() async throws {
        let (table, _) = try show()
        content.selection = [3, 5]
        try await eventually { table.selectedRowIndexes == [3, 5] }
        content.ids = Array((0..<100).reversed())
        try await eventually { table.selectedRowIndexes == [94, 96] }

        table.selectRowIndexes([0], byExtendingSelection: false)
        #expect(content.selection == [99])
    }

    @Test
    func aClickOnTheHeaderSortsAndTheSortOrderMovesTheMark() async throws {
        let (table, _) = try show()
        #expect(table.sortDescriptors.map(\.key) == ["Number"])
        #expect(table.tableColumns.map { $0.sortDescriptorPrototype != nil } == [true, false])

        table.sortDescriptors = [NSSortDescriptor(key: "Number", ascending: false)]
        #expect(content.sortOrder.map(\.order) == [.reverse])
        content.sortOrder = [KeyPathComparator(\Item.id)]
        try await eventually { table.sortDescriptors.map(\.ascending) == [true] }
    }

    /// The keyword table only has a device column when an app tracks several.
    @Test
    func aColumnThatComesAndGoesLeavesTheOthersAsAPersonSetThem() async throws {
        let (table, scrollView) = try show()
        table.tableColumns[0].width = table.tableColumns[1].width + 60
        content.hasThirdColumn = true
        try await eventually { table.tableColumns.map(\.title) == ["Number", "Third", "Text"] }
        // AppKit rounds each column to whole pixels on a 1x display. Allow
        // the boundary values as rounding accumulates across successive fits.
        #expect(abs(table.tableColumns[0].width - table.tableColumns[2].width - 60) <= 2)
        try await eventually { table.frame.width <= scrollView.contentView.bounds.width }

        content.hasThirdColumn = false
        try await eventually { table.tableColumns.map(\.title) == ["Number", "Text"] }
        #expect(abs(table.tableColumns[0].width - table.tableColumns[1].width - 60) <= 2)
        try await eventually { table.frame.width <= scrollView.contentView.bounds.width }

        content.hasThirdColumn = true
        try await eventually { table.numberOfColumns == 3 }
        #expect(abs(table.tableColumns[0].width - table.tableColumns[2].width - 60) <= 3)
        try await eventually { table.frame.width <= scrollView.contentView.bounds.width }
    }

    /// The names of apps may be narrower next to their screenshots than in the table.
    @Test
    func aColumnThatStaysGetsTheLimitsOfTheNewList() async throws {
        content.minimumTextWidth = 220
        content.textFillsWidth = true
        let (table, _) = try show()
        #expect(table.tableColumns.last?.minWidth == 220)

        content.minimumTextWidth = 60
        content.hasThirdColumn = true
        try await eventually { table.numberOfColumns == 3 }
        #expect(table.tableColumns.last?.minWidth == 60)
    }

    @Test
    func rowsCannotBeSelectedWithoutASelection() async throws {
        let (table, _) = try show(allowsSelection: false)
        try await eventually { table.numberOfRows == 100 }
        try click(row: 3, of: table)
        #expect(table.selectedRowIndexes.isEmpty)
        #expect(table.selectionHighlightStyle == .none)
    }

    @Test
    func visibleRowsFollowTheCellState() async throws {
        let (table, _) = try show()
        try await eventually { Set(numbers(in: table)) == [0] }

        content.cellState = 1
        try await eventually { Set(numbers(in: table)) == [1] }
        content.cellState = 2
        try await eventually { Set(numbers(in: table)) == [2] }
    }

    private func numbers(in view: NSView) -> [Int] {
        (view as? NSTextField).map { [$0.integerValue] } ?? view.subviews.flatMap(numbers)
    }

    @Test
    func aCoveredTableIsHiddenAndTakesTheFocusAgainWhenItComesBack() async throws {
        content.takesFocus = true
        let (table, scrollView) = try show()
        #expect(!scrollView.isHidden)
        content.isCovered = true
        try await eventually { scrollView.isHidden }
        #expect(window.firstResponder !== table)
        content.isCovered = false
        try await eventually { !scrollView.isHidden }
        #expect(window.firstResponder === table)
    }

    /// For a table with the focus AppKit asks the page for the next view that takes it. On macOS 15 an answer in the
    /// middle of an update never came.
    @Test
    func aCoveredTableHidesOnlyAfterTheUpdateOfItsPage() async throws {
        content.takesFocus = true
        let (table, scrollView) = try show()
        #expect(window.firstResponder === table)

        let caller = OSAllocatedUnfairLock<[String]?>(initialState: nil)
        let observation = scrollView.observe(\.isHidden) { _, _ in caller.withLock { $0 = Thread.callStackSymbols } }
        defer { observation.invalidate() }
        content.isCovered = true
        try await eventually { scrollView.isHidden }
        // Every update of SwiftUI runs in this framework.
        #expect(try !#require(caller.withLock { $0 }).contains { $0.contains("AttributeGraph") })
    }

    @Test
    func theLastOfManyQuickChangesDecidesWhetherTheTableIsHidden() async throws {
        let (_, scrollView) = try show()
        for isCovered in [true, false, true, false] {
            content.isCovered = isCovered
            try await Task.sleep(for: .milliseconds(5))
        }
        try await Task.sleep(for: .milliseconds(100))
        #expect(!scrollView.isHidden)
    }

    @Test
    func noOtherControlGetsTheFocusOfACoveredTable() async throws {
        content.takesFocus = true
        let (table, scrollView) = try show()
        let control = FocusableView(frame: CGRect(x: 0, y: 0, width: 20, height: 20))
        window.contentView?.addSubview(control)
        table.nextKeyView = control

        content.isCovered = true
        try await eventually { scrollView.isHidden }
        #expect(window.firstResponder === window)
        content.isCovered = false
        try await eventually { !scrollView.isHidden }
        #expect(window.firstResponder === table)
    }

    @Test
    func aTableThatIsCoveredFromTheStartWaitsWithTheFocus() async throws {
        content.takesFocus = true
        content.isCovered = true
        let (table, scrollView) = try show()
        #expect(window.firstResponder !== table)
        try await eventually { scrollView.isHidden }
        content.isCovered = false
        try await eventually { !scrollView.isHidden }
        #expect(window.firstResponder === table)
    }

    private func findControl(in view: NSView) -> FocusableView? {
        view as? FocusableView ?? view.subviews.lazy.compactMap(findControl).first
    }

    /// Otherwise AppKit looks for a control in the newly selected row. On macOS 15 this never ended.
    @Test
    func theTableTakesTheFocusFromACellBeforeItSelectsAnotherRow() async throws {
        content.hasControls = true
        let (table, _) = try show()
        let row = try #require(table.rowView(atRow: 2, makeIfNecessary: true))
        window.layoutIfNeeded()
        let control = try #require(findControl(in: row))
        #expect(window.makeFirstResponder(control))

        content.selection = [2, 3]
        try await eventually { table.selectedRowIndexes == [2, 3] }
        #expect(window.firstResponder === control)

        let selectedRows = OSAllocatedUnfairLock<IndexSet?>(initialState: nil)
        let observation = window.observe(\.firstResponder) { _, _ in
            MainActor.assumeIsolated { selectedRows.withLock { [rows = table.selectedRowIndexes] in $0 = rows } }
        }
        defer { observation.invalidate() }
        content.selection = [5]
        try await eventually { table.selectedRowIndexes == [5] }
        #expect(window.firstResponder === table)
        #expect(selectedRows.withLock { $0 } == [2, 3])
    }

    @Test
    func theTableStartsAtItsTargetAndFollowsANewOne() async throws {
        content.scrollTarget = 60
        let (table, scrollView) = try show()
        try await eventually { offset(of: table, in: scrollView) > 0 }
        #expect(table.rows(in: table.visibleRect).contains(60))

        // The last row that fits below the first one.
        let rowsHeight = scrollView.contentView.bounds.height - scrollView.contentView.contentInsets.top
        content.scrollTarget = Int(rowsHeight / 20) - 1
        try await eventually { offset(of: table, in: scrollView) == 0 }

        // The person scrolls away, and other changes leave the position alone.
        table.scrollRowToVisible(90)
        let position = scrollView.contentView.bounds.origin
        content.selection = [1]
        try await eventually { table.selectedRowIndexes == [1] }
        #expect(scrollView.contentView.bounds.origin == position)
    }

    @Test
    func otherRowHeightsKeepTheSelectedRowInItsPlace() async throws {
        let (table, scrollView) = try show()
        content.selection = [40]
        try await eventually { table.selectedRowIndexes == [40] }
        table.scrollRowToVisible(45)
        let distance = distance(ofRow: 40, in: table, scrollView)
        #expect(distance > 0)

        content.rowHeight = 50
        try await eventually { table.rowHeight == 50 }
        #expect(self.distance(ofRow: 40, in: table, scrollView) == distance)

        // The first visible row stays when the selected one is out of sight.
        content.rowHeight = 20
        try await eventually { table.rowHeight == 20 }
        table.scroll(NSPoint(x: 0, y: table.rect(ofRow: 70).minY - scrollView.contentView.contentInsets.top))
        content.rowHeight = 50
        try await eventually { table.rowHeight == 50 }
        #expect(self.distance(ofRow: 70, in: table, scrollView) == 0)
    }

    @Test
    func otherRowHeightsKeepTheBeginningOfTheListWhenTheSelectedRowStillFits() async throws {
        let (table, scrollView) = try show()
        content.selection = [2]
        try await eventually { table.selectedRowIndexes == [2] }

        content.rowHeight = 60
        try await eventually { table.rowHeight == 60 }
        #expect(offset(of: table, in: scrollView) == 0)

        // Now the first rows have to go.
        content.rowHeight = 150
        try await eventually { table.rowHeight == 150 }
        let rowsHeight = scrollView.contentView.bounds.height - scrollView.contentView.contentInsets.top
        #expect(offset(of: table, in: scrollView) > 0)
        #expect(self.distance(ofRow: 2, in: table, scrollView) <= rowsHeight - 150)
    }

    @Test(arguments: [60, 900])
    func aColumnTakesTheWidthThatTheOthersLeave(idealWidth: CGFloat) throws {
        content.textFillsWidth = true
        content.idealTextWidth = idealWidth
        let (table, scrollView) = try show()
        // The margin after the last cell is as wide as the one before the first.
        func freeWidth() -> CGFloat {
            scrollView.contentView.bounds.width
                - table.frameOfCell(atColumn: 1, row: 0).maxX - table.frameOfCell(atColumn: 0, row: 0).minX
        }

        for width: CGFloat in [400, 700, 450] {
            window.setContentSize(CGSize(width: width, height: 300))
            window.layoutIfNeeded()
            #expect(freeWidth() == 0)
            #expect(table.tableColumns[0].width == 100)
        }

        // Scroll bars that are always visible need a part of the width.
        scrollView.scrollerStyle = .overlay
        window.layoutIfNeeded()
        let width = scrollView.contentView.bounds.width
        scrollView.scrollerStyle = .legacy
        window.layoutIfNeeded()
        #expect(scrollView.contentView.bounds.width < width)
        #expect(freeWidth() == 0)
    }

    @Test
    func theTableTakesTheFocusButNotFromAField() throws {
        var table = try show().table
        #expect(window.firstResponder !== table)

        content.takesFocus = true
        table = try show().table
        #expect(window.firstResponder === table)

        let field = NSTextField(string: "meeting notes")
        window.contentView = field
        window.makeFirstResponder(field)
        let editor = try #require(window.firstResponder)
        let page = NSHostingView(rootView: TestView(content: content, allowsSelection: true))
        page.frame = field.bounds
        field.addSubview(page)
        window.layoutIfNeeded()
        #expect(findTable(in: page)?.numberOfRows == 100)
        #expect(window.firstResponder === editor)
    }

    @Test
    func theTableTakesTheFocusFromAControlThatOnlyComesFirst() throws {
        content.takesFocus = true
        let control = FocusableView(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        window.isReleasedWhenClosed = false
        window.contentView = control
        #expect(window.makeFirstResponder(control))
        let page = NSHostingView(rootView: TestView(content: content, allowsSelection: true))
        page.frame = control.bounds
        control.addSubview(page)
        window.layoutIfNeeded()
        #expect(window.firstResponder === findTable(in: page))
    }

    @Test
    func assistiveAppsFindInACellWhatItsRowShowsThere() throws {
        let row = NamedElements(frame: CGRect(x: 0, y: 0, width: 400, height: 20))
        window.contentView = row
        func cell(from start: CGFloat, to end: CGFloat) -> RowTableAccessibilityCell {
            let cell = RowTableAccessibilityCell(content: row)
            cell.frame = CGRect(x: start, y: 0, width: end - start, height: 20)
            row.addSubview(cell)
            return cell
        }
        func names(_ cell: RowTableAccessibilityCell) -> [String?]? {
            cell.accessibilityChildren()?.map { ($0 as? NamedElement)?.name }
        }

        #expect(names(cell(from: 0, to: 100)) == ["Rank 1"])
        #expect(names(cell(from: 110, to: 300)) == ["Otter", "Tracked"])
        #expect(cell(from: 310, to: 400).isEmpty)
        // Clicks go to the row.
        #expect(cell(from: 0, to: 100).hitTest(CGPoint(x: 50, y: 10)) == nil)
    }

    @Test
    func assistiveAppsFindPicturesThatScrollSideways() {
        let strip = Strip(frame: CGRect(x: 100, y: 0, width: 200, height: 20))
        let row = StripRow(frame: CGRect(x: 0, y: 0, width: 400, height: 20))
        row.addSubview(strip)
        window.contentView = row
        let cell = RowTableAccessibilityCell(content: row)
        cell.frame = strip.frame
        row.addSubview(cell)

        // The system would leave out the strip itself, with everything in it.
        #expect(cell.accessibilityChildren()?.map { ($0 as? NamedElement)?.name } == ["iPhone screenshot 1 of 4"])
    }

    private final class StripRow: NSView {
        override func accessibilityChildren() -> [Any]? { subviews.filter { $0 is Strip } }
    }

    private final class Strip: NSScrollView {
        override func accessibilityChildren() -> [Any]? {
            [NamedElement(name: "iPhone screenshot 1 of 4", frame: .zero)]
        }
    }

    /// A row with three elements.
    private final class NamedElements: NSView {
        override func accessibilityChildren() -> [Any]? {
            [("Rank 1", 20), ("Otter", 120), ("Tracked", 200)].map { name, x in
                let frame = convert(CGRect(x: x, y: 5, width: 40, height: 10), to: nil)
                return NamedElement(name: name, frame: window?.convertToScreen(frame) ?? .zero)
            }
        }
    }

    private final class NamedElement: NSObject, NSAccessibilityElementProtocol {
        let name: String
        private let frame: NSRect

        init(name: String, frame: NSRect) {
            self.name = name
            self.frame = frame
        }

        func accessibilityFrame() -> NSRect { frame }
        func accessibilityParent() -> Any? { nil }
    }

    @Test
    func picturesInARowScrollSidewaysAndLeaveTheRestToTheTable() async throws {
        let row = RowTableHostingView(rootView: ScrollView(.horizontal) { Color.clear.frame(width: 1000, height: 100) })
        row.frame = CGRect(x: 0, y: 0, width: 400, height: 100)
        let table = ScrollCounter(frame: row.frame)
        table.addSubview(row)
        window.contentView = table
        window.layoutIfNeeded()
        let strip = try #require(findScrollView(in: row))
        func scroll(_ events: (x: Int, y: Int, phase: Int)...) async throws {
            for event in events {
                try row.scrollWheel(with: scrollEvent(event.x, event.y, phase: event.phase, at: CGPoint(x: 200, y: 50)))
                // SwiftUI needs a moment between two events.
                try await Task.sleep(for: .milliseconds(30))
            }
        }

        try await scroll((0, -10, phase: 0))
        #expect(table.count == 1)
        try await scroll((-10, 0, phase: 0))
        try await eventually { strip.contentView.bounds.minX > 0 }
        #expect(table.count == 1)

        // The fingers touch the trackpad, move and leave it. The beginning decides, also when they go another way later.
        let position = strip.contentView.bounds.minX
        try await scroll((0, 0, phase: 128), (0, -5, phase: 1), (-9, 0, phase: 2), (0, 0, phase: 4))
        #expect(table.count == 5)
        #expect(strip.contentView.bounds.minX == position)
        try await scroll((0, 0, phase: 128), (-5, -1, phase: 1), (0, -9, phase: 2), (-5, 0, phase: 2), (0, 0, phase: 4))
        try await eventually { strip.contentView.bounds.minX > position }
        #expect(table.count == 6)
    }

    private func findScrollView(in view: NSView) -> NSScrollView? {
        view as? NSScrollView ?? view.subviews.lazy.compactMap(findScrollView).first
    }

    /// - Parameter phase: 128 when the fingers touch the trackpad, 1 for the beginning, 2 for a movement, 4 for the end
    ///   and 0 for a mouse wheel.
    private func scrollEvent(_ x: Int, _ y: Int, phase: Int, at point: CGPoint) throws -> NSEvent {
        let event = try #require(CGEvent(
            scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(y), wheel2: Int32(x), wheel3: 0
        ))
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: phase == 0 ? 0 : 1)
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase))
        // An event without a window has its place on the screen, which counts from the top here and from the bottom there.
        event.location = .zero
        let screenHeight = try #require(NSEvent(cgEvent: event)).locationInWindow.y
        event.location = CGPoint(x: point.x, y: screenHeight - point.y)
        return try #require(NSEvent(cgEvent: event))
    }

    /// Counts the events that are left for the table.
    private final class ScrollCounter: NSView {
        var count = 0

        override func scrollWheel(with event: NSEvent) {
            count += 1
        }
    }

    @Test
    func keysAndMenuCommandsUseTheSelectedRows() async throws {
        let (table, _) = try show()
        let copy = NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        #expect(!table.validateUserInterfaceItem(copy))
        try table.keyDown(with: key("\r"))
        #expect(content.opened == [])

        content.selection = [3, 5]
        try await eventually { table.selectedRowIndexes == [3, 5] }
        try table.keyDown(with: key("\r"))
        #expect(content.opened == [3, 5])
        try table.keyDown(with: key("\u{7f}"))
        #expect(content.deleted == [3, 5])
        try table.keyDown(with: key(" "))
        #expect(content.ticked == [3, 5])
        #expect(table.validateUserInterfaceItem(copy))
    }

    @Test
    func aRowThatIsAChoiceCanBeTakenBack() async throws {
        let (table, _) = try show(selectsOneRow: true)
        try await eventually { table.numberOfRows == 100 }
        #expect(!table.allowsMultipleSelection)

        try click(row: 3, of: table)
        #expect(content.selection == [3])
        try click(row: 4, of: table)
        #expect(content.selection == [4])
        try click(row: 4, of: table)
        #expect(content.selection == [])

        // A double-click counts as one click.
        try click(row: 5, of: table)
        try click(row: 5, of: table, count: 2)
        #expect(content.selection == [5])

        try table.keyDown(with: key("\u{1b}"))
        #expect(content.selection == [])
        try table.keyDown(with: key("\u{F701}", code: 125))
        #expect(content.selection == [0])
    }

    @Test
    func aClickOnASelectedRowUsuallyKeepsIt() async throws {
        let (table, _) = try show()
        try await eventually { table.numberOfRows == 100 }
        #expect(table.allowsMultipleSelection)
        try click(row: 3, of: table)
        try click(row: 3, of: table)
        #expect(content.selection == [3])
    }

    /// The table waits for the end of the click itself, so that comes first.
    private func click(row: Int, of table: NSTableView, count: Int = 1) throws {
        let rect = table.rect(ofRow: row)
        let location = table.convert(CGPoint(x: rect.midX, y: rect.midY), to: nil)
        func event(_ type: NSEvent.EventType) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(
                with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: count, pressure: 1
            ))
        }
        NSApplication.shared.postEvent(try event(.leftMouseUp), atStart: false)
        table.mouseDown(with: try event(.leftMouseDown))
    }

    private func key(_ characters: String, code: UInt16 = 0) throws -> NSEvent {
        try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
        ))
    }

    @Test
    func theHeaderMenuSwitchesColumns() throws {
        let (table, _) = try show()
        let menu = try #require(table.headerView?.menu)
        menu.delegate?.menuNeedsUpdate?(menu)
        #expect(menu.items.map(\.title) == ["Number", "Text"])
        #expect(menu.items.map(\.state) == [.on, .on])

        menu.performActionForItem(at: 1)

        #expect(content.hiddenColumns.contains("Text"))
        #expect(HiddenColumns(rawValue: content.hiddenColumns.rawValue) == content.hiddenColumns)
        menu.delegate?.menuNeedsUpdate?(menu)
        #expect(menu.items.map(\.state) == [.on, .off])
    }

    @Test
    func numbersEndBelowTheEndOfTheirTitle() throws {
        let (table, _) = try show()
        #expect(table.tableColumns.map(\.headerCell.alignment) == [.right, .left])
        #expect(table.rowView(atRow: 0, makeIfNecessary: true)?.accessibilityLabel() == "Row 0")
    }
}
