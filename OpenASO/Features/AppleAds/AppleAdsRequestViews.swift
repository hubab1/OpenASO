import SwiftUI

/// Says why Apple Ads did not answer, above a list that still shows its old values.
struct AppleAdsFailureRow: View {
    @Environment(AppServices.self) private var services
    @Environment(\.openSettings) private var openSettings

    let failure: AppleAdsFailure
    let tryAgain: () -> Void

    var body: some View {
        MessageRow(error: failure.text, action: failure.needsSettings ? openPlatformAPI : .tryAgain(tryAgain))
    }

    private var openPlatformAPI: MessageRow.Action {
        MessageRow.Action("Open Settings…") {
            services.settingsStore.requestSettingsFocus(.platformAPI)
            openSettings()
        }
    }
}

/// Fills the place of a list that could not be loaded.
struct AppleAdsFailureView: View {
    @Environment(AppServices.self) private var services
    @Environment(\.openSettings) private var openSettings

    /// "The Campaigns Could Not Be Loaded"
    let title: String
    let failure: AppleAdsFailure
    let tryAgain: () -> Void

    @State private var showsDetails = false

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: "exclamationmark.triangle")
        } description: {
            Text(failure.text.message)
            if showsDetails, let details = failure.text.details {
                Text(details)
                    .captionText()
                    .textSelection(.enabled)
            }
        } actions: {
            HStack {
                if failure.needsSettings {
                    Button("Open Settings…") {
                        services.settingsStore.requestSettingsFocus(.platformAPI)
                        openSettings()
                    }
                }
                Button("Try Again", action: tryAgain)
                if failure.text.details != nil {
                    Button(showsDetails ? "Hide Details" : "Details") { showsDetails.toggle() }
                        .buttonStyle(.link)
                }
            }
            .fixedSize()
        }
        .onAppear {
            AccessibilityNotification.Announcement("\(title). \(failure.text.message)").post()
        }
    }
}
