import SwiftData
import SwiftUI

/// What a person can do in the cells of the keyword table.
enum KeywordTableAction {
    case showApps(KeywordWorkspaceRow)
    case showHistory(KeywordWorkspaceRow)
    case editNotes(KeywordWorkspaceRow)
    case setChart(KeywordTablePresentationRow, isShown: Bool)
    case help(KeywordPopularityNote.Action, KeywordWorkspaceRow)
}

/// Everything the cells show that is not part of their row.
struct KeywordTableCellState: Equatable {
    let columns: [KeywordTableColumn]
    let period: Period
    let popularityAccess: KeywordPopularityAccess
    /// Popularity from before this date is old.
    let freshPopularityDate: Date
    /// Keywords whose check runs or waits.
    let checkingIDs: Set<String>
    let isRefreshing: Bool
}

/// The cells don't get the environment of the page, so they are handed all they need.
struct KeywordTableCell: View {
    let column: KeywordTableColumn
    let tableRow: KeywordTablePresentationRow
    let state: KeywordTableCellState
    let services: AppServices
    let modelContext: ModelContext
    let perform: (KeywordTableAction) -> Void

    var body: some View {
        let row = tableRow.row
        let isChecking = state.checkingIDs.contains(row.id)

        switch column {
        case .chart:
            ChartTickBox(keyword: row.track.term, place: tableRow.chartPlace) { isShown in
                perform(.setChart(tableRow, isShown: isShown))
            }
        case .keyword:
            KeywordCell(term: row.track.term)
        case .country:
            CountryCell(track: row.track)
        case .rank:
            RankCell(rank: KeywordRankText(row, isChecking: isChecking))
        case .change:
            ChangeCell(row: row, change: KeywordChangeText(row, period: state.period)) { perform(.showHistory(row)) }
        case .popularity:
            KeywordPopularityCell(
                row: row,
                note: isChecking ? nil : KeywordPopularityNote(
                    row, access: state.popularityAccess, freshDate: state.freshPopularityDate
                ),
                canRefresh: !state.isRefreshing
            ) { perform(.help($0, row)) }
        case .apps:
            AppsInRankingCell(row: row, services: services, modelContext: modelContext) { perform(.showApps(row)) }
        case .notes:
            NotesCell(track: row.track) { perform(.editNotes(row)) }
        case .checked:
            CheckedCell(date: row.latestSnapshot?.searchedAt, failedCheck: KeywordFailedCheck(row))
        }
    }
}

// MARK: - Cells

private struct ChartTickBox: View {
    let keyword: String
    /// Nil when the keyword is not in the chart.
    let place: Int?
    let show: (Bool) -> Void

    var body: some View {
        Toggle("Show \(keyword) in chart", isOn: Binding { place != nil } set: { show($0) })
            .toggleStyle(ChartTickBoxStyle(color: place.map(KeywordRankingChartPalette.color)))
            .help(place == nil ? "Show in Chart" : "Hide from Chart")
    }
}

/// A tick box in the colour of the line in the chart.
private struct ChartTickBoxStyle: ToggleStyle {
    /// Nil without a tick.
    let color: Color?

    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            ChartTickBoxShape(color: color).iconHitArea()
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
        }
    }
}

private struct ChartTickBoxShape: View {
    let color: Color?

    @Environment(\.backgroundProminence) private var backgroundProminence

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
        ZStack {
            if let color {
                shape.fill(color)
                Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .heavy))
                    .foregroundStyle(ContrastingStyle(color: color))
            }
            // On a selected row, the colour alone can be hard to see.
            if color == nil || backgroundProminence == .increased {
                shape.strokeBorder(.secondary, lineWidth: 1)
            }
        }
        .frame(width: 15, height: 15)
    }
}

/// White, or black on a light colour.
private struct ContrastingStyle: ShapeStyle {
    let color: Color

    func resolve(in environment: EnvironmentValues) -> Color {
        let color = color.resolve(in: environment)
        let luminance = 0.2126 * color.linearRed + 0.7152 * color.linearGreen + 0.0722 * color.linearBlue
        // White has a contrast of 3:1 up to here.
        return luminance > 0.3 ? .black : .white
    }
}

private struct KeywordCell: View {
    let term: String

    var body: some View {
        Text(term)
            .font(.body.weight(.medium))
            .lineLimit(2)
            .frame(maxWidth: .infinity, alignment: .leading)
            // Only long ones can be cut off.
            .help(term.count > 32 ? term : "")
    }
}

