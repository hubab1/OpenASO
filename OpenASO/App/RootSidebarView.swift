import SwiftData
import SwiftUI

struct RootSidebarView: View {
    @Environment(\.modelContext) var modelContext
    @Environment(\.undoManager) var undoManager
    @Environment(AppServices.self) var services
    @Environment(MainNavigation.self) var navigation
    @Environment(UndoOffer.self) var undoOffer

    @Query(sort: [
        SortDescriptor(\TrackedApp.sidebarSortOrder, order: .forward),
        SortDescriptor(\TrackedApp.appStoreID, order: .forward)
    ])
    private var trackedApps: [TrackedApp]
    @Query(sort: [
        SortDescriptor(\AppFolder.sortOrder, order: .forward),
        SortDescriptor(\AppFolder.name, order: .forward)
    ])
    var appFolders: [AppFolder]
    /// The pinned apps from top to bottom.
    @CodableAppStorage("sidebarPinnedApps", defaultValue: [], store: .openASOShared) var pinnedOrder: [Int64]

    @State private var isPresentingAddApp = false
    @State private var isPresentingMCPServer = false
    @State var folderSheet: SidebarFolderSheetContext?
    @State var deletion: SidebarDeletion?
    @State var currentAlert: SidebarAlertContext?
    /// Apps that disappear at once, while they are still being deleted.
    @State var deletedAppIDs: Set<Int64> = []

    var shownApps: [TrackedApp] {
        deletedAppIDs.isEmpty ? trackedApps : trackedApps.filter { !deletedAppIDs.contains($0.appStoreID) }
    }

    var body: some View {
        VStack(spacing: 12) {
            SidebarAllAppsRow()
            appList
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            SidebarFooter(trackedApps: shownApps) {
                isPresentingAddApp = true
            } openMCPServer: {
                isPresentingMCPServer = true
            }
        }
        .sheet(isPresented: $isPresentingAddApp) {
            AddAppSheet()
        }
        .sheet(isPresented: $isPresentingMCPServer) {
            MCPServerSheet()
        }
        .sheet(item: $folderSheet) { context in
            SidebarFolderSheet(
                folder: context.folder,
                otherFolders: appFolders.filter { $0.id != context.folder?.id }
            ) { draft in
                saveFolder(draft, for: context)
            }
        }
        .onChange(of: trackedApps.map(\.appStoreID), initial: true) { _, ids in
            deletedAppIDs.formIntersection(ids)
            updateNavigation()
        }
        .onChange(of: navigation.requestedAppStoreID) {
            updateNavigation()
        }
        .onChange(of: navigation.sheetRequest) { _, request in
            switch request {
            case .addApp: isPresentingAddApp = true
            case .newFolder: presentNewFolder()
            case .mcpServer: isPresentingMCPServer = true
            case nil: return
            }
            navigation.sheetRequest = nil
        }
        .alert(item: $currentAlert) { alert in
            Alert(
                title: Text(alert.title),
                message: Text(alert.message),
                dismissButton: .default(Text("OK"))
            )
        }
        .confirmationDialog(
            deletion?.title ?? "",
            isPresented: Binding(get: { deletion != nil }, set: { if !$0 { deletion = nil } }),
            titleVisibility: .visible,
            presenting: deletion
        ) { deletion in
            Button(deletion.buttonTitle, role: .destructive) { delete(deletion.target) }
        } message: { deletion in
            Text(deletion.message)
        }
    }

    func saveSidebarChanges() {
        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            currentAlert = SidebarAlertContext(title: "The Change Was Not Saved", error: error)
        }
    }

    /// In the order of the list, because its first app opens when there is none from last time.
    func updateNavigation() {
        navigation.update(apps: organizer.listedApps)
    }
}

struct SidebarAlertContext: Identifiable {
    let id = UUID()
    let title: String
    let message: String

    init(title: String, error: any Error) {
        self.title = title
        message = ErrorText(error).message
    }
}
