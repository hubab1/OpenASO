import SwiftUI

/// The running work and its results, above the button "Add App". Every window shows the same.
///
/// Progress changes many times a second. These views keep that away from the
/// rest of the sidebar.
struct SidebarActivityView: View {
    @Environment(AppServices.self) private var services

    let trackedApps: [TrackedApp]

    var body: some View {
        SidebarRefreshCard()
        SidebarRefreshProblemCards(trackedApps: trackedApps)
        SidebarInformationCard(trackedApps: trackedApps)
        ScreenshotDownloadStatusView(progressStore: services.screenshotDownloadProgressStore, placement: .sidebar)
    }
}
