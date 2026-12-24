import SwiftData
import SwiftUI

/// The keyword table with everything a person can do in it.
struct KeywordTableView: View {
    @Environment(AppServices.self) private var services
    @Environment(\.modelContext) private var modelContext
    @Environment(\.openSettings) private var openSettings

    let workspace: KeywordWorkspaceModel
    let page: KeywordWorkspacePage
    @Bindable var table: KeywordTableState
    let saveChartKeys: (Set<ExactText>) -> Void

    @State private var sheet: KeywordTableSheet?
    @State private var keywordsPendingDeletion: [KeywordWorkspaceRow] = []
    @State private var actionErrorMessage: String?

    private struct CellState: Equatable {
        let showsPlatforms: Bool
        let requiresAppleAdsReconnect: Bool
    }

    var body: some View {
        let cellState = CellState(
            showsPlatforms: page.showsPlatforms,
            requiresAppleAdsReconnect: !services.hasAppleAdsPopularityConnection
        )

        RowTable(
            page.rows,
            columns: Self.columns(showsPlatforms: page.showsPlatforms),
            selection: $table.selection,
            sortOrder: $table.sortOrder,
            rowHeight: 38,
            listID: workspace.appStoreID,
            cellState: cellState,
            menu: menu,
            perform: perform
        ) { row, perform in
            cells(of: row, state: cellState, perform: perform)
        }
        .overlay {
            if page.rows.isEmpty {
                ContentUnavailableView(
                    "No Matching Keywords",
                    systemImage: "line.3.horizontal.decrease.circle",
                    description: Text("Adjust the search or filters to reveal tracked keywords.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.background)
            }
        }
        .onChange(of: page.rows.map(\.id)) { deselectMissingKeywords() }
        .onChange(of: workspace.pendingDeletions) { deselectMissingKeywords() }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .rankedApps(let row):
                KeywordRankingListSheet(
                    row: row,
                    trackedAppStoreID: workspace.appStoreID,
                    modelContext: modelContext,
                    appCatalogService: services.appCatalogService,
                    appIconStore: services.appIconStore
                )
            case .history(let row):
                KeywordRankingHistorySheet(row: row)
            case .notes(let row):
                KeywordNotesSheet(row: row) { saveNotes($0, of: row) }
            }
        }
        .confirmationDialog(
            keywordsPendingDeletion.count == 1 ? "Delete Keyword?" : "Delete Keywords?",
            isPresented: Binding(
                get: { !keywordsPendingDeletion.isEmpty },
                set: { if !$0 { keywordsPendingDeletion = [] } }
            ),
            titleVisibility: .visible,
            presenting: keywordsPendingDeletion
        ) { keywords in
            Button(Self.deleteTitle(for: keywords), role: .destructive) { delete(keywords) }
        } message: { keywords in
            Text(Self.deleteMessage(for: keywords))
        }
        .alert(
            "Keyword Action Failed",
            isPresented: Binding(
                get: { actionErrorMessage != nil },
                set: { if !$0 { actionErrorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(actionErrorMessage ?? "")
        }
    }

    // MARK: - Columns

    private typealias Column = RowTableColumn<KeywordTablePresentationRow>

    private static func columns(showsPlatforms: Bool) -> [Column] {
        var columns = [
            Column("Keyword", sortedBy: .init(\.keywordSortValue, comparator: .localizedStandard), min: 160, ideal: 230),
            Column("Last updated", sortedBy: .init(\.lastUpdatedSortValue), min: 92, ideal: 112, max: 132),
            Column("Country", sortedBy: .init(\.storefrontSortValue, comparator: .localizedStandard), min: 100, ideal: 148),
            Column("Popularity", sortedBy: .init(\.popularitySortValue), min: 112, ideal: 124, max: 136),
            Column("Position", sortedBy: .init(\.positionSortValue), min: 76, ideal: 88, max: 100),
            Column("Trend", sortedBy: .init(\.trendSortValue), min: 120, ideal: 132, max: 152),
            Column("Apps in Ranking", min: 132, ideal: 220),
            Column("Notes", min: 120, ideal: 180),
            Column("Chart", sortedBy: .init(\.chartSelectionSortValue), min: 56, ideal: 60, max: 68)
        ]
        if showsPlatforms {
            columns.insert(
                Column("Platform", sortedBy: .init(\.platformSortValue), min: 92, ideal: 104, max: 116), at: 3
            )
        }
        return columns
    }

    /// One view for each column.
    @ViewBuilder
    private func cells(
        of tableRow: KeywordTablePresentationRow,
        state: CellState,
        perform: @escaping (KeywordTableAction) -> Void
    ) -> some View {
        let row = tableRow.row
        KeywordCell(row: row)
        KeywordLastUpdatedCell(row: row)
        KeywordStoreCell(row: row)
        if state.showsPlatforms {
            KeywordPlatformCell(platform: row.track.platform)
        }
        KeywordPopularityCell(row: row, requiresAppleAdsReconnect: state.requiresAppleAdsReconnect) {
            perform(.openAppleAdsSettings)
        }
        KeywordPositionCell(row: row)
        KeywordTrendButton(row: row) { perform(.showHistory(row)) }
        AppsInRankingButton(
            row: row,
            trackedAppStoreID: row.track.appStoreID,
            modelContext: modelContext,
            appCatalogService: services.appCatalogService,
            appIconStore: services.appIconStore
        ) {
            perform(.showRankedApps($0))
        }
        KeywordNotesCell(row: row) { perform(.editNotes(row)) }
        ChartSelectionButton(isSelected: tableRow.isSelectedForChart) { isSelected in
            perform(.setChart(row, isSelected: isSelected))
        }
        .frame(maxWidth: .infinity, alignment: .center)
    }

    // MARK: - Actions

    private func perform(_ action: KeywordTableAction) {
        switch action {
        case .showRankedApps(let row):
            sheet = .rankedApps(row)
        case .showHistory(let row):
            // The table only holds the searches of the chosen date range.
            sheet = .history(workspace.rows?.first(where: \.id, isExactly: row.id) ?? row)
        case .editNotes(let row):
            sheet = .notes(row)
        case .setChart(let row, let isSelected):
            let id = ExactText(row.id)
            saveChartKeys(isSelected ? page.chartKeys.union([id]) : page.chartKeys.subtracting([id]))
        case .openAppleAdsSettings:
            services.settingsStore.requestSettingsFocus(.webSession)
            openSettings()
        }
    }

    private func menu(for tableRows: [KeywordTablePresentationRow]) -> [RowTableMenuItem] {
        let keywords = tableRows.map(\.row)
        guard !keywords.isEmpty else {
            return [.action("No Keywords Selected", isEnabled: false) {}]
        }
        return [
            .submenu("Copy to Country") { countryItems(for: keywords) },
            .separator,
            .action(Self.deleteTitle(for: keywords)) { keywordsPendingDeletion = keywords }
        ]
    }

    private func countryItems(for keywords: [KeywordWorkspaceRow]) -> [RowTableMenuItem] {
        let trackedIDs = Set(workspace.rows?.map(\.id) ?? [])
        return StorefrontCatalog.definitions.map { storefront in
            let canCopy = keywords.contains { keyword in
                let copy = Self.copy(of: keyword, storefront: storefront.code)
                return !trackedIDs.contains(copy.trackIdentityKey(appStoreID: workspace.appStoreID))
            }
            return .action(storefront.title, isEnabled: canCopy) { copy(keywords, to: storefront.code) }
        }
    }

    private static func copy(
        of keyword: KeywordWorkspaceRow, storefront: String
    ) -> AddKeywordsQueryResolver.Candidate {
        .init(
            term: keyword.track.term,
            storefront: storefront,
            platform: keyword.track.platform,
            notes: keyword.track.notes
        )
    }

    private func copy(_ keywords: [KeywordWorkspaceRow], to storefront: String) {
        run {
            let copies = keywords.map { Self.copy(of: $0, storefront: storefront) }
            let added = try await services.keywordWorkspaces.add(copies, toApp: workspace.appStoreID)
            if !added.isEmpty { table.selection = Set(added.map(\.id)) }
        }
    }

    private func saveNotes(_ notes: String, of keyword: KeywordWorkspaceRow) {
        run {
            try await services.keywordWorkspaces.setNotes(notes, of: keyword.track)
        }
    }

    private static func deleteTitle(for keywords: [KeywordWorkspaceRow]) -> String {
        keywords.count == 1 ? "Delete Keyword" : "Delete \(keywords.count) Keywords"
    }

    private static func deleteMessage(for keywords: [KeywordWorkspaceRow]) -> String {
        guard let keyword = keywords.first, keywords.count == 1 else {
            return "Delete \(keywords.count) selected keyword tracks from OpenASO."
        }
        let country = keyword.storefront?.name ?? keyword.track.storefront.uppercased()
        return "Delete \"\(keyword.track.term)\" for \(country) from OpenASO."
    }

    private func deselectMissingKeywords() {
        table.selection.formIntersection(workspace.pendingDeletions.union(page.rows.map(\.id)))
    }

    private func delete(_ keywords: [KeywordWorkspaceRow]) {
        let keywordIDs = Set(keywords.map(\.id))
        let chartKeys = page.chartKeys
        saveChartKeys(chartKeys.filter { !keywordIDs.contains($0.value) })
        run {
            do {
                try await services.keywordWorkspaces.delete(keywordIDs, ofApp: workspace.appStoreID)
            } catch {
                saveChartKeys(chartKeys)
                throw error
            }
            services.analyticsService.capture(.keywordDeleted(deleteCount: keywords.count))
        }
    }

    private func run(_ action: @escaping () async throws -> Void) {
        Task {
            do {
                try await action()
            } catch {
                actionErrorMessage = OpenASOError.map(error).localizedDescription
            }
        }
    }
}

private enum KeywordTableAction {
    case showRankedApps(KeywordWorkspaceRow)
    case showHistory(KeywordWorkspaceRow)
    case editNotes(KeywordWorkspaceRow)
    case setChart(KeywordWorkspaceRow, isSelected: Bool)
    case openAppleAdsSettings
}

private enum KeywordTableSheet: Identifiable {
    case rankedApps(KeywordWorkspaceRow)
    case history(KeywordWorkspaceRow)
    case notes(KeywordWorkspaceRow)

    var id: String {
        switch self {
        case .rankedApps(let row): "apps::\(row.id)"
        case .history(let row): "history::\(row.id)"
        case .notes(let row): "notes::\(row.id)"
        }
    }
}

// MARK: - Cells

private struct KeywordPlatformCell: View {
    let platform: AppPlatform

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: platform.keywordTableSystemImage)
                .frame(width: 16, alignment: .center)

            Text(platform.displayName)
        }
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }
}

private struct KeywordTrendButton: View {
    let row: KeywordWorkspaceRow
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            KeywordTrendCell(row: row)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("Show ranking history")
        .accessibilityLabel("Ranking trend for \(row.track.term)")
        .accessibilityValue(row.trendCellAccessibilityValue)
        .accessibilityHint("Opens ranking history.")
    }
}

private struct ChartSelectionButton: View {
    let isSelected: Bool
    let setSelection: (Bool) -> Void

    var body: some View {
        Button {
            setSelection(!isSelected)
        } label: {
            Image(systemName: isSelected ? "checkmark.square" : "square")
                .font(.body)
                .foregroundStyle(isSelected ? .secondary : .tertiary)
                .frame(width: 18, height: 18)
                .frame(width: 34, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(isSelected ? "Hide from chart" : "Show in chart")
        .accessibilityLabel(isSelected ? "Hide from chart" : "Show in chart")
    }
}

private extension AppPlatform {
    var keywordTableSystemImage: String {
        switch self {
        case .iphone:
            return "iphone"
        case .ipad:
            return "ipad"
        case .mac:
            return "macbook"
        }
    }
}

#Preview("Keyword Table") {
    KeywordTablePreview()
}
