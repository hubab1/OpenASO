import SwiftUI

/// The bottom of the sheet: what people can do next, and the buttons.
struct KeywordRankingFooter: View {
    let mode: KeywordRankingViewMode
    let model: KeywordRankingSheetModel
    let comparePrices: () -> Void
    let download: () -> Void

    var body: some View {
        SheetFooter {
            if mode != .prices {
                Button("Download Screenshots…", action: download)
                    .disabled(!model.canDownloadScreenshots)
                    .help("Save the screenshots of the first \(KeywordRankingScreenshotDownload.appCount) apps in a folder")
            }
            CloseButton()
        } leading: {
            Text(hint.text)
                .captionText()
                .fixedSize(horizontal: false, vertical: true)
            if mode != .prices, !model.apps.tickedIDs.isEmpty {
                HStack(spacing: 8) {
                    if model.apps.hasPriceChoice {
                        Button("Compare Prices", action: comparePrices)
                    }
                    Button("Untick All", action: model.apps.removeTicks)
                }
                .controlSize(.small)
                .fixedSize()
            }
        }
    }

    private var hint: KeywordRankingHint {
        let apps = model.apps
        if apps.apps.isEmpty { return .none }
        if mode == .prices { return .prices(apps.priceChoice, areFromToday: model.comparesPricesFromToday) }
        return .list(
            ticked: apps.tickedIDs.count, found: apps.isSearching ? apps.rows.count : nil, of: apps.apps.count
        )
    }
}

/// Tells at the bottom of the sheet what a person can do with the apps, or whose prices these are.
enum KeywordRankingHint: Equatable {
    case none
    /// How many apps are ticked, and how many a search has found. Nil without a search.
    case list(ticked: Int, found: Int?, of: Int)
    case prices(KeywordRankingPriceChoice, areFromToday: Bool)

    var text: String {
        switch self {
        case .none:
            ""
        case .list(let tickCount, nil, _):
            Self.text(tickCount: tickCount)
        case .list(let tickCount, let foundCount?, let appCount):
            "\(foundCount.formatted()) of \(DisplayText.count(appCount, "app")) found."
                + (tickCount == 0 ? "" : " " + Self.text(tickCount: tickCount))
        case .prices(let choice, let areFromToday):
            [
                "App Store prices of \(choice.text)\(areFromToday ? ", checked today" : "").",
                choice.isSuggestion ? "To compare others, tick 2 to \(Self.maximum) apps in the table." : nil,
                "Apple may not list every purchase.",
            ]
            .compactMap { $0 }
            .joined(separator: " ")
        }
    }

    private static let maximum = KeywordRankingAppsModel.maximumTickCount

    private static func text(tickCount: Int) -> String {
        switch tickCount {
        case 0:
            "Tick 2 to \(maximum) apps to compare prices. Right-click an app to open it in the App Store or track it."
        case 1:
            "1 app ticked. Tick at least one more to compare prices."
        case maximum:
            "\(maximum) apps ticked. That is the most you can compare."
        default:
            "\(tickCount) apps ticked."
        }
    }
}

/// The apps that "Prices" compares.
enum KeywordRankingPriceChoice: Equatable {
    case ticked(Int)
    /// Until a person has ticked two apps: the first ones, and by name those that follow further down.
    case suggested(firstCount: Int, others: [String])

    var isSuggestion: Bool {
        if case .suggested = self { true } else { false }
    }

    var text: String {
        switch self {
        case .ticked(let count):
            "the \(count) apps you ticked"
        case .suggested(let count, let others):
            ([count == 1 ? "the first app" : "the first \(count) apps"] + others).englishList
        }
    }
}
