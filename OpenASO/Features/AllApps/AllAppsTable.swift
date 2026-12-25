import SwiftData
import SwiftUI

/// The columns of the table, in their order.
enum AllAppsColumn: String, CaseIterable {
    case app = "App"
    case keyword = "Keyword"
    case country = "Country"
    case rank = "Rank"
    case change = "Change"
    case popularity = "Popularity"
    case checked = "Checked"

    /// Its order is the one of the first click on the title.
    var comparator: KeyPathComparator<AllAppsRow> {
        switch self {
        case .app: KeyPathComparator(\.appSortValue, comparator: .localizedStandard)
        case .keyword: KeyPathComparator(\.keywordSortValue, comparator: .localizedStandard)
        case .country: KeyPathComparator(\.countrySortValue, comparator: .localizedStandard)
        case .rank: KeyPathComparator(\.rankSortValue, comparator: MissingLastComparator<Int>())
        case .change: KeyPathComparator(\.changeSortValue)
        case .popularity:
            KeyPathComparator(\.popularitySortValue, comparator: MissingLastComparator<Int>(), order: .reverse)
        case .checked: KeyPathComparator(\.checkedSortValue, comparator: MissingLastComparator<Date>(), order: .reverse)
        }
    }

    /// The columns only grow, so they start with widths that show the change in the smallest window.
    fileprivate var tableColumn: RowTableColumn<AllAppsRow> {
        switch self {
        case .app: column(min: 120, ideal: 130, max: 360)
        case .keyword: column(min: 120, ideal: 130, max: 420)
        case .country: column(min: 126, ideal: 126, max: 180)
        case .rank: column(min: 64, ideal: 68, max: 104, help: KeywordRankText.columnHelp)
        case .change:
            column(min: 84, ideal: 88, max: 120, help: "Lost keywords come first, then the biggest moves")
        case .popularity: column(min: 92, ideal: 92, max: 112, help: "How often people search for it, from 1 to 100")
        case .checked: column(min: 66, ideal: 66, max: 96, help: "When the rank was last checked")
        }
    }

    private func column(
        min: CGFloat, ideal: CGFloat, max: CGFloat, help: String? = nil
    ) -> RowTableColumn<AllAppsRow> {
        RowTableColumn(rawValue, sortedBy: comparator, min: min, ideal: ideal, max: max, help: help)
    }
}

/// The keywords that moved, of all apps in one list.
struct AllAppsTable: View {
    @Environment(AppServices.self) private var services
    @Environment(\.modelContext) private var modelContext

    @Bindable var model: AllAppsModel
    let page: AllAppsPage
    /// Opens the app with this keyword.
    let open: (AllAppsRow) -> Void

    @State private var sheet: Sheet?

    private enum Sheet: Identifiable {
        case apps(AllAppsRow)
        case history(KeywordWorkspaceRow)

        var id: String {
            switch self {
            case .apps(let row): "apps::\(row.id)"
            case .history(let keyword): "history::\(keyword.id)"
            }
        }
    }

    var body: some View {
        RowTable(
            page.rows,
            columns: AllAppsColumn.allCases.map(\.tableColumn),
            selection: $model.selection,
            sortOrder: $model.sortOrder,
            rowHeight: 38,
            cellState: services.appMetadataRefreshProgressStore.revisionSignature(for: page.apps.map(\.id)),
            menu: menu,
            perform: open
        ) { row, _ in
            ForEach(AllAppsColumn.allCases, id: \.self) { column in
                AllAppsCell(column: column, row: row, services: services, modelContext: modelContext)
            }
        }
        .onOpen { if let row = $0.first { open(row) } }
        .copying(Self.text)
        .named("Keywords")
        .rowLabel { "\($0.keyword.track.term), \($0.app.name)" }
        .onChange(of: page.rows) { _, rows in
            guard !model.selection.isEmpty else { return }
            model.selection.formIntersection(rows.map(\.id))
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .apps(let row): KeywordRankingListSheet(row: row.keyword, trackedAppStoreID: row.app.id)
            case .history(let keyword): KeywordRankingHistorySheet(row: keyword)
            }
        }
    }

    private func menu(for rows: [AllAppsRow]) -> [RowTableMenuItem] {
        guard let first = rows.first else { return [] }
        guard rows.count == 1 else {
            return [.action("Copy Keywords") { copy(rows) }]
        }
        return [
            .action("Open \(DisplayText.shortAppName(first.app.name))") { open(first) },
            .separator,
            .action("Apps in Ranking") { sheet = .apps(first) },
            .action("Ranking History") { showHistory(of: first) },
            .separator,
            .action("Copy Keyword") { copy(rows) }
        ]
    }

    /// The page only has the checks of the chosen period. The history needs all of them.
    private func showHistory(of row: AllAppsRow) {
        Task {
            let workspace = services.keywordWorkspaces.workspace(for: row.app.id)
            if workspace.rows == nil { await workspace.reload() }
            sheet = .history(workspace.rows?.first { $0.id == row.id } ?? row.keyword)
        }
    }

    private func copy(_ rows: [AllAppsRow]) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(Self.text(of: rows), forType: .string)
    }

    /// One keyword per line.
    private static func text(of rows: [AllAppsRow]) -> String {
        rows.map(\.keyword.track.term).joined(separator: "\n")
    }
}

