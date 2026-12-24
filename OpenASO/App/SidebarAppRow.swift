import AppKit
import SwiftUI

extension RootSidebarView {
    func appRow(for trackedApp: TrackedApp) -> some View {
        let draggableID = String(trackedApp.appStoreID)

        return SidebarAppRow(trackedApp: trackedApp) {
            togglePinned(trackedApp)
        }
        .draggable(draggableID)
        .dropDestination(for: String.self) { items, _ in
            moveDraggedApps(items, to: trackedApp.folder, before: trackedApp)
        }
        .contextMenu {
            Button("Refresh App Store Info") {
                refreshAppStoreInfo(for: trackedApp)
            }
            .disabled(services.appMetadataRefreshProgressStore.isRunning)

            Button("Open in App Store") {
                openInAppStore(trackedApp)
            }

            Button("Open in Sensor Tower") {
                openInSensorTower(trackedApp)
            }

            Button(trackedApp.isPinned ? "Unpin App" : "Pin App") {
                togglePinned(trackedApp)
            }

            if trackedApp.folder != nil {
                Button("Remove from Folder") {
                    _ = moveDraggedApps([draggableID], to: nil, before: nil)
                }
            }

            Divider()

            Button("Delete", role: .destructive) {
                appPendingDeletion = trackedApp
            }
        }
        .tag(trackedApp)
    }

    private func refreshAppStoreInfo(for trackedApp: TrackedApp) {
        _ = services.appMetadataRefreshProgressStore.start(
            AppMetadataRefreshRequest(appStoreID: trackedApp.appStoreID)
        )
    }

    private func openInAppStore(_ trackedApp: TrackedApp) {
        guard let url = URL(string: "https://apps.apple.com/app/id\(trackedApp.appStoreID)") else {
            return
        }

        NSWorkspace.shared.open(url)
    }

    private func openInSensorTower(_ trackedApp: TrackedApp) {
        guard let url = URL(string: "https://app.sensortower.com/overview/\(trackedApp.appStoreID)") else {
            return
        }

        NSWorkspace.shared.open(url)
    }

    private func togglePinned(_ trackedApp: TrackedApp) {
        trackedApp.isPinned.toggle()
        saveSidebarChanges()
    }
}

/// One app. It updates alone when the pointer enters or its keywords change.
private struct SidebarAppRow: View {
    @Environment(AppServices.self) private var services

    let trackedApp: TrackedApp
    let togglePinned: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 12) {
            AppIconView(
                appStoreID: trackedApp.appStoreID,
                preferredIconURLString: trackedApp.storeApp.iconURLString,
                reloadToken: services.appMetadataRefreshProgressStore.revision(for: trackedApp.appStoreID),
                size: 44,
                cornerRadius: 10
            )

            VStack(alignment: .leading, spacing: 4) {
                Text(trackedApp.name)
                    .font(.headline)
                    .lineLimit(1)

                Text(keywordCountText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            SidebarProblemSign(appStoreID: trackedApp.appStoreID)

            PinIconButton(
                isPinned: trackedApp.isPinned,
                isVisible: trackedApp.isPinned || isHovered,
                size: 26,
                action: togglePinned
            )
        }
        .padding(.vertical, 4)
        .onHover { isHovered = $0 }
    }

    private var keywordCountText: String {
        // Keeps the space of the line until the keywords are counted.
        services.keywordWorkspaces.keywordCounts[trackedApp.appStoreID].map { "\($0) keywords" } ?? " "
    }
}
