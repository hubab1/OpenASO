import AppKit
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
        var hasThirdColumn = false
    }

    private struct TestView: View {
        @Bindable var content: Content
        let allowsSelection: Bool

        var body: some View {
            RowTable(
                content.ids.map(Item.init),
                columns: [RowTableColumn("Number", sortedBy: KeyPathComparator(\Item.id), min: 50, ideal: 100)]
                    + (content.hasThirdColumn ? [RowTableColumn("Third", min: 50, ideal: 90)] : [])
                    + [RowTableColumn("Text", min: 50, ideal: 100)],
                selection: allowsSelection ? $content.selection : nil,
                sortOrder: $content.sortOrder,
                rowHeight: 20,
                listID: content.listID,
                cellState: content.hasThirdColumn,
                perform: { (_: Never) in }
            ) { item, _ in
                Text(item.id, format: .number)
                if content.hasThirdColumn { Text("Third") }
                Text("Row")
            }
            .environment(\.isCovered, content.isCovered)
        }
    }

    private let content = Content()
    private let window = NSWindow(
        contentRect: CGRect(x: 0, y: 0, width: 400, height: 300), styleMask: .titled, backing: .buffered, defer: false
    )

    /// Shows the table and returns its views.
    private func show(allowsSelection: Bool = true) throws -> (table: NSTableView, scrollView: NSScrollView) {
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: TestView(content: content, allowsSelection: allowsSelection))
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

    @Test
    func rowsCannotBeSelectedWithoutASelection() throws {
        let (table, _) = try show(allowsSelection: false)
        #expect(table.delegate?.tableView?(table, shouldSelectRow: 0) == false)
        #expect(table.selectionHighlightStyle == .none)
    }

    @Test
    func aCoveredTableIsHidden() async throws {
        let (_, scrollView) = try show()
        #expect(!scrollView.isHidden)
        content.isCovered = true
        try await eventually { scrollView.isHidden }
        content.isCovered = false
        try await eventually { !scrollView.isHidden }
    }
}
