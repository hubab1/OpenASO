import AppKit
import SwiftUI

/// The right-click menus of the list.
extension RootSidebarView {
    func menu(for item: SidebarItem) -> [SidebarMenuItem] {
        switch item {
        case .pinnedTitle, .appsTitle: []
        case .app(let id): app(id).map(menu) ?? []
        case .folder(let id): folder(id).map(menu) ?? []
        }
    }

    private func menu(for app: TrackedApp) -> [SidebarMenuItem] {
        [
            .action("Refresh App Store Info", isEnabled: !services.appMetadataRefreshProgressStore.isRunning) {
                _ = services.appMetadataRefreshProgressStore.start(
                    AppMetadataRefreshRequest(appStoreID: app.appStoreID)
                )
            },
            .action("Open in App Store") { openPage("https://apps.apple.com/app/id\(app.appStoreID)") },
            .action("Open in Sensor Tower") { openPage("https://app.sensortower.com/overview/\(app.appStoreID)") },
            .separator,
            .action(app.isPinned ? "Unpin App" : "Pin App") { setPinned(!app.isPinned, app) },
            .submenu("Move to Folder", folderChoices(for: app))
        ] + steps(for: .app(app.appStoreID)) + [
            .separator,
            .action("Delete App…") { askToDelete(.app(app.appStoreID)) }
        ]
    }

    private func folderChoices(for app: TrackedApp) -> [SidebarMenuItem] {
        appFolders.map { folder in
            .action(
                folder.name,
                folderColor: SidebarFolderColor(rawValue: folder.colorRaw) ?? .defaultColor,
                isOn: app.folder?.id == folder.id
            ) { setFolder(folder, of: app) }
        } + [
            .action("No Folder", isOn: app.folder == nil) { setFolder(nil, of: app) },
            .separator,
            .action("New Folder…") { folderSheet = SidebarFolderSheetContext(app: app) }
        ]
    }

    private func menu(for folder: AppFolder) -> [SidebarMenuItem] {
        let isEmpty = organizer.members(of: folder).isEmpty
        return [
            .action("Edit Folder…") { folderSheet = SidebarFolderSheetContext(folder: folder) }
        ] + steps(for: .folder(folder.id)) + [
            .separator,
            .action(isEmpty ? "Delete Folder" : "Delete Folder…") { askToDelete(.folder(folder.id)) }
        ]
    }

    /// The same as dragging, for people who use the keyboard.
    private func steps(for item: SidebarItem) -> [SidebarMenuItem] {
        let tree = organizer.tree
        return [true, false].map { isUp in
            let place = tree.placeForStep(item, up: isUp)
            return .action(isUp ? "Move Up" : "Move Down", isEnabled: place != nil) {
                if let place { changeOrder { $0.move(item, to: place) } }
            }
        }
    }

    private func openPage(_ address: String) {
        if let url = URL(string: address) { NSWorkspace.shared.open(url) }
    }
}
