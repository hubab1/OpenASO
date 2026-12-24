import SwiftData
import SwiftUI

/// What a person can do in the cells of a ranking list.
enum KeywordRankingCellAction {
    case toggleTick(Int64)
    case openScreenshot(AppStoreScreenshotDisplayValue, KeywordRankingTableRow)
    case loadScreenshots(KeywordRankingTableRow)
}

/// Everything the cells show that is not part of their row.
struct KeywordRankingCellState: Equatable {
    let keyword: RankedKeyword
    /// Where the ranks of the shown check come from.
    let source: RankingSource?
    let columns: [KeywordRankingColumn]
    let canTickMore: Bool
    let isLoadingPrices: Bool
    /// Apps whose App Store info is being refreshed or waits for it.
    let refreshingIDs: Set<Int64>

    /// Explains the ranks that are not from the App Store's page.
    func note(forRank rank: Int) -> String? {
        guard let source, !source.isFromAppStorePage(rank: rank) else { return nil }
        return RankText.searchServiceNote(for: [keyword.platform])
    }
}

struct KeywordRankingCell: View {
    let column: KeywordRankingColumn
    let row: KeywordRankingTableRow
    let state: KeywordRankingCellState
    let icons: KeywordRankingIcons
    let perform: (KeywordRankingCellAction) -> Void

    var body: some View {
        switch column {
        case .tick:
            TickCell(row: row, canTickMore: state.canTickMore) { perform(.toggleTick(row.id)) }
        case .rank:
            RankCell(rank: row.rank, note: state.note(forRank: row.rank))
        case .app:
            AppCell(
                row: row, keyword: state.keyword, icons: icons, showsScreenshots: state.columns.contains(.screenshots)
            )
        case .screenshots:
            KeywordRankingScreenshotsCell(
                row: row, platform: state.keyword.platform, isRefreshing: state.refreshingIDs.contains(row.id),
                perform: perform
            )
        case .ratings:
            ValueCell(
                text: row.ratingCount.map { $0.formatted(.compact) },
                label: row.ratingCount.map { DisplayText.count($0, "rating") } ?? "Ratings not known",
                help: row.ratingCount.map { DisplayText.count($0, "rating") }
            )
        case .averageRating:
            AverageRatingCell(averageRating: row.averageRating)
        case .price:
            KeywordRankingPriceCell(
                result: row.price, isLoading: state.isLoadingPrices, storefrontCode: state.keyword.storefrontCode
            )
        case .newRatings:
            NewRatingsCell(newRatings: row.newRatings)
        case .localized:
            LocalizedCell(answer: row.countryLanguage)
        case .released:
            ValueCell(
                text: row.releaseDate.map(DisplayText.day),
                label: row.releaseDate.map { "Released \(DisplayText.day($0))" } ?? "Release date not known"
            )
        case .updated:
            ValueCell(
                text: row.updateDate.map { DisplayText.age(of: $0) },
                label: row.updateDate.map { "App updated \(DisplayText.day($0))" } ?? "Last update not known",
                help: row.updateDate.map(DisplayText.day)
            )
        }
    }
}

/// Where the icons of the list come from. Cells of a `RowTable` do not get the environment of the sheet.
@MainActor
struct KeywordRankingIcons {
    let modelContext: ModelContext
    let catalogService: AppCatalogService
    let iconStore: AppIconStore

    func icon(of row: KeywordRankingTableRow, storefrontCode: String) -> AppIconImageView {
        AppIconImageView(
            appStoreID: row.id,
            storefrontCode: storefrontCode,
            preferredIconURLString: row.iconURLString,
            reloadToken: row.revision,
            size: 38,
            cornerRadius: 8,
            modelContext: modelContext,
            appCatalogService: catalogService,
            appIconStore: iconStore
        )
    }
}

private struct TickCell: View {
    let row: KeywordRankingTableRow
    let canTickMore: Bool
    let toggle: () -> Void

    var body: some View {
        Toggle("Compare prices of \(row.name)", isOn: Binding { row.isTicked } set: { _ in toggle() })
            .toggleStyle(.checkbox)
            .labelsHidden()
            .disabled(!row.isTicked && !canTickMore)
            .help(help)
    }

    private var help: String {
        if row.isTicked { return "Leave out of the comparison of prices" }
        return canTickMore
            ? "Compare prices of this app"
            : "You can compare up to \(KeywordRankingAppsModel.maximumTickCount) apps. Untick one first."
    }
}

private struct RankCell: View {
    let rank: Int
    let note: String?

    @Environment(\.backgroundProminence) private var backgroundProminence

