import SwiftUI

/// The page for the Apple Ads Platform API: search popularity, campaigns and own apps.
struct AppleAdsPlatformWorkspaceView: View {
    @Environment(AppServices.self) private var services

    var body: some View {
        AppleAdsPage(model: .model(for: services))
            .navigationTitle("Apple Ads")
    }
}

private struct AppleAdsPage: View {
    @Environment(AppServices.self) private var services

    let model: AppleAdsPlatformWorkspaceModel

    /// The toolbar of a small window has no room for the ad account beside the tabs.
    @State private var isNarrow = false

    var body: some View {
        Group {
            if model.isConnected {
                VStack(spacing: 0) {
                    if isNarrow {
                        AppleAdsAccountRow(model: model, weekText: weekText)
                    }
                    accountMessage
                    tab
                }
                .toolbar {
                    AppleAdsToolbar(model: model, isNarrow: isNarrow)
                }
                .navigationSubtitle(isNarrow ? "" : weekText)
                .focusedSceneValue(\.pageRefresh, PageRefreshAction(isRunning: !model.canRefresh, start: model.refresh))
            } else {
                AppleAdsConnectView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: Bool.self) { $0.size.width < 1_060 } action: { isNarrow = $0 }
        .onChange(of: services.appleAdsCredentialStore.apiCredentials, initial: true) {
            model.connectionDidChange()
        }
        .onChange(of: services.appleAdsCredentialStore.lastAPICheck?.isAccepted) { _, isAccepted in
            if isAccepted == true { model.keyWasAccepted() }
        }
    }

    @ViewBuilder
    private var tab: some View {
        switch model.tab {
        case .popularity: AppleAdsPopularityView(model: model.popularity)
        case .campaigns: AppleAdsCampaignsView(model: model.campaigns)
        case .apps: AppleAdsOwnedAppsView(model: model.apps)
        }
    }

    /// Lists say themselves why they are missing, so this is for tabs that work in spite of it.
    @ViewBuilder
    private var accountMessage: some View {
        if let failure = model.accountsRequest.failure, model.tabRequest.failure == nil {
            AppleAdsFailureRow(failure: failure, tryAgain: model.loadAccounts)
                .padding(.horizontal, 16)
                .padding(.top, 12)
        }
    }

    /// The week of the numbers in the list.
    private var weekText: String {
        guard model.tab == .popularity, let week = model.popularity.report?.latestWeek else { return "" }
        return "Latest week: \(AppleAdsWeek.text(for: week))"
    }
}

/// All that the page shows before there is a key.
private struct AppleAdsConnectView: View {
    @Environment(AppServices.self) private var services
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        ContentUnavailableView {
            Label("Connect the Apple Ads Platform API", systemImage: "megaphone")
        } description: {
            Text("Needed for search popularity and campaigns.")
        } actions: {
            Button("Open Settings…") {
                services.settingsStore.requestSettingsFocus(.platformAPI)
                openSettings()
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
        }
    }
}
