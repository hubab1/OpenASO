import Observation
import SwiftUI

@Observable
@MainActor
final class KeywordRankingPricingModel {
    struct RequestID: Equatable, Hashable {
        let appStoreIDs: [Int64]
        let storefrontCode: String
        let platform: AppPlatform
        let retryToken: Int
    }

    private(set) var pricesByAppStoreID: [Int64: RankedAppPriceResult] = [:]
    private(set) var isLoading = false
    private(set) var errorMessage: String?

    func load(
        request: RequestID,
        using service: RankedAppPricingService
    ) async {
        guard !request.appStoreIDs.isEmpty else {
            pricesByAppStoreID = [:]
            isLoading = false
            errorMessage = nil
            return
        }

        isLoading = true
        errorMessage = nil

        do {
            let results = try await service.prices(
                for: request.appStoreIDs,
                storefrontCode: request.storefrontCode,
                platform: request.platform
            )
            try Task.checkCancellation()
            pricesByAppStoreID = Dictionary(
                uniqueKeysWithValues: results.map { ($0.appStoreID, $0) }
            )
            isLoading = false
        } catch is CancellationError {
            isLoading = false
        } catch {
            errorMessage = error.localizedDescription
            isLoading = false
        }
    }
}

struct KeywordRankingPriceCell: View {
    let result: RankedAppPriceResult?
    let isLoading: Bool
    let storefrontCode: String

    var body: some View {
        Group {
            if let result {
                Text(result.value.displayPrice ?? "—")
                    .foregroundStyle(
                        result.value == .unavailable ? .secondary : .primary
                    )
                    .tooltip(tooltip(for: result))
            } else if isLoading {
                Text("…")
                    .foregroundStyle(.tertiary)
                    .accessibilityLabel("Loading price")
            } else {
                Text("—")
                    .foregroundStyle(.secondary)
                    .tooltip("Price unavailable in \(storefrontCode.uppercased())")
            }
        }
        .font(.body.monospacedDigit())
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func tooltip(for result: RankedAppPriceResult) -> String {
        let storefront = result.storefrontCode.uppercased()
        let date = result.observedAt.formatted(date: .abbreviated, time: .shortened)
        switch result.value {
        case .free:
            return "Free in \(storefront) · checked \(date)"
        case .paid(_, _, let currencyCode):
            return "\(currencyCode) in \(storefront) · checked \(date)"
        case .unavailable:
            return "Not available in \(storefront) · checked \(date)"
        }
    }
}

struct KeywordRankingComparisonSelectionCell: View {
    let isSelected: Bool
    let canSelect: Bool
    let appName: String
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.plain)
        .disabled(!isSelected && !canSelect)
        .help(isSelected ? "Remove \(appName) from comparison" : "Add \(appName) to comparison")
        .accessibilityLabel(
            isSelected ? "Remove \(appName) from pricing comparison" : "Add \(appName) to pricing comparison"
        )
    }
}

struct KeywordPricingComparisonSheet: View {
    @Environment(\.dismiss) private var dismiss

    let keyword: String
    let apps: [KeywordPricingComparisonApp]
    let storefrontCode: String
    let platform: AppPlatform
    let trackedAppStoreID: Int64?

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            AppPricesView(
                apps: apps,
                storefrontCode: storefrontCode,
                platform: platform,
                trackedAppStoreID: trackedAppStoreID
            )
            Divider()
            footer
        }
        .frame(minWidth: 760, idealWidth: 980, minHeight: 480, idealHeight: 640)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Pricing Comparison")
                    .font(.title2.weight(.semibold))
                Text("“\(keyword)” · \(apps.count) ranked apps")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Label("Public App Store prices", systemImage: "storefront")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 18)
    }

    private var footer: some View {
        HStack {
            Text("Prices are storefront-specific and may change. Expand an app for visible purchases.")
                .font(.caption)
                .foregroundStyle(.secondary)

            Spacer()

            Button("Done") {
                dismiss()
            }
            .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
    }
}