    var body: some View {
        HStack(spacing: 4) {
            if rank <= 3, backgroundProminence == .increased {
                RankingBadgeIcon(color: .white)
            } else {
                RankingPositionBadge(rank: rank, hasSnapshot: false)
            }
            Text(rank.formatted())
                .font(.headline.monospacedDigit())
                .lineLimit(1)
                .fixedSize()
                .frame(minWidth: 30, alignment: .trailing)
        }
        .frame(width: 58, alignment: .trailing)
        .readAloud(as: "Rank \(rank)")
        .help(note ?? "")
    }
}

private struct AppCell: View {
    let row: KeywordRankingTableRow
    let keyword: RankedKeyword
    let icons: KeywordRankingIcons
    /// The tall rows of the screenshots view have room for long names, but only a narrow column.
    let showsScreenshots: Bool

    @Environment(\.backgroundProminence) private var backgroundProminence

    var body: some View {
        HStack(spacing: 10) {
            icons.icon(of: row, storefrontCode: keyword.storefrontCode)

            VStack(alignment: .leading, spacing: 2) {
                if showsScreenshots {
                    name.lineLimit(3)
                    row.tag
                    detail.lineLimit(3)
                } else {
                    HStack(spacing: 8) {
                        name.lineLimit(1)
                        row.tag?.fixedSize()
                    }
                    detail.lineLimit(1)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .help("\(row.name)\n\(row.detail)")
        .readAloud(as: [row.name, row.tag?.rawValue, row.detail].compactMap { $0 }.joined(separator: ", "))
    }

    private var name: Text {
        Text(highlighted(row.name)).fontWeight(row.tag == .thisApp ? .semibold : .medium)
    }

    private var detail: some View {
        Text(highlighted(row.detail)).captionText()
    }

    /// Yellow marks can't be read on the selected row.
    private func highlighted(_ text: String) -> AttributedString {
        backgroundProminence == .increased ? AttributedString(text) : text.highlightingMatches(of: keyword.term)
    }
}

private struct ValueCell: View {
    /// Nil when the value is not known.
    let text: String?
    /// What VoiceOver says.
    let label: String
    var help: String?

    var body: some View {
        Text(text ?? DisplayText.missing)
            .monospacedDigit()
            .foregroundStyle(text == nil ? .secondary : .primary)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .help(help ?? "")
            .accessibilityLabel(label)
    }
}

private struct AverageRatingCell: View {
    let averageRating: Double?

    var body: some View {
        HStack(spacing: 4) {
            Text(text ?? DisplayText.missing)
                .monospacedDigit()
                .foregroundStyle(text == nil ? .secondary : .primary)
            if text != nil {
                Image(systemName: "star.fill")
                    .font(.caption)
                    .foregroundStyle(.star)
            }
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .readAloud(as: text.map { "Average rating \($0)" } ?? "Average rating not known")
    }

    private var text: String? {
        averageRating?.formatted(.number.precision(.fractionLength(2)))
    }
}

private struct LocalizedCell: View {
    let answer: CountryLanguageAnswer

    var body: some View {
        Text(answer.text)
            .foregroundStyle(answer.isLocalized == nil ? .secondary : .primary)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .help(answer.explanation)
            .accessibilityLabel(answer.isLocalized == nil ? answer.explanation : "Localized: \(answer.text)")
    }
}

private struct NewRatingsCell: View {
    let newRatings: NewRatings

    var body: some View {
        HStack(spacing: 8) {
            NewRatingBars(bars: newRatings.bars)
                .fill(.secondary)
                .opacity(0.7)
                .frame(width: NewRatingBars.width, height: NewRatingBars.height)
            Text(newRatings.total?.formatted(.compact) ?? DisplayText.missing)
                .monospacedDigit()
                .foregroundStyle(newRatings.total == nil ? .secondary : .primary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .help(newRatings.explanation)
        .readAloud(as: newRatings.explanation)
    }
}

/// One bar for every two days. A flat line stands for days without a new rating, a gap for days without a check.
private struct NewRatingBars: Shape {
    static let width = CGFloat(NewRatings.dayCount / NewRatings.daysPerBar) * 6 - 2.5
    static let height: CGFloat = 24

    let bars: [Double?]

    func path(in rect: CGRect) -> Path {
        let highest = bars.compactMap { $0 }.max() ?? 0
        return Path { path in
            for (index, bar) in bars.enumerated() {
                guard let bar else { continue }
                let height = bar > 0 ? max(4, rect.height * bar / highest) : 2
                path.addRoundedRect(
                    in: CGRect(x: rect.minX + CGFloat(index) * 6, y: rect.maxY - height, width: 3.5, height: height),
                    cornerSize: CGSize(width: 1, height: 1)
                )
            }
        }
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

extension FormatStyle where Self == IntegerFormatStyle<Int> {
    /// "87.6K" or "805".
    static var compact: Self { .number.notation(.compactName).precision(.fractionLength(0 ... 1)) }
}
