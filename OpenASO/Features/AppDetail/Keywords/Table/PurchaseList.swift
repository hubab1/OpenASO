import SwiftUI

/// The purchases below an open app, one line for each name with a price below each country.
struct PurchaseList: View {
    let appStoreID: Int64
    let countryWidth: CGFloat
    let model: AppPricesModel

    var body: some View {
        let purchases = model.purchases(of: appStoreID)

        VStack(alignment: .leading, spacing: 0) {
            // They tell why a column of the lines below is empty.
            ForEach(purchases.problems, id: \.reason) { problem in
                message(for: problem)
            }
            ForEach(purchases.lines) { line in
                PurchaseRow(line: line, purchases: purchases, countryWidth: countryWidth)
            }
            if let text = purchases.emptyText {
                Text(text)
                    .foregroundStyle(.caption)
                    .padding(.vertical, 4)
            }
            if let text = purchases.progressText {
                if purchases.isStopped {
                    HStack(spacing: 12) {
                        Text(text)
                            .foregroundStyle(.caption)
                        Button("Load Purchases") { model.loadPurchases(of: appStoreID) }
                            .controlSize(.small)
                    }
                    .padding(.vertical, 4)
                } else {
                    progress(text, countries: purchases.countries)
                }
            }
        }
        .padding(.leading, PriceColumns.margin + PriceColumns.nameStart)
        .padding(.trailing, PriceColumns.margin)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The spinner stands below the country that is loading.
    private func progress(_ text: String, countries: [AppPurchases.Country]) -> some View {
        HStack(spacing: 0) {
            Text(text)
                .foregroundStyle(.caption)
                .frame(maxWidth: .infinity, alignment: .leading)
            ForEach(countries, id: \.code) { country in
                ZStack {
                    if country.status == .loading {
                        ProgressView()
                            .controlSize(.small)
                            .accessibilityLabel("Loading \(StorefrontCatalog.country(country.code).name)")
                    }
                }
                .frame(width: countryWidth, alignment: .trailing)
            }
        }
        .frame(height: 24)
    }

    private func message(for problem: AppPurchases.Problem) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            MessageRow(error: problem.text, action: .tryAgain { model.loadPurchases(of: appStoreID) })
            OpenInAppStoreButton(appStoreID: appStoreID, countries: problem.countries)
        }
        .padding(.vertical, 6)
    }
}

private struct PurchaseRow: View {
    let line: AppPurchases.Line
    let purchases: AppPurchases
    let countryWidth: CGFloat

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            VStack(alignment: .leading, spacing: 1) {
                Text(line.name)
                    .lineLimit(2)
                    .help(line.name)
                if line.isShared {
                    Text("Several purchases share this name")
                        .captionText()
                }
            }
            .padding(.trailing, 12)
            .frame(maxWidth: .infinity, alignment: .leading)

            ForEach(purchases.countries, id: \.code) { country in
                PurchaseCell(cell: purchases.cell(of: line, in: country), country: country.code)
                    .frame(width: countryWidth, alignment: .trailing)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(.isStaticText)
    }

    private var accessibilityLabel: String {
        let prices = purchases.countries.map { country in
            let name = StorefrontCatalog.country(country.code).name
            return switch purchases.cell(of: line, in: country) {
            case .prices(let prices): "\(name) \(prices.joined(separator: " and "))"
            case .notListed: "\(name) not listed"
            case .notSold: "\(name) not available"
            case .unknown: "\(name) not loaded"
            }
        }
        return ([line.name] + prices).joined(separator: ", ")
    }
}

private struct PurchaseCell: View {
    let cell: AppPurchases.Cell
    let country: String

    var body: some View {
        switch cell {
        case .prices(let prices):
            VStack(alignment: .trailing, spacing: 1) {
                ForEach(prices, id: \.self) { price in
                    Text(price)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            .monospacedDigit()
        case .notListed:
            missing("Not listed in \(CountryNames.inSentence(country))")
        case .notSold:
            missing("Not available in \(CountryNames.inSentence(country))")
        case .unknown:
            Text(verbatim: "")
        }
    }

    private func missing(_ reason: String) -> some View {
        Text(DisplayText.missing)
            .foregroundStyle(.caption)
            .help(reason)
    }
}

/// Opens the page that OpenASO couldn't read, so that people can look themselves.
private struct OpenInAppStoreButton: View {
    let appStoreID: Int64
    let countries: [String]

    @Environment(\.openURL) private var openURL

    var body: some View {
        if countries.count == 1 {
            Button("Open in App Store") { open(countries[0]) }
                .controlSize(.small)
        } else {
            Menu("Open in App Store") {
                ForEach(countries, id: \.self) { code in
                    Button(StorefrontCatalog.country(code).title) { open(code) }
                }
            }
            .controlSize(.small)
            .fixedSize()
        }
    }

    private func open(_ country: String) {
        if let url = URL(string: "https://apps.apple.com/\(country)/app/id\(appStoreID)") { openURL(url) }
    }
}
