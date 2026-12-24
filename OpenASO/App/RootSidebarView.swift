import SwiftData
import SwiftUI

struct RootSidebarView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(AppServices.self) var services
    @Environment(MainNavigation.self) var navigation

    @Query(sort: [
        SortDescriptor(\TrackedApp.sidebarSortOrder, order: .forward),
        SortDescriptor(\TrackedApp.appStoreID, order: .forward)
    ])
    var trackedApps: [TrackedApp]
    @Query(sort: [
        SortDescriptor(\AppFolder.sortOrder, order: .forward),
        SortDescriptor(\AppFolder.name, order: .forward)
    ])
    var appFolders: [AppFolder]

    @State private var isPresentingAddApp = false
    @State var isPresentingNewFolder = false
    @State var isPresentingRenameFolder = false
    @State var folderName = ""
    @State var selectedFolderColorRaw = SidebarFolderColor.defaultColor.rawValue
    @State var folderPendingRename: AppFolder?
    @State var folderPendingDeletion: AppFolder?
    @State var appPendingDeletion: TrackedApp?
    @State private var currentAlert: SidebarAlertContext?
    @State private var isPresentingMCPServer = false
    /// Apps that disappear at once, while they are still being deleted.
    @State var deletedAppIDs: Set<PersistentIdentifier> = []

    private var shownApps: [TrackedApp] {
        trackedApps.filter { !deletedAppIDs.contains($0.persistentModelID) }
    }

    var isEmpty: Bool {
        appFolders.isEmpty && shownApps.isEmpty
    }

    var body: some View {
        VStack(spacing: 12) {
            if !isEmpty { header }
            appList
            SidebarFooter(trackedApps: trackedApps) {
                isPresentingAddApp = true
            } openMCPServer: {
                isPresentingMCPServer = true
            }
        }
        .sheet(isPresented: $isPresentingAddApp) {
            AddAppSheet()
        }
        .sheet(isPresented: $isPresentingNewFolder) {
            NewFolderSheet(
                folderName: $folderName,
                selectedColorRaw: $selectedFolderColorRaw,
                createAction: createFolder,
                cancelAction: resetNewFolderForm
            )
        }
        .sheet(isPresented: $isPresentingMCPServer) {
            MCPServerSheet()
        }
        .alert("Rename Folder", isPresented: $isPresentingRenameFolder) {
            TextField("Folder Name", text: $folderName)

            Button("Rename") {
                renameFolder()
            }
            .disabled(folderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

            Button("Cancel", role: .cancel) {
                folderPendingRename = nil
                folderName = ""
            }
        }
        .onChange(of: trackedApps.map(\.appStoreID), initial: true) {
            updateNavigation()
        }
        .onChange(of: navigation.requestedAppStoreID) {
            updateNavigation()
        }
        .alert(item: $currentAlert) { alert in
            Alert(
                title: Text(alert.title),
                message: Text(alert.message),
                dismissButton: .default(Text("OK"))
            )
        }
        .confirmationDialog(
            pendingDeletionTitle,
            isPresented: Binding(
                get: { appPendingDeletion != nil || folderPendingDeletion != nil },
                set: { isPresented in
                    if !isPresented {
                        appPendingDeletion = nil
                        folderPendingDeletion = nil
                    }
                }
            ),
            titleVisibility: .visible
        ) {
            if let appPendingDeletion {
                Button("Delete App", role: .destructive) {
                    deleteApp(appPendingDeletion)
                }
            }

            if let folderPendingDeletion {
                Button("Delete Folder", role: .destructive) {
                    deleteFolder(folderPendingDeletion)
                }
            }
        } message: {
            if let appPendingDeletion {
                Text("Delete \(appPendingDeletion.name) and its keyword tracks from OpenASO.")
            } else if let folderPendingDeletion {
                Text("Delete \(folderPendingDeletion.name). Apps inside it will remain tracked and move back to the main app list.")
            }
        }
    }

    private var pendingDeletionTitle: String {
        folderPendingDeletion == nil ? "Delete App?" : "Delete Folder?"
    }

    var suggestedFolderName: String {
        var index = appFolders.count + 1
        var name = "New Folder"

        while appFolders.contains(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
            name = "New Folder \(index)"
            index += 1
        }

        return name
    }

    private var nextFolderSortOrder: Int {
        (appFolders.map(\.sortOrder).max() ?? -1) + 1
    }

    private var nextUnfiledAppSortOrder: Int {
        (unfiledApps.map(\.sidebarSortOrder).max() ?? -1) + 1
    }

    private func createFolder() {
        let trimmedName = folderName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            return
        }

        modelContext.insert(AppFolder(
            name: trimmedName,
            sortOrder: nextFolderSortOrder,
            colorRaw: selectedFolderColorRaw
        ))
        resetNewFolderForm()
        saveSidebarChanges()
    }

    private func resetNewFolderForm() {
        folderName = ""
        selectedFolderColorRaw = SidebarFolderColor.defaultColor.rawValue
        isPresentingNewFolder = false
    }

    private func renameFolder() {
        let trimmedName = folderName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let folderPendingRename, !trimmedName.isEmpty else {
            return
        }

        folderPendingRename.name = trimmedName
        folderName = ""
        self.folderPendingRename = nil
        saveSidebarChanges()
    }

    func saveSidebarChanges() {
        do {
            try modelContext.save()
        } catch {
            currentAlert = SidebarAlertContext(
                title: "Sidebar Update Failed",
                message: OpenASOError.map(error).localizedDescription
            )
        }
    }

    private func deleteFolder(_ folder: AppFolder) {
        var sortOrder = nextUnfiledAppSortOrder
        for trackedApp in sortedApps(in: folder) {
            trackedApp.folder = nil
            trackedApp.sidebarSortOrder = sortOrder
            sortOrder += 1
        }

        modelContext.delete(folder)
        folderPendingDeletion = nil
        saveSidebarChanges()
    }

    private func updateNavigation() {
        navigation.update(apps: shownApps)
    }

    /// This happens in the background, because an app can have tens of
    /// thousands of daily ranks.
    private func deleteApp(_ trackedApp: TrackedApp) {
        let (appID, appStoreID) = (trackedApp.persistentModelID, trackedApp.appStoreID)
        deletedAppIDs.insert(appID)
        updateNavigation()

        Task {
            do {
                let keywordCount = try await services.keywordWorkspaces.deleteApp(appStoreID)
                services.analyticsService.capture(.trackedAppRemoved(keywordCount: keywordCount))
            } catch {
                // The app is still in the database, so it comes back to the sidebar and to the page.
                deletedAppIDs.remove(appID)
                updateNavigation()
                currentAlert = SidebarAlertContext(
                    title: "Delete Failed",
                    message: OpenASOError.map(error).localizedDescription
                )
            }
        }
    }
}

private struct SidebarAlertContext: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}
