import SwiftData
import SwiftUI

extension RootSidebarView {
    @ViewBuilder
    var appList: some View {
        if shownApps.isEmpty, appFolders.isEmpty {
            // The page next to the sidebar shows the first steps.
            Color.clear
        } else {
            SidebarList(
                tree: organizer.tree,
                openApp: navigation.listSelection?.appStoreID,
                openCount: navigation.openCount,
                actions: SidebarListActions(
                    open: open,
                    setOpen: setOpen,
                    move: { item, place in changeOrder { $0.move(item, to: place) } },
                    delete: askToDelete,
                    menu: menu
                ),
                row: row
            )
        }
    }

    var organizer: SidebarOrganizer {
        SidebarOrganizer(apps: shownApps, folders: appFolders, pinnedOrder: pinnedOrder)
    }

    func app(_ id: Int64) -> TrackedApp? {
        shownApps.first { $0.appStoreID == id }
    }

    func folder(_ id: UUID) -> AppFolder? {
        appFolders.first { $0.id == id }
    }

    // MARK: - Rows

    /// The list shows its rows outside of this view, so they get what they need from the environment by hand.
    private func row(for item: SidebarItem, showsOpenApp: Bool) -> some View {
        Group {
            switch item {
            case .pinnedTitle:
                SidebarSectionTitle(title: "Pinned")
            case .appsTitle:
                SidebarSectionTitle(title: "Apps") {
                    SidebarNewFolderButton(action: presentNewFolder)
                }
            case .app(let id):
                if let app = app(id) {
                    SidebarAppRow(app: app) { setPinned(!app.isPinned, app) }
                }
            case .folder(let id):
                if let folder = folder(id) {
                    SidebarFolderRow(folder: folder, showsOpenApp: showsOpenApp)
                }
            }
        }
        .environment(services)
        .environment(navigation)
        .modelContext(modelContext)
    }

    // MARK: - Changes

    private func open(_ id: Int64) {
        guard let app = app(id) else { return }
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) { navigation.open(app) }
    }

    private func setOpen(_ isOpen: Bool, _ id: UUID) {
        guard let folder = folder(id), folder.isExpanded != isOpen else { return }
        folder.isExpanded = isOpen
        saveSidebarChanges()
    }

    func changeOrder(_ change: (inout SidebarTree) -> Void) {
        var tree = organizer.tree
        let oldTree = tree
        change(&tree)
        guard tree != oldTree else { return }
        organizer.apply(tree)
        if tree.pinned != oldTree.pinned { pinnedOrder = tree.pinned }
        saveSidebarChanges()
    }

    func setPinned(_ isPinned: Bool, _ app: TrackedApp) {
        if isPinned {
            changeOrder { $0.move(.app(app.appStoreID), to: .pinned($0.pinned.count)) }
        } else {
            // It goes back to its old place in its folder.
            app.isPinned = false
            pinnedOrder.removeAll { $0 == app.appStoreID }
            saveSidebarChanges()
        }
    }

    func setFolder(_ folder: AppFolder?, of app: TrackedApp) {
        organizer.setFolder(folder, of: app)
        saveSidebarChanges()
    }

    func presentNewFolder() {
        folderSheet = SidebarFolderSheetContext()
    }

    func saveFolder(_ draft: SidebarFolderDraft, for context: SidebarFolderSheetContext) {
        if let folder = context.folder {
            folder.name = draft.trimmedName
            folder.colorRaw = draft.color.rawValue
        } else {
            let folder = AppFolder(
                name: draft.trimmedName, sortOrder: organizer.nextFolderPosition, colorRaw: draft.color.rawValue
            )
            modelContext.insert(folder)
            if let app = context.app { organizer.setFolder(folder, of: app) }
        }
        saveSidebarChanges()
    }
}

/// What the sheet for folders is opened with.
struct SidebarFolderSheetContext: Identifiable {
    let id = UUID()
    /// Nil for a new folder.
    var folder: AppFolder?
    /// The app that moves into the new folder.
    var app: TrackedApp?
}
