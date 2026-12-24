import SwiftUI

struct SidebarMetadataRefreshActivityView: View {
    @Environment(AppServices.self) private var services

    let trackedApps: [TrackedApp]

    var body: some View {
        if let batch = services.appMetadataRefreshProgressStore.batch {
            let (appStoreID, activity): (Int64?, SidebarMetadataRefreshActivity) = switch batch.presentationScope {
            case .trackedApp: (batch.request.appStoreID, .appStoreInformation)
            case .competitors(let ownerAppStoreID): (ownerAppStoreID, .competitors)
            }
            if let trackedApp = trackedApps.first(where: { $0.appStoreID == appStoreID }) {
                SidebarMetadataRefreshProgressView(
                    store: services.appMetadataRefreshProgressStore,
                    appName: trackedApp.name,
                    activity: activity
                )
            }
        }
    }
}

enum SidebarMetadataRefreshActivity: Equatable {
    case appStoreInformation
    case competitors
}

struct SidebarMetadataRefreshProgressView: View {
    let store: AppMetadataRefreshProgressStore
    let appName: String
    let activity: SidebarMetadataRefreshActivity

    @State private var showsDetails = false

    var body: some View {
        if let batch = store.batch {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: statusSymbol)
                        .foregroundStyle(statusTint)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(appName)
                            .font(.callout.weight(.semibold))
                        Text(statusTitle(for: batch))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 4)
                }

                if store.status.isRunning, !batch.storefronts.isEmpty {
                    ProgressView(
                        value: Double(batch.completedStorefrontCount),
                        total: Double(max(batch.storefronts.count, 1))
                    )
                    .controlSize(.small)
                    .accessibilityLabel(progressAccessibilityLabel)
                    .accessibilityValue(
                        "\(batch.completedStorefrontCount) of \(batch.storefronts.count) storefronts complete"
                    )
                }

                if activity == .competitors {
                    HStack(spacing: 8) {
                        Image(systemName: statusSymbol)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(statusTint)
                            .frame(width: 12)
                            .accessibilityHidden(true)

                        Text("Competitors")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        Spacer(minLength: 6)

                        Text(competitorSummary(for: batch))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }

                if let message = batch.message {
                    Label(message, systemImage: "info.circle")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !batch.storefronts.isEmpty {
                    DisclosureGroup("Details", isExpanded: $showsDetails) {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 8) {
                                ForEach(batch.storefronts) { storefront in
                                    storefrontDetail(storefront)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 180)
                        .padding(.top, 6)
                    }
                    .font(.caption)
                }

                controls
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(statusTint.opacity(0.08))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(statusTint.opacity(0.18))
            )
        }
    }

    @ViewBuilder
    private var controls: some View {
        switch store.status {
        case .preparing, .refreshing:
            Button("Cancel") {
                _ = store.cancel()
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Cancel App Store information refresh")

        case .cancelling:
            Label("Stopping…", systemImage: "stop.circle")
                .font(.caption)
                .foregroundStyle(.secondary)

        case .succeeded, .partial, .failed, .cancelled:
            HStack(spacing: 12) {
                Button("Try Again") {
                    _ = store.retry()
                }
                .buttonStyle(.borderless)

                Button("Dismiss") {
                    _ = store.dismiss()
                }
                .buttonStyle(.borderless)
            }

        case .idle:
            EmptyView()
        }
    }

    private func storefrontDetail(
        _ storefront: AppMetadataRefreshProgressStore.StorefrontRow
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: storefrontSymbol(for: storefront.state))
                    .accessibilityHidden(true)
                Text(storefront.storefront.uppercased())
                    .fontWeight(.semibold)
                Text(storefrontStatus(for: storefront.state))
                    .foregroundStyle(.secondary)
            }

            ForEach(storefront.providers) { provider in
                Text("\(providerName(provider.provider)): \(providerStatus(provider.state))")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
