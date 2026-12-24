import SwiftUI

/// The connection to Apple Ads, which popularity comes from: with a key or with a sign-in.
struct AppleAdsSettingsTab: View {
    @Environment(AppServices.self) private var services

    let key: AppleAdsKeyForm
    let webAccess: AppleAdsWebAccess
    @Binding var requestedPlace: AppleAdsSettingsFocusSection?

    @State private var showsWebAccess = false
    @State private var lacksPopularity = false

    static let guideURL = URL(string: "https://openaso.thirdtechapps.com/docs/guides/apple-ads")!

    private enum Place {
        case top
        case webAccess
    }

    var body: some View {
        ScrollViewReader { proxy in
            SettingsPage {
                Section {
                    statusRows
                    if source == .none {
                        SettingsStatusRow(AppleAdsSettingsStatus.paymentNote(isConnected: false))
                    } else if lacksPopularity {
                        SettingsStatusRow(AppleAdsSettingsStatus.paymentNote(isConnected: true)) { guideLink }
                    }
                }
                .id(Place.top)

                AppleAdsKeySection(key: key, showsSteps: source == .none)

                AppleAdsWebAccessSection(
                    access: webAccess,
                    hasKey: source == .key,
                    showsStatus: source != .webAccess,
                    isExpanded: $showsWebAccess
                )
                .id(Place.webAccess)
            }
            .onChange(of: requestedPlace, initial: true) {
                guard let place = requestedPlace, place.tab == .appleAds else { return }
                requestedPlace = nil
                // Only a key puts the sign-in below the fold. Without one, both ways or the sign-in come first.
                let isBelow = place == .webSession && source == .key
                if isBelow { showsWebAccess = true }
                withAnimation { proxy.scrollTo(isBelow ? Place.webAccess : .top, anchor: .top) }
            }
        }
        .onAppear {
            webAccess.load(from: services)
            // An expired sign-in needs a person. Without a key it is in the first row already.
            if source == .key, webAccess.state == .expiredSession { showsWebAccess = true }
        }
        .task(id: PopularityQuestion(
            revision: services.backgroundModelStoreRevision, connectedAt: connectedAt
        )) {
            await findOutWhetherPopularityIsMissing()
        }
    }

    private var source: AppleAdsSettingsStatus.Source {
        AppleAdsSettingsStatus.source(
            hasKey: services.appleAdsCredentialStore.hasCompleteAPICredentials,
            hasSession: services.appleAdsWebSessionStore.hasSession
        )
    }

    @ViewBuilder private var statusRows: some View {
        switch source {
        case .key:
            let store = services.appleAdsCredentialStore
            SettingsStatusRow(AppleAdsSettingsStatus.key(
                check: store.lastAPICheck,
                isChecking: key.isChecking && !key.isReplacing,
                accountName: store.selectedAdAccountName,
                usesWebAccess: webAccess.state.isConnected
            )) {
                Button(store.lastAPICheck == nil ? "Check" : "Check Again") {
                    Task { await key.checkSavedKey(using: services) }
                }
                .disabled(key.isChecking)
            }
            if let problem = key.problem, !key.isReplacing {
                MessageRow(error: problem, close: { key.showProblem(nil) })
            }
        case .webAccess:
            AppleAdsWebAccessStatusRows(access: webAccess, hasKey: false)
        case .none:
            SettingsStatusRow(AppleAdsSettingsStatus.notConnected) { guideLink }
        }
    }

    private var guideLink: some View {
        Link("Read the Guide", destination: Self.guideURL)
    }

    /// When Apple last confirmed the connection. Older failures say nothing about it.
    private var connectedAt: Date? {
        switch source {
        case .key:
            let check = services.appleAdsCredentialStore.lastAPICheck
            return check?.isAccepted == true ? check?.date : nil
        case .webAccess:
            return webAccess.state.isConnected ? services.appleAdsWebSessionStore.lastCheckedAt : nil
        case .none:
            return nil
        }
    }

    private func findOutWhetherPopularityIsMissing() async {
        guard let connectedAt, let store = services.backgroundModelStore else {
            lacksPopularity = false
            return
        }
        let isMissing = try? await store.read {
            try SavedPopularity.isMissingEverywhere(since: connectedAt, in: $0)
        }
        guard !Task.isCancelled else { return }
        lacksPopularity = isMissing ?? false
    }
}

private struct PopularityQuestion: Equatable {
    let revision: Int
    let connectedAt: Date?
}

private extension AppleAdsCredentialStore {
    var selectedAdAccountName: String? {
        adAccounts.first { String($0.id) == apiCredentials.adAccountID }?.name
    }
}
