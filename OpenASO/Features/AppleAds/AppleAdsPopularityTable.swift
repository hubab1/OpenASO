import AppKit
import SwiftUI

/// One row for each search term with the latest popularity, its trend and its rank.
struct AppleAdsPopularityTable: View {
    @Bindable var model: AppleAdsPopularityModel
    let query: AppleAdsPopularityQuery
    let targets: AppleAdsKeywordTargets

    private enum Action {
        case toggle(AppleAdsPopularityRow.ID)
    }

    var body: some View {
        let selection = model.selection

        RowTable(
            model.rows,
            columns: columns,
            selection: $model.selection,
            sortOrder: $model.sortOrder,
            rowHeight: 44,
            cellState: selection,
            menu: menuItems,
            perform: perform
        ) { row, perform in
            Toggle("Select \(row.term)", isOn: Binding(
                get: { selection.contains(row.id) },
                set: { _ in perform(.toggle(row.id)) }
            ))
            .toggleStyle(.checkbox)
            .labelsHidden()

            Text(row.term)
                .lineLimit(2)
                .help(row.term)

            AppleAdsPopularityCell(row: row)
            AppleAdsTrendCell(row: row)
            AppleAdsGenreRankCell(ranks: row.ranks)
        }
        .copying(AppleAdsPopularityReport.text)
        .named("Search Terms")
        .rowLabel(\.accessibilityText)
    }

    /// The ideal widths fit into the smallest window. The table only makes columns wider by itself.
    private var columns: [RowTableColumn<AppleAdsPopularityRow>] {
        [
            RowTableColumn("", min: 18, ideal: 18, max: 18, help: "Selected"),
            RowTableColumn(
                "Search Term", sortedBy: KeyPathComparator(\.term, comparator: .localizedStandard),
                min: 200, ideal: 200
            ),
            RowTableColumn(
                "Popularity", sortedBy: KeyPathComparator(\.popularity, comparator: MissingLastComparator<Int>()), min: 95, ideal: 95, max: 200,
                help: """
                How often people searched for the term in \(CountryNames.inSentence(query.countryCode)) in the latest week, from 1 to 100. \
                100 is the most popular. Apple Ads shows the same value as 1 to 5.
                The keyword table also goes from 1 to 100, but its value can be a week older or come from \
                the Apple Ads website.
                """
            ),
            RowTableColumn(
                AppleAdsPopularityQuery.title(forWeeks: query.weekCount),
                sortedBy: KeyPathComparator(\.change, comparator: MissingLastComparator<Int>()), min: 110, ideal: 120, max: 260,
                help: """
                The popularity in each week, and how much it changed from the first to the latest one. \
                A gap means that Apple has no data for that week.
                """
            ),
            RowTableColumn(
                "Rank in Genre", sortedBy: KeyPathComparator(\.bestRank, comparator: MissingLastComparator<Int>()), min: 140, ideal: 140,
                help: "The place among the most searched terms of a genre. Apple ranks up to 500 terms for each genre."
            )
        ]
    }

    private func perform(_ action: Action) {
        switch action {
        case .toggle(let id): model.selection.formSymmetricDifference([id])
        }
    }

    private func menuItems(for rows: [AppleAdsPopularityRow]) -> [RowTableMenuItem] {
        guard !rows.isEmpty else { return [] }
        let terms = rows.map(\.term)
        return targets.menuItems(for: terms) + [
            .separator,
            .action("Copy") { NSPasteboard.general.copy(text: AppleAdsPopularityReport.text(for: rows)) },
            .action(rows.count == 1 ? "Copy Search Term" : "Copy Search Terms") {
                NSPasteboard.general.copy(text: terms.joined(separator: "\n"))
            }
        ]
    }
}

private struct AppleAdsPopularityCell: View {
    let row: AppleAdsPopularityRow

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            PopularityBar(value: row.popularity)
            if !row.isLatestWeek {
                Text(AppleAdsWeek.text(for: row.week))
                    .captionText()
                    .lineLimit(1)
            }
        }
        .help(row.isLatestWeek ? "" : "Apple has no data after the week of \(AppleAdsWeek.text(for: row.week)).")
    }
}

private struct AppleAdsTrendCell: View {
    let row: AppleAdsPopularityRow

    var body: some View {
        HStack(spacing: 8) {
            AppleAdsTrendLine(values: row.values)
                .frame(maxWidth: 180)
                .frame(height: 24)
            Text(row.change.map { $0.formatted(.number.sign(strategy: .always(includingZero: false))) } ?? "")
                .monospacedDigit()
                .foregroundStyle(changeStyle)
                .frame(width: 30, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.trendText)
        .help(row.trendText)
    }

    private var changeStyle: AnyShapeStyle {
        switch row.change ?? 0 {
        case 1...: AnyShapeStyle(.positive)
        case ..<0: AnyShapeStyle(.negative)
        default: AnyShapeStyle(.secondary)
        }
    }
}

private struct AppleAdsGenreRankCell: View {
    let ranks: [AppleAdsPopularityRow.GenreRank]

    var body: some View {
        text
            .lineLimit(2)
            .help(ranks.map(\.text).joined(separator: "\n"))
    }

    private var text: Text {
        guard let first = ranks.first else {
            return Text(DisplayText.missing).foregroundStyle(.secondary)
        }
        return ranks.dropFirst().reduce(Self.text(for: first)) { text, rank in
            Text("\(text), \(Self.text(for: rank))")
        }
    }

    private static func text(for rank: AppleAdsPopularityRow.GenreRank) -> Text {
        guard !rank.genre.isEmpty else { return Text(rank.text) }
        return Text("#\(String(rank.rank)) \(Text("in \(rank.genre)").foregroundStyle(.secondary))")
    }
}

extension NSPasteboard {
    func copy(text: String) {
        clearContents()
        setString(text, forType: .string)
    }
}
