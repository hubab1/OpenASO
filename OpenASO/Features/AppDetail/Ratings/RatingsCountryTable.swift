import SwiftUI

/// The countries behind the total. A click on one limits the whole page to it,
/// and all rows stay.
struct RatingsCountryTable: View {
    typealias Row = RatingsOverview.Row

    let rows: [Row]
    let appStoreID: Int64
    let period: Period
    /// Nil for all countries.
    let countryCode: String?
    let choose: (String?) -> Void

    @State private var sortOrder = [Self.byCount(.reverse)]
    /// The country that was chosen here. Its row must not move under the pointer.
    @State private var clickedCode: String?
    @State private var scrollTarget: String?
    @State private var isWide = false

    var body: some View {
        ZStack {
            // macOS 15 does not draw the rows again when a table was empty in between,
            // as it is while the ratings of another app load.
            if rows.isEmpty {
                Color.clear
            } else {
                // The table keeps the widths that its columns began with.
                table.id(isWide)
            }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width >= 520 } action: { isWide = $0 }
        .onChange(of: countryCode) {
            scrollTarget = countryCode == clickedCode ? nil : countryCode
            clickedCode = countryCode
        }
    }

    private var table: some View {
        RowTable(
            rows.sorted(using: sortOrder),
            columns: Self.columns(isWide: isWide),
            selection: Binding {
                countryCode.map { [$0] } ?? []
            } set: { codes in
                clickedCode = codes.first
                choose(codes.first)
            },
            sortOrder: $sortOrder,
            rowHeight: 24,
            listID: appStoreID,
            cellState: period,
            menu: menu,
            perform: { (_: Never) in }
        ) { row, _ in
            CountryLabel(code: row.id)
                .help(row.name)
            Text(row.count?.formatted() ?? DisplayText.missing)
                .monospacedDigit()
                .accessibilityLabel(row.count.map { DisplayText.count($0, "rating") } ?? "Number of ratings not known")
            RatingsChangeCell(row: row, period: period)
            RatingsAverageCell(average: row.average)
            CheckedAgeText(date: row.checkedAt, prefix: nil)
                .captionText()
                .accessibilityLabel("Checked \(DisplayText.moment(row.checkedAt))")
        }
        .selectingOneRow()
        .shrinkingColumns(spacing: 9)
        .copying { $0.map(\.copiedText).joined(separator: "\n") }
        .named("Countries")
        .rowLabel(\.name)
        .scrolls(to: scrollTarget)
    }

    private func menu(for rows: [Row]) -> [RowTableMenuItem] {
        guard let row = rows.first else { return [] }
        var items: [RowTableMenuItem] = []
        if row.id != countryCode {
            items.append(.action("Show Only \(row.name)") { choose(row.id) })
        }
        if countryCode != nil {
            items.append(.action("Show All Countries") { choose(nil) })
        }
        return items + [.separator, .action("Copy") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(row.copiedText, forType: .string)
        }]
    }

    // MARK: Columns

    private static func byCount(_ order: SortOrder) -> KeyPathComparator<Row> {
        KeyPathComparator(\.count, comparator: MissingLastComparator(), order: order)
    }

    /// The countries get the width that the numbers leave. In the narrowest overview that is enough for
    /// "United Kingdom" next to 41,234,567 ratings and a change of 12,345. A wider one also has room for
    /// the arrow behind each title.
    private static func columns(isWide: Bool) -> [RowTableColumn<Row>] {
        func column(
            _ title: String, sortedBy comparator: KeyPathComparator<Row>, width: CGFloat, help: String? = nil
        ) -> RowTableColumn<Row> {
            RowTableColumn(
                title, sortedBy: comparator, min: width, ideal: width, max: width, alignment: .trailing, help: help
            )
        }

        return [
            RowTableColumn(
                "Country", sortedBy: .init(\.name, comparator: .localizedStandard), min: 100, ideal: 126, fillsWidth: true
            ),
            column("Ratings", sortedBy: byCount(.reverse), width: isWide ? 84 : 76),
            column(
                "Change", sortedBy: .init(\.changeOfCount, comparator: MissingLastComparator(), order: .reverse),
                width: isWide ? 78 : 62, help: "Compared with the beginning of the period above"
            ),
            column(
                "Average", sortedBy: .init(\.average, comparator: MissingLastComparator(), order: .reverse),
                width: isWide ? 80 : 66
            ),
            column(
                "Checked", sortedBy: .init(\.checkedAt, order: .reverse),
                width: isWide ? 80 : 64, help: "When OpenASO last looked up this country"
            )
        ]
    }
}

private struct RatingsChangeCell: View {
    let row: RatingsOverview.Row
    let period: Period

    var body: some View {
        switch row.change {
        case .by(let difference) where difference != 0:
            RatingsChangeLabel(difference: difference, text: abs(difference).formatted())
                .fontWeight(.semibold)
                .foregroundStyle(difference > 0 ? .positive : .negative)
                .help(comparison)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(abs(difference).formatted()) \(difference > 0 ? "more" : "fewer") ratings")
        case .by:
            Text(0.formatted())
                .foregroundStyle(.caption)
                .help(comparison)
                .accessibilityLabel("No change")
        case .new:
            Text("New")
                .foregroundStyle(.caption)
                .help("No earlier day to compare with")
        case .notChecked:
            Text(DisplayText.missing)
                .foregroundStyle(.caption)
                .help("Not checked in the \(period.title.lowercased())")
                .accessibilityLabel("Not checked in the \(period.title.lowercased())")
        case nil:
            Text(DisplayText.missing)
                .foregroundStyle(.caption)
                .accessibilityLabel("Change not known")
        }
    }

    private var comparison: String {
        row.comparedWith.map { "Since \(DisplayText.day($0))" } ?? ""
    }
}

/// An arrow and how much a number changed.
struct RatingsChangeLabel: View {
    let difference: Double
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Image(systemName: difference > 0 ? "arrow.up" : "arrow.down")
                .imageScale(.small)
            Text(text)
                .monospacedDigit()
                .lineLimit(1)
        }
    }
}

private struct RatingsAverageCell: View {
    let average: Double?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(average.map(RatingsMetric.averageRating.text) ?? DisplayText.missing)
                .monospacedDigit()
            Image(systemName: "star.fill")
                .imageScale(.small)
                .foregroundStyle(.star)
                .opacity(average == nil ? 0 : 1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(average.map { "Average rating \(RatingsMetric.averageRating.text($0))" } ?? "No average rating")
    }
}

extension RatingsOverview.Row {
    /// For a spreadsheet, in the order of the columns.
    var copiedText: String {
        let change = switch change {
        case .by(let difference): String(Int(difference))
        case .new: "New"
        case .notChecked, nil: ""
        }
        return [
            name,
            count.map(String.init) ?? "",
            change,
            average.map(RatingsMetric.averageRating.text) ?? "",
            DisplayText.moment(checkedAt)
        ].joined(separator: "\t")
    }
}
