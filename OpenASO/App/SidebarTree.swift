import Foundation

/// A row of the list in the sidebar.
enum SidebarItem: Hashable {
    case pinnedTitle
    case appsTitle
    case folder(UUID)
    case app(Int64)
}

/// The order of the apps and folders in the sidebar.
///
/// A pinned app is only listed at the top. It keeps its folder for the time when it is unpinned.
struct SidebarTree: Equatable {
    struct App {
        let id: Int64
        let name: String
        let folderID: UUID?
        let isPinned: Bool
        /// Its place in the folder, or among the apps without one.
        let position: Int
    }

    struct Folder: Equatable {
        let id: UUID
        var isOpen: Bool
        var apps: [Int64] = []
    }

    /// The place for a moved app or folder. The index counts the list as it was before the move.
    enum Place: Equatable {
        case pinned(Int)
        case folder(UUID, Int)
        case withoutFolder(Int)
        case folders(Int)
    }

    private(set) var pinned: [Int64]
    private(set) var folders: [Folder]
    private(set) var withoutFolder: [Int64]

    /// - Parameters:
    ///   - folders: In their order.
    ///   - pinnedOrder: The order of the pinned apps. Those that are missing come last.
    init(apps: [App], folders: [Folder], pinnedOrder: [Int64]) {
        let pinnedPlaces = Dictionary(zip(pinnedOrder, 0...)) { first, _ in first }
        let sortedApps = apps.sorted { first, second in
            if first.position != second.position { return first.position < second.position }
            let names = first.name.localizedCaseInsensitiveCompare(second.name)
            return names == .orderedSame ? first.id < second.id : names == .orderedAscending
        }
        // `sorted` keeps the order of apps with the same place.
        pinned = sortedApps.filter(\.isPinned).map(\.id)
            .sorted { pinnedPlaces[$0] ?? .max < pinnedPlaces[$1] ?? .max }

        let folderIDs = Set(folders.map(\.id))
        let grouped = Dictionary(grouping: sortedApps.filter { !$0.isPinned }) { app in
            app.folderID.flatMap { folderIDs.contains($0) ? $0 : nil }
        }
        self.folders = folders.map { Folder(id: $0.id, isOpen: $0.isOpen, apps: grouped[$0.id]?.map(\.id) ?? []) }
        withoutFolder = grouped[nil]?.map(\.id) ?? []
    }

    // MARK: - Rows

    var topLevel: [SidebarItem] {
        let pinnedRows = pinned.isEmpty ? [] : [SidebarItem.pinnedTitle] + pinned.map(SidebarItem.app)
        return pinnedRows + [.appsTitle] + folders.map { .folder($0.id) } + withoutFolder.map(SidebarItem.app)
    }

    /// All rows from top to bottom, also those in closed folders.
    var allItems: [SidebarItem] {
        topLevel.flatMap { [$0] + children(of: $0) }
    }

    func children(of item: SidebarItem) -> [SidebarItem] {
        guard case .folder(let id) = item else { return [] }
        return folders.first { $0.id == id }?.apps.map(SidebarItem.app) ?? []
    }

    /// The row that stands for an app: its own, or its folder while that is closed.
    func shownItem(forApp id: Int64) -> SidebarItem? {
        if let folder = folders.first(where: { $0.apps.contains(id) }) {
            return folder.isOpen ? .app(id) : .folder(folder.id)
        }
        return pinned.contains(id) || withoutFolder.contains(id) ? .app(id) : nil
    }

    /// The app that opens when an app is deleted: the next one in the list, or else the one before.
    func neighbor(ofApp id: Int64) -> Int64? {
        let apps = allItems.compactMap { item in if case .app(let id) = item { id } else { nil } }
        guard let index = apps.firstIndex(of: id) else { return nil }
        if index + 1 < apps.count { return apps[index + 1] }
        return index > 0 ? apps[index - 1] : nil
    }

    // MARK: - Moving

    func place(of item: SidebarItem) -> Place? {
        switch item {
        case .pinnedTitle, .appsTitle:
            return nil
        case .folder(let id):
            return folders.firstIndex { $0.id == id }.map(Place.folders)
        case .app(let id):
            if let index = pinned.firstIndex(of: id) { return .pinned(index) }
            if let index = withoutFolder.firstIndex(of: id) { return .withoutFolder(index) }
            for folder in folders {
                if let index = folder.apps.firstIndex(of: id) { return .folder(folder.id, index) }
            }
            return nil
        }
    }

    /// One row up or down in the same group. Nil at the end of it.
    func placeForStep(_ item: SidebarItem, up: Bool) -> Place? {
        func step(_ index: Int, count: Int) -> Int? {
            if up { return index > 0 ? index - 1 : nil }
            // The index counts the moved row itself.
            return index + 1 < count ? index + 2 : nil
        }
        switch place(of: item) {
        case .pinned(let index): return step(index, count: pinned.count).map(Place.pinned)
        case .withoutFolder(let index): return step(index, count: withoutFolder.count).map(Place.withoutFolder)
        case .folders(let index): return step(index, count: folders.count).map(Place.folders)
        case .folder(let id, let index):
            let count = folders.first { $0.id == id }?.apps.count ?? 0
            return step(index, count: count).map { .folder(id, $0) }
        case nil: return nil
        }
    }

    mutating func move(_ item: SidebarItem, to place: Place) {
        switch (item, place) {
        case (.app(let id), .pinned(let index)):
            moveApp(id, to: index, in: \.pinned)
        case (.app(let id), .withoutFolder(let index)):
            moveApp(id, to: index, in: \.withoutFolder)
        case (.app(let id), .folder(let folderID, let index)):
            guard let folder = folders.firstIndex(where: { $0.id == folderID }) else { return }
            moveApp(id, to: index, in: \.folders[folder].apps)
        case (.folder(let id), .folders(let index)):
            guard let oldIndex = folders.firstIndex(where: { $0.id == id }) else { return }
            let folder = folders.remove(at: oldIndex)
            folders.insert(folder, at: min(oldIndex < index ? index - 1 : index, folders.count))
        default:
            break
        }
    }

    private mutating func moveApp(_ id: Int64, to index: Int, in list: WritableKeyPath<Self, [Int64]>) {
        let oldIndex = self[keyPath: list].firstIndex(of: id)
        pinned.removeAll { $0 == id }
        withoutFolder.removeAll { $0 == id }
        for folder in folders.indices { folders[folder].apps.removeAll { $0 == id } }
        let isMovedDown = oldIndex.map { $0 < index } ?? false
        self[keyPath: list].insert(id, at: min(isMovedDown ? index - 1 : index, self[keyPath: list].count))
    }
}
