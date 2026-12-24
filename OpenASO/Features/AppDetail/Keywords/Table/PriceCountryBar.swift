import SwiftUI

/// The compared countries, and the button that opens the purchases of all apps.
struct PriceCountryBar: View {
    let countries: ComparedCountries
    /// How many keywords the open app has in each country. The countries people already use come first in the list.
    let keywordCounts: [String: Int]
    /// Nil when there is nothing to open.
    let allPurchases: AppPricesModel.AllPurchases?
    let add: (String) -> Void
    let remove: (String) -> Void
    let showAll: () -> Void
    let hideAll: () -> Void
    let stop: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            ViewThatFits(in: .horizontal) {
                chips(isCompact: false)
                chips(isCompact: true)
            }
            .layoutPriority(1)

            if countries.canAdd {
                AddCountryButton(
                    excluded: Set(countries.codes),
                    counts: keywordCounts.isEmpty ? nil : CountryCounts(title: "Keywords", values: keywordCounts),
                    add: add
                )
                .fixedSize()
            } else {
                // In a small window, the names of the countries need the room more.
                ViewThatFits(in: .horizontal) {
                    Text("Up to \(ComparedCountries.maximumCount) countries")
                    Text("Up to \(ComparedCountries.maximumCount)")
                }
                .captionText()
            }

            Spacer(minLength: 12)

            if let allPurchases {
                button(for: allPurchases)
                    .fixedSize()
            }
        }
        .padding(.horizontal, PriceColumns.margin)
        .frame(height: 48)
    }

    private func chips(isCompact: Bool) -> some View {
        HStack(spacing: 8) {
            ForEach(countries.codes, id: \.self) { code in
                CountryChip(
                    code: code,
                    isCompact: isCompact,
                    remove: countries.canRemove ? { remove(code) } : nil
                )
            }
        }
    }

    @ViewBuilder
    private func button(for allPurchases: AppPricesModel.AllPurchases) -> some View {
        switch allPurchases {
        case .canShow:
            Button("Show All Purchases", action: showAll)
        case .canHide:
            Button("Hide All Purchases", action: hideAll)
        case .loading(let finished, let total):
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityHidden(true)
                Text("\(finished) of \(DisplayText.count(total, "app"))")
                    .monospacedDigit()
                    .accessibilityLabel("Loading purchases, \(finished) of \(DisplayText.count(total, "app")) finished")
                Button("Stop", action: stop)
                    .help("Stop loading purchases")
            }
        }
    }
}

private struct CountryChip: View {
    let code: String
    let isCompact: Bool
    /// Nil for the only country, which has to stay.
    let remove: (() -> Void)?

    var body: some View {
        let title = "Remove \(StorefrontCatalog.country(code).name)"

        HStack(spacing: 0) {
            CountryLabel(code: code, isCompact: isCompact)
            if let remove {
                Button(title, systemImage: "xmark", action: remove)
                    .labelStyle(.iconOnly)
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.caption)
                    .iconHitArea()
                    .buttonStyle(.plain)
                    .help(title)
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, remove == nil ? 10 : 2)
        .frame(height: 24)
        .background(.primary.opacity(0.07), in: .capsule)
        .fixedSize()
    }
}
