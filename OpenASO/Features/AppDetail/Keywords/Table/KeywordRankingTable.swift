import SwiftUI

/// What the menu of a ranking list and its keys do with the selected apps.
struct KeywordRankingAppActions {
    typealias Rows = [KeywordRankingTableRow]

    let openInAppStore: (Rows) -> Void
    let track: (Rows) -> Void
    let comparePrices: (Rows) -> Void
    let refreshInfo: (Rows) -> Void
    let copyIDs: (Rows) -> Void
}

/// The list of the apps that rank for a keyword. The table and the screenshots view are the same list with other
/// columns, so the place, the order, the ticks and the selection stay when people switch between them.
struct KeywordRankingTable: View {
    let keyword: RankedKeyword
    /// Where the ranks of the shown check come from.
    let source: RankingSource?
    @Bindable var apps: KeywordRankingAppsModel
    let showsScreenshots: Bool
    let isWide: Bool
    let isLoadingPrices: Bool
    let refreshingIDs: Set<Int64>
    let icons: KeywordRankingIcons
    let actions: KeywordRankingAppActions
    let performInCell: (KeywordRankingCellAction) -> Void

    @AppStorage("keywordRankingHiddenColumns", store: .openASOShared) private var hiddenColumns = HiddenColumns()
    @AppStorage("keywordRankingKeptColumns", store: .openASOShared) private var keptColumns = HiddenColumns()

    var body: some View {
        let columns = availableColumns.filter { choice.shows($0, isWide: isWide) }
        let state = KeywordRankingCellState(
            keyword: keyword, source: source, columns: columns, canTickMore: apps.canTickMore,
            isLoadingPrices: isLoadingPrices, refreshingIDs: refreshingIDs
        )

        RowTable(
            apps.rows,
            columns: columns.map { $0.tableColumn(showsScreenshots: showsScreenshots) },
            selection: $apps.selectedIDs,
            sortOrder: $apps.sortOrder,
            rowHeight: showsScreenshots ? KeywordRankingScreenshotsCell.pictureHeight + 36 : 53,
            // What a search finds is shown from its beginning. Without the search the list is where it was.
            listID: apps.searchText,
            cellState: state,
            menu: KeywordRankingMenu(apps: apps, actions: actions).items(for:),
            perform: performInCell
        ) { row, perform in
            ForEach(columns, id: \.self) { column in
                KeywordRankingCell(column: column, row: row, state: state, icons: icons, perform: perform)
            }
        }
        .onOpen(actions.openInAppStore)
        .onSpace { apps.toggleTicks(of: $0.map(\.id)) }
        .copying(KeywordRankingMenu.copiedText(for:))
        .headerMenu(columnMenu)
        .named("Apps")
        .rowLabel { "Rank \($0.rank), \($0.name)" }
        .scrolls(to: apps.ownAppStoreID)
        .takingFocus()
        .overlay {
            if apps.rows.isEmpty {
                ContentUnavailableView {
                    Label("No Matching Apps", systemImage: "magnifyingglass")
                } description: {
                    Text("No app in this list has “\(apps.searchText)” in its name or subtitle.")
                } actions: {
                    Button("Clear Search") { apps.searchText = "" }
                }
            }
        }
    }

    private var availableColumns: [KeywordRankingColumn] {
        KeywordRankingColumn.available(showsScreenshots: showsScreenshots)
    }

    private var choice: KeywordRankingColumnChoice {
        KeywordRankingColumnChoice(hidden: hiddenColumns, kept: keptColumns)
    }

    private func columnMenu() -> [RowTableMenuItem] {
        availableColumns.filter(\.canBeHidden).map { column in
            .action(column.rawValue, isOn: choice.shows(column, isWide: isWide)) {
                var choice = choice
                choice.toggle(column, isWide: isWide)
                hiddenColumns = choice.hidden
                keptColumns = choice.kept
            }
        }
    }
}

/// The menu that opens with a right-click on one or several apps.
@MainActor
struct KeywordRankingMenu {
    /// Opening more pages at once would flood the browser, and more requests would keep the App Store busy.
    static let maximumAppCount = 10

    let apps: KeywordRankingAppsModel
    let actions: KeywordRankingAppActions

    func items(for rows: [KeywordRankingTableRow]) -> [RowTableMenuItem] {
        guard !rows.isEmpty else { return [] }
        let newApps = rows.filter { !apps.isTracked($0.id) }
        let isShort = rows.count <= Self.maximumAppCount
        return [
            .action("Open in App Store", isEnabled: isShort) { actions.openInAppStore(rows) },
            .action(
                newApps.count > 1 ? "Track \(newApps.count) Apps" : "Track This App", isEnabled: !newApps.isEmpty
            ) { actions.track(newApps) },
            .separator,
            .action("Compare Prices", isEnabled: isShort) { actions.comparePrices(rows) },
            .action("Refresh App Store Info", isEnabled: isShort) { actions.refreshInfo(rows) },
            .separator,
            .action(rows.count > 1 ? "Copy App Store IDs" : "Copy App Store ID") { actions.copyIDs(rows) },
        ]
    }

    /// Rank, name and ID, ready for a spreadsheet.
    static func copiedText(for rows: [KeywordRankingTableRow]) -> String {
        rows.map { "\($0.rank)\t\($0.name)\t\($0.id)" }.joined(separator: "\n")
    }
}
