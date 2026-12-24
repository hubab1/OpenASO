import SwiftUI

extension SidebarMetadataRefreshProgressView {
    func statusTitle(
        for batch: AppMetadataRefreshProgressStore.Batch
    ) -> String {
        if activity == .competitors {
            return competitorStatusTitle
        }

        switch store.status {
        case .idle:
            return "Ready"
        case .preparing:
            return "Preparing App Store refresh"
        case .refreshing:
            return "Refreshing \(batch.completedStorefrontCount) of \(batch.storefronts.count) storefronts"
        case .cancelling:
            return "Stopping refresh"
        case .succeeded:
            return "Updated: \(completedStorefronts(in: batch))"
        case .partial:
            return "Updated with warnings: \(completedStorefronts(in: batch))"
        case .failed:
            return "App Store information was not updated"
        case .cancelled:
            return "Refresh stopped"
        }
    }

    private var competitorStatusTitle: String {
        switch store.status {
        case .idle:
            return "Ready"
        case .preparing:
            return "Preparing competitor refresh"
        case .refreshing:
            return "Refreshing competitor data"
        case .cancelling:
            return "Stopping competitor refresh"
        case .succeeded:
            return "Competitor data updated"
        case .partial:
            return "Competitor data updated with warnings"
        case .failed:
            return "Competitor data was not updated"
        case .cancelled:
            return "Competitor refresh stopped"
        }
    }

    var progressAccessibilityLabel: String {
        switch activity {
        case .appStoreInformation:
            return "Refreshing App Store information for \(appName)"
        case .competitors:
            return "Refreshing competitor information for \(appName)"
        }
    }

    func competitorSummary(
        for batch: AppMetadataRefreshProgressStore.Batch
    ) -> String {
        switch store.status {
        case .idle:
            return "Ready"
        case .preparing:
            return "Pending"
        case .refreshing:
            return "\(batch.completedStorefrontCount)/\(batch.storefronts.count)"
        case .cancelling:
            return "Stopping"
        case .succeeded:
            return "Updated"
        case .partial:
            return "Warnings"
        case .failed:
            return "Failed"
        case .cancelled:
            return "Stopped"
        }
    }

    private func completedStorefronts(
        in batch: AppMetadataRefreshProgressStore.Batch
    ) -> String {
        let codes = batch.storefronts.compactMap { storefront -> String? in
            guard case .completed(let status) = storefront.state,
                  status != .failed else {
                return nil
            }
            return storefront.storefront.uppercased()
        }
        return codes.isEmpty ? "No storefronts" : codes.joined(separator: ", ")
    }

    var statusSymbol: String {
        switch store.status {
        case .idle, .preparing, .refreshing:
            return "arrow.triangle.2.circlepath"
        case .cancelling, .cancelled:
            return "stop.circle"
        case .succeeded:
            return "checkmark.circle.fill"
        case .partial:
            return "exclamationmark.circle.fill"
        case .failed:
            return "xmark.circle.fill"
        }
    }

    var statusTint: Color {
        switch store.status {
        case .succeeded:
            return .green
        case .partial, .cancelling, .cancelled:
            return .orange
        case .failed:
            return .red
        case .idle, .preparing, .refreshing:
            return .accentColor
        }
    }

    func storefrontSymbol(
        for state: AppMetadataRefreshProgressStore.StorefrontRow.State
    ) -> String {
        switch state {
        case .queued, .notStarted:
            return "circle"
        case .refreshing:
            return "arrow.triangle.2.circlepath"
        case .completed(.succeeded):
            return "checkmark.circle"
        case .completed(.partial):
            return "exclamationmark.circle"
        case .completed(.failed):
            return "xmark.circle"
        case .interruptedOutcomeUnknown:
            return "questionmark.circle"
        }
    }

    func storefrontStatus(
        for state: AppMetadataRefreshProgressStore.StorefrontRow.State
    ) -> String {
        switch state {
        case .queued:
            return "Pending"
        case .refreshing:
            return "Refreshing"
        case .completed(.succeeded):
            return "Updated"
        case .completed(.partial):
            return "Updated with warnings"
        case .completed(.failed):
            return "Not updated"
        case .notStarted:
            return "Not started"
        case .interruptedOutcomeUnknown:
            return AppMetadataRefreshProgressStore.interruptedStorefrontMessage
        }
    }

    func providerName(_ provider: AppMetadataRefreshProvider) -> String {
        switch provider {
        case .iTunesLookup:
            return "iTunes"
        case .appStoreWeb:
            return "App Store web"
        }
    }

    func providerStatus(
        _ state: AppMetadataRefreshProgressStore.ProviderRow.State
    ) -> String {
        switch state {
        case .queued:
            return "Pending"
        case .succeeded:
            return "Updated"
        case .failed(let failure):
            return failure.localizedDescription
        case .notStarted:
            return "Not started"
        case .outcomeUnknownMayHaveCommitted:
            return "Stopped; changes may have been kept"
        }
    }
}