private struct CountryCell: View {
    let track: KeywordTrackSnapshot

    var body: some View {
        HStack(spacing: 4) {
            CountryLabel(code: track.storefront, lineLimit: 2)
            // Most keywords are for the iPhone, so only the others get a sign.
            if track.platform != .iphone {
                Image(systemName: track.platform.systemImage)
                    .imageScale(.small)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(text)
        .readAloud(as: text)
    }

    /// "Canada, iPad"
    private var text: String {
        "\(StorefrontCatalog.country(track.storefront).name), \(track.platform.displayName)"
    }
}

private struct RankCell: View {
    let rank: KeywordRankText

    @Environment(\.backgroundProminence) private var backgroundProminence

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
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(rank.help)
        .readAloud(as: rank.spokenText)
    }
}

/// The change with a small line. It opens the ranking history.
private struct ChangeCell: View {
    let row: KeywordWorkspaceRow
    let change: KeywordChangeText
    let open: () -> Void

    var body: some View {
        if row.latestSnapshot == nil {
            Text(change.text)
                .foregroundStyle(.secondary)
                .readAloud(as: change.spokenText)
        } else {
            Button(action: open) {
                HStack(spacing: 6) {
                    // "Dropped out, was #22" has two short lines.
                    Text(change.text.replacing(", ", with: ",\n"))
                        .font(font)
                        .foregroundStyle(change.direction?.style ?? .caption)
                        .frame(minWidth: 34, alignment: .leading)
                        .fixedSize()
                    KeywordTrendSparklineView(row: row)
                        .frame(maxWidth: 56)
                        .frame(height: 20)
                        .accessibilityHidden(true)
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.tableCell)
            .help("\(change.help)\nClick to see the ranking history")
            .accessibilityLabel(change.spokenText)
            .accessibilityHint("Opens Ranking History")
        }
    }

    private var font: Font {
        if change.text == DisplayText.missing { return .body }
        return change.text.first?.isLetter == true ? .subheadline : .body.weight(.semibold).monospacedDigit()
    }
}

private extension KeywordChangeText.Direction {
    var style: StatusStyle { StatusStyle(color: self == .up ? .positive : .negative) }
}

private struct NotesCell: View {
    let track: KeywordTrackSnapshot
    let edit: () -> Void

    var body: some View {
        Button(action: edit) {
            Group {
                if track.notes.isEmpty {
                    Image(systemName: "square.and.pencil")
                        .foregroundStyle(.secondary)
                } else {
                    Text(track.notes)
                        .captionText()
                        .multilineTextAlignment(.leading)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.tableCell)
        .help(track.notes.isEmpty ? "Add Note" : track.notes)
        .accessibilityLabel(track.notes.isEmpty ? "Add note for \(track.term)" : "Edit note for \(track.term)")
        .accessibilityValue(track.notes)
    }
}

private struct CheckedCell: View {
    let date: Date?
    let failedCheck: KeywordFailedCheck?

    var body: some View {
        let note = failedCheck.map { "The last check failed. \($0.reason)" }
        HStack(spacing: 4) {
            if let date {
                CheckedAgeText(date: date, prefix: nil, note: note)
            } else {
                Text(DisplayText.missing)
                    .help(note ?? "")
                    .accessibilityLabel(["Not checked yet", note].compactMap { $0 }.joined(separator: ". "))
            }
            if let note {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.attention)
                    .help(note)
                    .accessibilityHidden(true)
            }
        }
        .captionText()
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private extension View {
    /// Makes one text of a cell for VoiceOver.
    func readAloud(as text: String) -> some View {
        accessibilityElement(children: .ignore)
            .accessibilityLabel(text)
            .accessibilityAddTraits(.isStaticText)
    }
}

// MARK: - Buttons

/// A cell that opens something. It shows that under the pointer.
struct TableCellButtonStyle: ButtonStyle {
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 6)
            .frame(minHeight: 28)
            .background(
                .primary.opacity(configuration.isPressed ? 0.14 : isHovered ? 0.07 : 0), in: .rect(cornerRadius: 6)
            )
            .contentShape(.rect)
            // The content stays below the title of the column.
            .padding(.horizontal, -6)
            .onHover { isHovered = $0 }
    }
}

extension ButtonStyle where Self == TableCellButtonStyle {
    static var tableCell: Self { Self() }
}

#Preview("Keyword Cells") {
    KeywordTableCellsPreview()
}
