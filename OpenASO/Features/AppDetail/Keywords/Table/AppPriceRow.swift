import SwiftUI

/// One app with its price in each country. A click anywhere on it opens its purchases.
struct AppPriceRow: View {
    struct CountryPrice: Equatable {
        let country: String
        let price: AppPricesModel.Price
    }

    let app: KeywordPricingComparisonApp
    let tag: AppTag?
    let prices: [CountryPrice]
    let countryWidth: CGFloat
    /// Whether the purchases are visible.
    let isOpen: Bool
    /// Whether the keyboard is at this row.
    let isHighlighted: Bool
    let model: AppPricesModel
    let toggle: () -> Void

    @State private var isHovered = false

    var body: some View {
        VStack(spacing: 0) {
            Button(action: toggle) {
                cells
                    .padding(.horizontal, PriceColumns.margin)
                    .frame(height: 44)
                    .background(.primary.opacity(isHovered ? 0.04 : 0))
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .focusable(false)
            .onHover { isHovered = $0 }
            .overlay {
                if isHighlighted {
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 3)
                        .padding(2)
                }
            }
            .accessibilityLabel(accessibilityLabel)
            .accessibilityValue(accessibilityValue)
            .accessibilityHint(isOpen ? "Hides the purchases" : "Shows the purchases")

            if isOpen {
                PurchaseList(appStoreID: app.id, countryWidth: countryWidth, model: model)
                    .transition(.opacity)
            }
        }
        .background(tag == .thisApp ? Color.accentColor.opacity(0.09) : .clear)
    }

    private var cells: some View {
        HStack(spacing: 0) {
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.caption)
                .rotationEffect(.degrees(isOpen ? 90 : 0))
                .frame(width: 10)

            HStack(spacing: 4) {
                RankingPositionBadge(rank: app.rank, hasSnapshot: false)
                Text(app.rank.formatted())
                    .font(.headline.monospacedDigit())
                    .frame(minWidth: 30, alignment: .trailing)
            }
            .frame(width: PriceColumns.rankEnd - 10, alignment: .trailing)

            AppIconView(appStoreID: app.id, preferredIconURLString: app.iconURLString, size: 32, cornerRadius: 7)
                // While it loads, VoiceOver would take the whole row for a progress indicator.
                .accessibilityHidden(true)
                .padding(.leading, PriceColumns.iconStart - PriceColumns.rankEnd)
                .padding(.trailing, PriceColumns.nameStart - PriceColumns.iconStart - 32)

            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(app.name)
                        .fontWeight(tag == .thisApp ? .semibold : .medium)
                        .help(app.name)
                    tag.fixedSize()
                }
                Text(app.sellerName)
                    .captionText()
                    .help(app.sellerName)
            }
            .lineLimit(1)
            .padding(.trailing, 12)
            .frame(maxWidth: .infinity, alignment: .leading)

            ForEach(prices, id: \.country) { price in
                PriceCell(price: price)
                    .frame(width: countryWidth, alignment: .trailing)
            }
        }
    }

    private var accessibilityLabel: String {
        [app.name, "rank \(app.rank)", tag?.rawValue].compactMap(\.self).joined(separator: ", ")
    }

    private var accessibilityValue: String {
        let texts = prices.map { "\(StorefrontCatalog.country($0.country).name) \($0.price.text)" }
        return ([isOpen ? "Expanded" : "Collapsed"] + texts).joined(separator: ", ")
    }
}

private extension AppPricesModel.Price {
    var text: String {
        switch self {
        case .loading: "loading"
        case .failed: "Not loaded"
        case .loaded(let result):
            switch result.value {
            // Apple writes "Gratis" or "無料" in other countries.
            case .free: "Free"
            case .paid(_, let displayPrice, _): displayPrice
            case .unavailable: "Not available"
            }
        }
    }
}

private struct PriceCell: View {
    let price: AppPriceRow.CountryPrice

    var body: some View {
        switch price.price {
        case .loading:
            Color.clear
        case .loaded(let result) where result.value != .unavailable:
            Text(price.price.text)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .help("Checked \(DisplayText.moment(result.observedAt))")
        case .loaded:
            Text(price.price.text)
                .captionText()
                .help("Not available in \(CountryNames.inSentence(price.country))")
        case .failed(let problem):
            Text(price.price.text)
                .captionText()
                .help(problem.text.message)
        }
    }
}