// MARK: - Cells

/// The cells don't get the environment of the page, so they are handed all they need.
private struct AllAppsCell: View {
    let column: AllAppsColumn
    let row: AllAppsRow
    let services: AppServices
    let modelContext: ModelContext

    var body: some View {
        content
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var content: some View {
        switch column {
        case .app:
            AllAppsAppCell(app: row.app, services: services, modelContext: modelContext)
        case .keyword:
            Text(row.keyword.track.term)
                .font(.body.weight(.medium))
                .lineLimit(2)
                // Only long ones can be cut off.
                .help(row.keyword.track.term.count > 24 ? row.keyword.track.term : "")
        case .country:
            AllAppsCountryCell(track: row.keyword.track)
        case .rank:
            AllAppsRankCell(rank: row.rankText)
        case .change:
            AllAppsChangeCell(change: row.changeText)
        case .popularity:
            PopularityBar(value: row.keyword.displayedPopularityScore)
        case .checked:
            CheckedAgeText(date: row.checkedSortValue, prefix: nil)
                .captionText()
        }
    }
}

private struct AllAppsAppCell: View {
    let app: AllAppsApp
    let services: AppServices
    let modelContext: ModelContext

    var body: some View {
        HStack(spacing: 8) {
            AppIconImageView(
                appStoreID: app.id, storefrontCode: nil, preferredIconURLString: app.iconURLString,
                reloadToken: services.appMetadataRefreshProgressStore.revision(for: app.id),
                size: 24, cornerRadius: 6, modelContext: modelContext,
                appCatalogService: services.appCatalogService, appIconStore: services.appIconStore
            )
            .accessibilityHidden(true)
            Text(app.name)
                .help(app.name)
        }
    }
}

private struct AllAppsCountryCell: View {
    let track: KeywordTrackSnapshot

    var body: some View {
        HStack(spacing: 4) {
            CountryLabel(code: track.storefront)
            // Most keywords are for the iPhone, so only the others get a sign.
            if track.platform != .iphone {
                Image(systemName: track.platform.systemImage)
                    .imageScale(.small)
                    .foregroundStyle(.secondary)
            }
        }
        .help(text)
        .readAloud(as: text)
    }

    /// "Canada, iPad"
    private var text: String {
        "\(StorefrontCatalog.country(track.storefront).name), \(track.platform.displayName)"
    }
}

private struct AllAppsRankCell: View {
    @Environment(\.backgroundProminence) private var backgroundProminence

    let rank: KeywordRankText

    var body: some View {
        HStack(spacing: 4) {
            if let place = rank.rank {
                if place <= 3, backgroundProminence == .increased {
                    RankingBadgeIcon(color: .white)
                } else {
                    RankingPositionBadge(rank: place, hasSnapshot: true)
                }
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(rank.text)
                        .font(.headline.monospacedDigit())
                    if rank.isFromSearchService {
                        Text("*").foregroundStyle(.secondary)
                    }
                }
            } else {
                Text(rank.text).captionText()
            }
        }
        .help(rank.help)
        .readAloud(as: rank.spokenText)
    }
}

private struct AllAppsChangeCell: View {
    let change: KeywordChangeText

    var body: some View {
        // "Dropped out, was #22" has two short lines.
        Text(change.text.replacing(", ", with: ",\n"))
            .font(isWord ? .subheadline : .body.weight(.semibold).monospacedDigit())
            .foregroundStyle(change.direction == .up ? .positive : .negative)
            .lineLimit(2)
            .help(change.help)
            .readAloud(as: change.spokenText)
    }

    private var isWord: Bool { change.text.first?.isLetter == true }
}

private extension View {
    /// Makes one text of a cell for VoiceOver.
    func readAloud(as text: String) -> some View {
        accessibilityElement(children: .ignore)
            .accessibilityLabel(text)
            .accessibilityAddTraits(.isStaticText)
    }
}
