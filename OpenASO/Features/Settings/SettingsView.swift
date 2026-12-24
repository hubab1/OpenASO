import SwiftUI

/// The Settings window. Other pages open it at a place with
/// `settingsStore.requestSettingsFocus(_:)` followed by `openSettings()`.
struct SettingsView: View {
    @Environment(AppServices.self) private var services

    @AppStorage("settings.selectedTab", store: .openASOShared) private var tab = SettingsTab.general
    /// The place in the open tab that another page asked for.
    @State private var requestedPlace: AppleAdsSettingsFocusSection?
    // What a person has typed must survive a look into another tab.
    @State private var appleAdsKey = AppleAdsKeyForm()
    @State private var webAccess = AppleAdsWebAccess()
    @State private var appStoreConnectKey = AppStoreConnectKeyForm()

    var body: some View {
        TabView(selection: $tab) {
            Tab("General", systemImage: "gearshape", value: SettingsTab.general) {
                GeneralSettingsTab()
            }
            Tab("Apple Ads", systemImage: "megaphone", value: SettingsTab.appleAds) {
                AppleAdsSettingsTab(key: appleAdsKey, webAccess: webAccess, requestedPlace: $requestedPlace)
            }
            Tab("App Store Connect", systemImage: "star.bubble", value: SettingsTab.appStoreConnect) {
                AppStoreConnectSettingsTab(
                    key: appStoreConnectKey,
                    showsSteps: !services.appStoreConnectCredentialStore.hasCompleteCredentials
                )
            }
            Tab("MCP Server", systemImage: "point.3.connected.trianglepath.dotted", value: SettingsTab.mcpServer) {
                MCPServerSettingsTab()
            }
        }
        .frame(width: 600)
        .onAppear {
            let place = services.settingsStore.requestedSettingsFocusSection
            show(place)
            services.analyticsService.capture(.settingsOpened(focusSection: place?.analyticsValue ?? "none"))
        }
        .onChange(of: services.settingsStore.requestedSettingsFocusSection) { _, place in
            show(place)
        }
        .onChange(of: services.appleAdsWebSessionStore.requiresReconnect) { _, requiresReconnect in
            // A refresh that runs while Settings is open can find out that the sign-in has expired.
            if requiresReconnect { webAccess.load(from: services) }
        }
    }

    private func show(_ place: AppleAdsSettingsFocusSection?) {
        // Before the tab opens. macOS 15 can miss a change that comes while a group of the tab is opening.
        webAccess.load(from: services)
        guard let place else { return }
        tab = place.tab
        requestedPlace = place
        services.settingsStore.clearSettingsFocusRequest()
    }
}
