import SwiftUI

/// The running work and its results, above the button "Add App".
///
/// Progress changes many times a second. These views keep that away from the
/// rest of the sidebar.
struct SidebarActivityView: View {
    @Environment(AppServices.self) private var services

    let trackedApps: [TrackedApp]

    var body: some View {
        SidebarMetadataRefreshActivityView(trackedApps: trackedApps)
        SidebarRefreshActivityView()
        ScreenshotDownloadStatusView(progressStore: services.screenshotDownloadProgressStore, placement: .sidebar)
    }
}
