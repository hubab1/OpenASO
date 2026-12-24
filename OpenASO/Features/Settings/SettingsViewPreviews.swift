import SwiftUI

#if DEBUG
#Preview("Settings") {
    SettingsView()
        .previewAppDependencies()
}

#Preview("Web Access") {
    let expired = AppleAdsWebAccess(state: .expiredSession)
    let choosesApp = AppleAdsWebAccess(state: .noLinkedApps)
    let failed = AppleAdsWebAccess(state: .apiIssue(ErrorText(
        "Apple Ads didn't answer as expected. Try again later or choose another one of your own apps.",
        details: "Apple Ads returned HTTP 500."
    )))

    SettingsPage {
        Section { AppleAdsWebAccessStatusRows(access: expired, hasKey: true) }
        Section { AppleAdsWebAccessStatusRows(access: choosesApp, hasKey: false) }
        Section { AppleAdsWebAccessStatusRows(access: failed, hasKey: false) }
    }
    .previewAppDependencies()
    .frame(width: 600)
}
#endif
