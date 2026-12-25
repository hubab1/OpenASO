import Foundation
import SwiftData

/// Changes the order of the apps and folders, and what is in which folder. The caller saves.
@MainActor
struct SidebarOrganizer {
    let apps: [TrackedApp]
    /// In their order.
    let folders: [AppFolder]
    let pinnedOrder: [Int64]

    var tree: SidebarTree {
        SidebarTree(
            apps: apps.map { app in
                SidebarTree.App(
                    id: app.appStoreID,
                    name: app.name,
                    folderID: app.folder?.id,
                    isPinned: app.isPinned,
                    position: app.sidebarSortOrder
                )
            },
            folders: folders.map { SidebarTree.Folder(id: $0.id, isOpen: $0.isExpanded) },
            pinnedOrder: pinnedOrder
        )
    }

    /// All apps from top to bottom, also those in closed folders.
    var listedApps: [TrackedApp] {
        let apps = Dictionary(apps.map { ($0.appStoreID, $0) }) { first, _ in first }
        return tree.allItems.compactMap { item in
            if case .app(let id) = item { apps[id] } else { nil }
        }
    }

    /// Takes over a new order. Only what changed is written.
    func apply(_ tree: SidebarTree) {
        let apps = Dictionary(apps.map { ($0.appStoreID, $0) }) { first, _ in first }
        let folders = Dictionary(folders.map { ($0.id, $0) }) { first, _ in first }

        for id in tree.pinned {
            guard let app = apps[id], !app.isPinned else { continue }
            app.isPinned = true
        }
        for (index, listed) in tree.folders.enumerated() {
            guard let folder = folders[listed.id] else { continue }
            if folder.sortOrder != index { folder.sortOrder = index }
            write(listed.apps.compactMap { apps[$0] }, in: folder)
        }
        write(tree.withoutFolder.compactMap { apps[$0] }, in: nil)
    }

    private func write(_ apps: [TrackedApp], in folder: AppFolder?) {
        for (index, app) in apps.enumerated() {
            if app.isPinned { app.isPinned = false }
            if app.folder?.id != folder?.id { app.folder = folder }
            if app.sidebarSortOrder != index { app.sidebarSortOrder = index }
        }
    }

    /// Puts an app at the end of a folder. A pinned app stays pinned.
    func setFolder(_ folder: AppFolder?, of app: TrackedApp) {
        guard app.folder?.id != folder?.id else { return }
        app.sidebarSortOrder = nextPosition(in: folder)
        app.folder = folder
    }

    /// The apps of a deleted folder follow the ones without a folder, in the same order.
    func empty(_ folder: AppFolder) {
        var position = nextPosition(in: nil)
        for app in members(of: folder) {
            app.folder = nil
            app.sidebarSortOrder = position
            position += 1
        }
    }

    /// Also the pinned ones.
    func members(of folder: AppFolder?) -> [TrackedApp] {
        apps.filter { $0.folder?.id == folder?.id }.sorted { $0.sidebarSortOrder < $1.sidebarSortOrder }
    }

    private func nextPosition(in folder: AppFolder?) -> Int {
        (members(of: folder).last?.sidebarSortOrder ?? -1) + 1
    }

    var nextFolderPosition: Int {
        (folders.map(\.sortOrder).max() ?? -1) + 1
    }
}
