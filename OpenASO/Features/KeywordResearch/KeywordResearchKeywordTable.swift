import SwiftData
import SwiftUI

/// All keywords of the project in one table.
struct KeywordResearchKeywordTable: View {
    @Environment(AppServices.self) private var services
    @Environment(\.modelContext) private var modelContext

    @Bindable var model: KeywordResearchProjectDetailModel
    let apps: [KeywordResearchCopyApp]
    let perform: (KeywordResearchCommand) -> Void

    @State private var isNarrow = false

    private struct CellState: Equatable {
        let tickedIDs: Set<UUID>
        let isNarrow: Bool
        let connectionProblem: String?
    }

    private typealias Row = KeywordResearchKeywordRow

    /// These widths fill the smallest window. In a larger one the table shares
    /// the rest among the columns, up to their largest width.
    private let columns: [RowTableColumn<KeywordResearchKeywordRow>] = [
        RowTableColumn(" ", min: 18, ideal: 18, max: 18, help: "Selected"),
        RowTableColumn("Keyword", sortedBy: Row.byKeyword, min: 154, ideal: 154),
        RowTableColumn("Country", sortedBy: Row.byCountry, min: 66, ideal: 66, max: 190),
        RowTableColumn("Popularity", sortedBy: Row.byPopularity, min: 80, ideal: 80, max: 100),
        RowTableColumn(
            "Top Apps", sortedBy: Row.byFirstApp, min: 144, ideal: 144, max: 160,
            help: "The first five apps in the App Store search"
        ),
        RowTableColumn("Checked", sortedBy: Row.byCheck, min: 100, ideal: 100, max: 120)
    ]

    var body: some View {
        let connectionProblem = connectionProblem
        RowTable(
            model.rows,
            columns: columns,
            selection: $model.selectedIDs,
            sortOrder: $model.sortOrder,
            rowHeight: 46,
            listID: model.project.id,
            cellState: CellState(
                tickedIDs: model.tickedIDs, isNarrow: isNarrow, connectionProblem: connectionProblem
            ),
            menu: menu,
            perform: perform
        ) { row, perform in
            KeywordResearchTickCell(term: row.keyword.term, isTicked: model.tickedIDs.contains(row.id)) {
                perform(.toggleTicks([row.id]))
            }
            KeywordResearchKeywordCell(keyword: row.keyword)
            KeywordResearchCountryCell(keyword: row.keyword, isNarrow: isNarrow)
            KeywordResearchPopularityCell(row: row, connectionProblem: connectionProblem)
            KeywordResearchTopAppsCell(row: row) { perform(.showRankingApps(row.keyword)) }
                // Cells don't inherit these, and the icons need them.
                .environment(services)
                .environment(\.modelContext, modelContext)
            KeywordResearchCheckedCell(row: row) { perform(.refresh([row.id])) }
        }
        .onOpen { rows in
            if let row = rows.first { perform(.showRankingApps(row.keyword)) }
        }
        .onDelete { perform(.removeKeywords(Set($0.map(\.id)))) }
        .onSpace { perform(.toggleTicks(Set($0.map(\.id)))) }
        .copying { $0.map(\.keyword.term).joined(separator: "\n") }
        .named("Keywords")
        .rowLabel { $0.accessibilityLabel(isTicked: model.tickedIDs.contains($0.id)) }
        .onGeometryChange(for: Bool.self) { $0.size.width < 840 } action: { isNarrow = $0 }
    }

    private var connectionProblem: String? {
        if services.hasAppleAdsPopularityConnection { return nil }
        return services.appleAdsWebSessionStore.hasSession
            ? "Your Apple Ads sign-in has expired."
            : "Connect Apple Ads to see popularity."
    }

    private func menu(for rows: [KeywordResearchKeywordRow]) -> [RowTableMenuItem] {
        guard let row = rows.first else { return [] }
        let ids = Set(rows.map(\.id))
        let isSingle = rows.count == 1
        let count = isSingle ? "" : " \(rows.count.formatted()) Keywords"
        var items: [RowTableMenuItem] = [
            .action("Apps in Ranking", isEnabled: isSingle) { perform(.showRankingApps(row.keyword)) },
            .action("Refresh\(count)") { perform(.refresh(ids)) },
            .action("Edit…", isEnabled: isSingle) { perform(.editKeyword(row.keyword)) }
        ]
        if let app = apps.first {
            items.append(.separator)
            items.append(.action("Copy\(count) to \(app.shortName)…") {
                perform(.copyKeywords(ids, appStoreID: app.appStoreID))
            })
            if apps.count > 1 {
                items.append(.submenu("Copy\(count) to Another App") {
                    apps.dropFirst().map { app in
                        .action("\(app.name)…") { perform(.copyKeywords(ids, appStoreID: app.appStoreID)) }
                    }
                })
            }
        } else {
            // The window that opens helps to add an app.
            items.append(.separator)
            items.append(.action("Copy\(count) to App…") { perform(.copyKeywords(ids, appStoreID: nil)) })
        }
        items.append(.separator)
        items.append(.action("Remove\(count)") { perform(.removeKeywords(ids)) })
        return items
    }
}
