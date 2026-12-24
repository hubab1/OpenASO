import AppKit
import SwiftUI
import Testing
@testable import OpenASO

/// The columns of a table in a window that is not on screen.
@MainActor
struct RowTableColumnTests {
    fileprivate struct Item: Identifiable, Equatable {
        let id: Int
    }

    @Observable
    @MainActor
    fileprivate final class Content {
        var sortOrder: [KeyPathComparator<Item>] = []
        var titles = ["Chart", "Change", "Notes"]
    }

    private struct TestView: View {
        @Bindable var content: Content

        var body: some View {
            RowTable(
                (0..<20).map(Item.init),
                columns: [
                    RowTableColumn("Chart", symbol: "chart.xyaxis.line", min: 24, ideal: 24, max: 24),
                    RowTableColumn("Change", sortedBy: KeyPathComparator(\Item.id, order: .reverse), min: 100, ideal: 300),
                    RowTableColumn("Notes", min: 80, ideal: 300)
                ].filter { content.titles.contains($0.title) },
                selection: nil,
                sortOrder: $content.sortOrder,
                rowHeight: 20,
                cellState: 0,
                perform: { (_: Never) in }
            ) { item, _ in
                ForEach(content.titles, id: \.self) { _ in Text(item.id, format: .number) }
            }
            .shrinkingColumns(spacing: 12)
        }
    }

    private let content = Content()
    private let window = NSWindow(
        contentRect: CGRect(x: 0, y: 0, width: 400, height: 300), styleMask: .titled, backing: .buffered, defer: false
    )

    private func show() throws -> NSTableView {
        func findTable(in view: NSView) -> NSTableView? {
            view as? NSTableView ?? view.subviews.lazy.compactMap(findTable).first
        }
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: TestView(content: content))
        window.layoutIfNeeded()
        return try #require(window.contentView.flatMap(findTable))
    }

    /// How far the last column reaches beyond the page.
    private func hiddenWidth(of table: NSTableView) throws -> CGFloat {
        let page = try #require(table.enclosingScrollView?.contentView)
        return max(0, table.frameOfCell(atColumn: table.numberOfColumns - 1, row: 0).maxX - page.bounds.width)
    }

    @Test
    func columnsShrinkToThePageAndNotBelowTheirSmallestWidth() async throws {
        let table = try show()
        #expect(table.intercellSpacing.width == 12)
        #expect(try hiddenWidth(of: table) == 0)
        #expect(table.tableColumns[0].width == 24)

        window.setContentSize(CGSize(width: 180, height: 300))
        window.layoutIfNeeded()
        #expect(table.tableColumns.map(\.width) == [24, 100, 80])
        #expect(try hiddenWidth(of: table) > 0)

        window.setContentSize(CGSize(width: 400, height: 300))
        window.layoutIfNeeded()
        content.titles = ["Change", "Notes"]
        try await eventually { table.numberOfColumns == 2 }
        #expect(try hiddenWidth(of: table) == 0)
    }

    @Test
    func rowsStayAsWideAsThePage() throws {
        let table = try show()
        let pageWidth = try #require(table.enclosingScrollView?.contentView).bounds.width
        let row = try #require(table.rowView(atRow: 0, makeIfNecessary: true))

        table.setFrameSize(CGSize(width: pageWidth + 17, height: table.frame.height))
        #expect(table.frame.width == pageWidth)

        row.frame.size.width = pageWidth - 40
        table.needsLayout = true
        window.layoutIfNeeded()
        #expect(row.frame.width == pageWidth)
    }

    @Test
    func aSymbolStandsForTheTitleAndKeepsItsName() throws {
        let header = try show().tableColumns[0]
        #expect(header.headerCell.attributedStringValue.containsAttachments)
        #expect(header.headerCell.accessibilityTitle() == "Chart")
        #expect(header.identifier.rawValue == "Chart")
    }

    @Test
    func theFirstClickSortsLikeTheColumn() throws {
        let table = try show()
        let prototype = try #require(table.tableColumns[1].sortDescriptorPrototype)
        #expect(!prototype.ascending)

        table.sortDescriptors = [prototype]
        #expect(content.sortOrder.map(\.order) == [.reverse])
        let secondClick = try #require(prototype.reversedSortDescriptor as? NSSortDescriptor)
        table.sortDescriptors = [secondClick]
        #expect(content.sortOrder.map(\.order) == [.forward])
    }
}
