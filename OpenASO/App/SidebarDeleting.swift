import SwiftData
import SwiftUI

extension RootSidebarView {
    func askToDelete(_ item: SidebarItem) {
        switch item {
        case .pinnedTitle, .appsTitle:
            break
        case .app(let id):
            guard let app = app(id) else { return }
            deletion = SidebarDeletion(
                app: id, name: app.name, keywordCount: services.keywordWorkspaces.keywordCounts[id]
            )
        case .folder(let id):
            guard let folder = folder(id) else { return }
            let appCount = organizer.members(of: folder).count
            deletion = SidebarDeletion(folder: id, name: folder.name, appCount: appCount)
            if deletion == nil { deleteFolder(folder) }
        }
    }

    func delete(_ target: SidebarDeletion.Target) {
        switch target {
        case .app(let id): if let app = app(id) { deleteApp(app) }
        case .folder(let id): if let folder = folder(id) { deleteFolder(folder) }
        }
    }

    private func deleteFolder(_ folder: AppFolder) {
        organizer.empty(folder)
        modelContext.delete(folder)
        saveSidebarChanges()
    }

    /// The app disappears from the list at once. In the database it is deleted for good in one step, so that the
    /// check at night, the MCP server and an export never see half of it. A copy in memory brings it back.
    private func deleteApp(_ app: TrackedApp) {
        let id = app.appStoreID
        let name = app.name
        let wasOpen = navigation.selectedApp?.appStoreID == id
        let nextApp = organizer.tree.neighbor(ofApp: id).flatMap(self.app)
        deletedAppIDs.insert(id)
        if wasOpen { navigation.replaceOpenApp(with: nextApp) }
        updateNavigation()
        services.appRefresh.stop(ofApp: id)
        let information = services.appMetadataRefreshProgressStore
        if information.batch?.request.appStoreID == id { information.cancel() }

        Task {
            do {
                let copy = try await services.keywordWorkspaces.deleteApp(id)
                services.analyticsService.capture(.trackedAppRemoved(keywordCount: copy.keywordCount))
                undoOffer.show(SidebarDeletion.doneMessage(appName: name), undoManager: undoManager) {
                    restore(copy, opens: wasOpen)
                }
            } catch {
                deletedAppIDs.remove(id)
                if wasOpen { navigation.openApp(withID: id) }
                updateNavigation()
                currentAlert = SidebarAlertContext(title: "“\(name)” Was Not Deleted", error: error)
            }
        }
    }

    private func restore(_ copy: DeletedAppCopy, opens: Bool) {
        Task {
            do {
                try await services.keywordWorkspaces.restoreApp(copy)
                deletedAppIDs.remove(copy.appStoreID)
                if opens { navigation.openApp(withID: copy.appStoreID) }
            } catch {
                currentAlert = SidebarAlertContext(title: "The App Did Not Come Back", error: error)
            }
        }
    }
}
