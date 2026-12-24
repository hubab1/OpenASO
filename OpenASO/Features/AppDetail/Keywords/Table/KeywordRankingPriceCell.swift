import SwiftUI

struct KeywordRankingPriceCell: View {
    let result: RankedAppPriceResult?
    let isLoading: Bool
    let storefrontCode: String

    var body: some View {
        Text(price ?? (result == nil && isLoading ? "…" : DisplayText.missing))
            .monospacedDigit()
            .foregroundStyle(price == nil ? .secondary : .primary)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .help(explanation)
            .accessibilityLabel(price.map { "Price \($0)" } ?? explanation)
    }

    private var price: String? { result?.value.displayPrice }

    private var explanation: String {
        let country = StorefrontCatalog.country(storefrontCode).name
        guard let result else {
            return isLoading ? "Loading the price" : "The price in \(country) is not known."
        }
        let checked = "Checked \(DisplayText.moment(result.observedAt))."
        return switch result.value {
        case .free: "Free in \(country). \(checked)"
        case .paid(_, _, let currencyCode): "Price in \(country) in \(currencyCode). \(checked)"
        case .unavailable: "Not available in \(country). \(checked)"
        }
    }
}
