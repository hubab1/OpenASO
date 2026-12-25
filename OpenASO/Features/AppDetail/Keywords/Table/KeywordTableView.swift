import AppKit
import SwiftData
import SwiftUI

/// The keyword table with everything a person can do in it.
struct KeywordTableView: View {
    let app: AppDetailRefreshAppSnapshot
    let workspace: KeywordWorkspaceModel
    let page: KeywordWorkspacePage
    @Bindable var table: KeywordTableState
    let period: Period
    let saveChartSelection: (KeywordChartSelection) -> Void

    @Environment(AppServices.self) private var services
    @Environment(AppDetailOptions.self) private var options
    @Environment(AppDetailRefreshModel.self) private var refresh
    @Environment(MainNavigation.self) private var navigation
    @Environment(UndoOffer.self) private var undoOffer
    @Environment(\.modelContext) private var modelContext
    @Environment(\.openSettings) private var openSettings
    @Environment(\.undoManager) private var undoManager

    @AppStorage("keywordTableHiddenColumns", store: .openASOShared) private var hiddenColumns = HiddenColumns()
    @State private var sheet: KeywordTableSheet?
    @State private var deletion: KeywordDeletion?
    @State private var scrollTarget: String?
    @State private var failure: ErrorText?

    private struct Selection: Equatable {
        let appStoreID: Int64
        let keywordIDs: Set<String>
    }

    var body: some View {
        let columns = KeywordTableColumn.visible(without: hiddenColumns)
        let sortsByHiddenColumn = !columns.contains { column in
            table.sortOrder.contains { $0.keyPath == column.comparator?.keyPath }
        }

        rowTable(columns)
            .showsRequestedKeyword(in: workspace, scrollTarget: $scrollTarget)
            .onChange(of: page.rows) {
                guard !table.selection.isEmpty else { return }
                deselectMissingKeywords()
                shareSelection()
            }
            .onChange(of: table.revealsSelection, initial: true) { revealSelection() }
            .onChange(of: workspace.pendingDeletions) { deselectMissingKeywords() }
            // Every app keeps its own selection.
            .onChange(of: Selection(appStoreID: workspace.appStoreID, keywordIDs: table.selection), initial: true) {
                shareSelection()
            }
            .onChange(of: sortsByHiddenColumn, initial: true) {
                if sortsByHiddenColumn { table.sortOrder = KeywordTableColumn.defaultSortOrder }
            }
            .sheet(item: $sheet) { sheet in
                switch sheet {
                case .apps(let row):
                    KeywordRankingListSheet(row: row, trackedAppStoreID: workspace.appStoreID)
                case .history(let row):
                    KeywordRankingHistorySheet(row: row, period: period)
                case .notes(let row):
                    KeywordNotesSheet(row: row) { notes in
                        try await services.keywordWorkspaces.setNotes(notes, of: row.track)
                    }
                }
            }
            .confirmationDialog(
                deletion?.title ?? "", isPresented: $deletion.isPresented, titleVisibility: .visible, presenting: deletion
            ) { deletion in
                Button(deletion.buttonTitle, role: .destructive) { delete(deletion) }
            } message: { deletion in
                Text(deletion.message)
            }
            .alert(failure?.message ?? "", isPresented: $failure.isPresented, presenting: failure) { _ in
                Button("OK") {}
            } message: { failure in
                Text(failure.details ?? "")
            }
    }

    private func rowTable(_ columns: [KeywordTableColumn]) -> some View {
        let today = Calendar.current.startOfDay(for: .now)
        let state = KeywordTableCellState(
            columns: columns,
            period: period,
            popularityAccess: services.keywordPopularityAccess,
            freshPopularityDate: Calendar.current.date(byAdding: .day, value: -7, to: today) ?? today,
            checkingIDs: refresh.checkingKeywordIDs,
            isRefreshing: refresh.isRefreshing
        )

        return RowTable(
            page.rows,
            columns: columns.map(\.tableColumn),
            selection: $table.selection,
            sortOrder: $table.sortOrder,
            rowHeight: 38,
            listID: workspace.appStoreID,
            cellState: state,
            menu: menu,
            perform: perform
        ) { tableRow, perform in
            ForEach(columns, id: \.self) { column in
                KeywordTableCell(
                    column: column, tableRow: tableRow, state: state,
                    services: services, modelContext: modelContext, perform: perform
                )
            }
        }
        .onOpen { rows in
            if let row = rows.first?.row { perform(.showApps(row)) }
        }
        .onDelete { deletion = KeywordDeletion(keywords: $0.map(\.row)) }
        .onSpace(toggleChart)
        .copying(Self.text)
        .headerMenu {
            $hiddenColumns.menuItems(for: KeywordTableColumn.allCases.filter(\.canBeHidden).map(\.rawValue))
        }
        .named("Keywords")
        .rowLabel { "\($0.row.track.term), \($0.countrySortValue)" }
        .scrolls(to: scrollTarget)
        .shrinkingColumns(spacing: KeywordTableColumn.spacing)
    }

