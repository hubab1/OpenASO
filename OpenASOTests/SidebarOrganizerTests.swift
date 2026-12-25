import Foundation
import SwiftData
import Testing
@testable import OpenASO

/// What the sidebar writes when apps and folders move.
@MainActor
struct SidebarOrganizerTests {
    private let container: ModelContainer
    private var modelContext: ModelContext { container.mainContext }

    /// Two folders with two apps each and two apps without a folder.
    init() throws {
        container = try ModelContainerFactory.makeModelContainer(isStoredInMemoryOnly: true)
        let folders = ["Competitors", "Own"].enumerated().map { AppFolder(name: $1, sortOrder: $0) }
        for folder in folders { modelContext.insert(folder) }
        for id in 0..<6 {
            let app = makeTrackedApp(Int64(id), sidebarSortOrder: id % 2)
            modelContext.insert(app)
            app.folder = id < 4 ? folders[id / 2] : nil
        }
        try modelContext.save()
    }

    private func organizer(pinnedOrder: [Int64] = []) throws -> SidebarOrganizer {
        SidebarOrganizer(
            apps: try modelContext.fetch(FetchDescriptor<TrackedApp>()),
            folders: try modelContext.fetch(FetchDescriptor<AppFolder>(sortBy: [SortDescriptor(\.sortOrder)])),
            pinnedOrder: pinnedOrder
        )
    }

    @Test
    func aNewOrderIsReadBackTheSameWay() throws {
        var tree = try organizer().tree
        #expect(tree.folders.map(\.apps) == [[0, 1], [2, 3]])
        #expect(tree.withoutFolder == [4, 5])
        tree.move(.app(4), to: .folder(tree.folders[0].id, 1))
        tree.move(.app(2), to: .withoutFolder(0))
        tree.move(.app(3), to: .pinned(0))
        tree.move(.folder(tree.folders[0].id), to: .folders(2))
        try organizer().apply(tree)
        try modelContext.save()
        #expect(try organizer(pinnedOrder: tree.pinned).tree == tree)
    }

    @Test
    func appsAreListedFromTopToBottom() throws {
        var tree = try organizer().tree
        tree.move(.app(5), to: .pinned(0))
        try organizer().apply(tree)
        #expect(try organizer().listedApps.map(\.appStoreID) == [5, 0, 1, 2, 3, 4])
    }

    @Test
    func onlyWhatChangedIsWritten() throws {
        var tree = try organizer().tree
        try organizer().apply(tree)
        #expect(!modelContext.hasChanges)
        tree.move(.app(5), to: .withoutFolder(0))
        try organizer().apply(tree)
        #expect(modelContext.changedModelsArray.count == 2)
    }

    @Test
    func aPinnedAppKeepsItsFolder() throws {
        var tree = try organizer().tree
        tree.move(.app(0), to: .pinned(0))
        try organizer().apply(tree)
        let app = try #require(try organizer().apps.first { $0.appStoreID == 0 })
        #expect(app.folder?.name == "Competitors")

        try organizer().setFolder(organizer().folders[1], of: app)
        #expect(app.isPinned)
        app.isPinned = false
        #expect(try organizer().tree.folders.map(\.apps) == [[1], [2, 3, 0]])
    }

    @Test
    func theAppsOfADeletedFolderComeLast() throws {
        let organizer = try organizer()
        organizer.empty(organizer.folders[0])
        modelContext.delete(organizer.folders[0])
        try modelContext.save()
        #expect(try self.organizer().tree.withoutFolder == [4, 5, 0, 1])
        #expect(try self.organizer().nextFolderPosition == 2)
    }
}