    // MARK: - Actions

    /// Lets other pages start with the selected keywords.
    private func shareSelection() {
        let tracks = page.rows.filter { table.selection.contains($0.id) }.map(\.row.track)
        navigation.keywordSelection = .init(tracks.map { ($0.term, $0.storefront) })
    }

    private func perform(_ action: KeywordTableAction) {
        switch action {
        case .showApps(let row):
            sheet = .apps(row)
        case .showHistory(let row):
            // The table only holds the checks of the chosen period.
            sheet = .history(workspace.rows?.first(where: \.id, isExactly: row.id) ?? row)
        case .editNotes(let row):
            sheet = .notes(row)
        case .setChart(let row, let isShown):
            changeChart { isShown ? $0.insert(row.id) : $0.remove(row.id) }
        case .help(.refresh, let row):
            refresh([row])
        case .help(.reconnect, _), .help(.openSettings, _):
            services.settingsStore.requestSettingsFocus(
                services.keywordPopularityAccess == .refused ? .platformAPI : .webSession
            )
            openSettings()
        }
    }

    private func menu(for tableRows: [KeywordTablePresentationRow]) -> [RowTableMenuItem] {
        let rows = tableRows.map(\.row)
        guard let first = rows.first else { return [] }
        let isSingle = rows.count == 1
        let deletion = KeywordDeletion(keywords: rows)

        let sheets: [RowTableMenuItem] = [
            .action("Apps in Ranking") { perform(.showApps(first)) },
            .action("Ranking History") { perform(.showHistory(first)) },
            .action("Notes…") { perform(.editNotes(first)) },
            .separator
        ]
        return (isSingle ? sheets : []) + [
            .action(
                isSingle ? "Refresh" : "Refresh \(rows.count.formatted()) Keywords", isEnabled: !refresh.isRefreshing
            ) { refresh(rows) },
            .action(isSingle ? "Show Only This in Chart" : "Show Only These in Chart") {
                saveChartSelection(KeywordChartSelection(places: rows.map(\.id)))
            },
            .action(isSingle ? "Copy Keyword" : "Copy Keywords") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(Self.text(of: tableRows), forType: .string)
            },
            .submenu("Copy to Country") { countryItems(for: rows) },
            .separator,
            .action("\(deletion.buttonTitle)…") { self.deletion = deletion }
        ]
    }

    /// One keyword per line.
    private static func text(of rows: [KeywordTablePresentationRow]) -> String {
        rows.map(\.row.track.term).joined(separator: "\n")
    }

    private func refresh(_ rows: [KeywordWorkspaceRow]) {
        refresh.start(
            .keywords(Set(rows.map(\.id))), appStoreID: workspace.appStoreID, workspace: .keywords, services: services
        )
    }

    /// Runs in the background and tells when it did not work.
    private func run(_ failureMessage: String, _ action: @escaping () async throws -> Void) {
        Task {
            do {
                try await action()
            } catch {
                failure = ErrorText(failureMessage, details: ErrorText(error).message)
            }
        }
    }

    // MARK: - Chart

    /// Ticks all rows, or none when they all have a tick.
    private func toggleChart(_ rows: [KeywordTablePresentationRow]) {
        let isShown = rows.contains { $0.chartPlace == nil }
        changeChart { selection in
            for row in rows {
                isShown ? selection.insert(row.id) : selection.remove(row.id)
            }
        }
    }

    private func changeChart(_ change: (inout KeywordChartSelection) -> Void) {
        var selection = page.chartSelection
        // Deleted keywords keep their place as long as they can come back.
        if undoOffer.message == nil, let rows = workspace.rows {
            let ids = Set(rows.map { ExactText($0.id) })
            for id in selection.placesByKeyword.keys where !ids.contains(id) { selection.remove(id.value) }
        }
        change(&selection)
        saveChartSelection(selection)
    }

    // MARK: - Copying to a country

    /// The countries that the app already uses come first.
    private func countryItems(for rows: [KeywordWorkspaceRow]) -> [RowTableMenuItem] {
        let allRows = workspace.rows ?? []
        let trackedIDs = Set(allRows.map(\.id))
        let countries = CountrySections(counts: allRows.reduce(into: [:]) { $0[$1.track.storefront, default: 0] += 1 })

        func items(for countries: [StorefrontDefinition]) -> [RowTableMenuItem] {
            countries.map { country in
                let copies = KeywordCopies(of: rows, to: country.code)
                let hasNewKeywords = copies.hasNewKeywords(for: workspace.appStoreID, trackedIDs: trackedIDs)
                return .action(country.title, isOn: !hasNewKeywords, isEnabled: hasNewKeywords) { add(copies) }
            }
        }
        return items(for: countries.used) + [.separator] + items(for: countries.others)
    }

    private func add(_ copies: KeywordCopies) {
        run("The keywords could not be copied.") {
            let added = try await services.keywordWorkspaces.add(copies.keywords, toApp: workspace.appStoreID)
            refresh.check(added, of: app, services: services)
            let message = copies.message(addedCount: added.count)
            guard !added.isEmpty else {
                undoOffer.tell(message)
                return
            }
            // The table only scrolls when this changes.
            scrollTarget = nil
            undoOffer.tell(message, actionTitle: "Show") { show(added.map(\.id), in: copies.storefront) }
        }
    }

    /// Chooses the country and selects these keywords, also when another app was opened meanwhile.
    private func show(_ ids: [String], in storefront: String) {
        if navigation.page != .app || navigation.selectedApp?.appStoreID != workspace.appStoreID {
            navigation.openApp(withID: workspace.appStoreID)
        }
        options.workspaceView = .keywords
        options.storefrontCode = storefront
        let page = workspace.page(for: KeywordWorkspaceOptions(
            storefront: options.storefront, searchText: options.searchText, state: options.keywordState
        ))
        if !Set(ids).isSubset(of: page.rows.map(\.id)) {
            options.clearKeywordFilters()
        }
        table.selection = Set(ids)
        scrollTarget = ids.first
    }

    /// Scrolls to the first of the keywords that "Add Keywords" has just selected.
    private func revealSelection() {
        guard table.revealsSelection else { return }
        table.revealsSelection = false
        scrollTarget = page.rows.first { table.selection.contains($0.id) }?.id
    }

    // MARK: - Deleting

    /// Keywords whose deletion can still fail stay selected.
    private func deselectMissingKeywords() {
        table.selection.formIntersection(workspace.pendingDeletions.union(page.rows.map(\.id)))
    }

    private func delete(_ deletion: KeywordDeletion) {
        let store = services.keywordWorkspaces
        let selection = table.selection
        let task = Task { try await store.delete(deletion.ids, ofApp: workspace.appStoreID) }

        undoOffer.show(deletion.doneText, undoManager: undoManager) {
            run("The keywords could not be restored.") {
                _ = await task.result
                try await store.restore(deletion.keywords, ofApp: workspace.appStoreID)
                table.selection = selection
            }
        }
        run("The keywords could not be deleted.") {
            do {
                try await task.value
            } catch {
                undoOffer.close()
                throw error
            }
            services.analyticsService.capture(.keywordDeleted(deleteCount: deletion.keywords.count))
        }
    }
}

private enum KeywordTableSheet: Identifiable {
    case apps(KeywordWorkspaceRow)
    case history(KeywordWorkspaceRow)
    case notes(KeywordWorkspaceRow)

    var id: String {
        switch self {
        case .apps(let row): "apps::\(row.id)"
        case .history(let row): "history::\(row.id)"
        case .notes(let row): "notes::\(row.id)"
        }
    }
}

private extension Optional {
    /// For dialogs that show while there is a value.
    var isPresented: Bool {
        get { self != nil }
        set { if !newValue { self = nil } }
    }
}

#Preview("Keyword Table") {
    KeywordTablePreview()
}
