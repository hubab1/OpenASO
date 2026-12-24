import Foundation

/// Where a dragged app or folder lands, and where the list draws the line for it.
struct SidebarDrop: Equatable {
    /// As the list counts it: a gap between the children of `parent`, or `parent` itself.
    enum Position: Equatable {
        case on
        case gap(Int)
    }

    /// Nil for the rows that are not in a folder.
    let parent: SidebarItem?
    let position: Position
    let place: SidebarTree.Place
}

extension SidebarTree {
    /// Finds the nearest place where a dragged row can go.
    /// - Parameter isLowerHalf: Whether the pointer is in the lower half of the row `parent`.
    func drop(
        _ dragged: SidebarItem, on parent: SidebarItem?, at position: SidebarDrop.Position, isLowerHalf: Bool
    ) -> SidebarDrop? {
        switch dragged {
        case .pinnedTitle, .appsTitle: nil
        case .folder: dropFolder(on: parent, at: position, isLowerHalf: isLowerHalf)
        case .app: dropApp(on: parent, at: position, isLowerHalf: isLowerHalf)
        }
    }

    private var pinnedStart: Int { 1 }
    private var foldersStart: Int { pinned.isEmpty ? 1 : pinned.count + 2 }
    private var foldersEnd: Int { foldersStart + folders.count }

    private func dropApp(
        on parent: SidebarItem?, at position: SidebarDrop.Position, isLowerHalf: Bool
    ) -> SidebarDrop? {
        switch (parent, position) {
        case (.folder(let id), .on):
            guard let folder = folders.first(where: { $0.id == id }) else { return nil }
            return SidebarDrop(parent: parent, position: .on, place: .folder(id, folder.apps.count))
        case (.folder(let id), .gap(let index)):
            return SidebarDrop(parent: parent, position: position, place: .folder(id, index))
        case (.pinnedTitle, _):
            return pinnedDrop(at: 0)
        case (.appsTitle, _):
            return dropWithoutFolder(at: 0)
        case (.app(let id), _):
            let offset = isLowerHalf ? 1 : 0
            switch place(of: .app(id)) {
            case .pinned(let index): return pinnedDrop(at: index + offset)
            case .withoutFolder(let index): return dropWithoutFolder(at: index + offset)
            case .folder(let folderID, let index):
                return SidebarDrop(
                    parent: .folder(folderID), position: .gap(index + offset), place: .folder(folderID, index + offset)
                )
            case .folders, nil: return nil
            }
        case (nil, .on):
            return dropWithoutFolder(at: withoutFolder.count)
        case (nil, .gap(let index)):
            // The last gap in "Pinned" is the one above the title "Apps".
            if !pinned.isEmpty, index < foldersStart { return pinnedDrop(at: index - pinnedStart) }
            return dropWithoutFolder(at: index - foldersEnd)
        }
    }

    private func pinnedDrop(at index: Int) -> SidebarDrop {
        let index = min(max(index, 0), pinned.count)
        return SidebarDrop(parent: nil, position: .gap(pinnedStart + index), place: .pinned(index))
    }

    /// Folders always come first.
    private func dropWithoutFolder(at index: Int) -> SidebarDrop {
        let index = min(max(index, 0), withoutFolder.count)
        return SidebarDrop(parent: nil, position: .gap(foldersEnd + index), place: .withoutFolder(index))
    }

    private func dropFolder(
        on parent: SidebarItem?, at position: SidebarDrop.Position, isLowerHalf: Bool
    ) -> SidebarDrop? {
        var index: Int
        switch (parent, position) {
        case (nil, .gap(let gap)):
            index = gap - foldersStart
        case (nil, .on):
            index = folders.count
        case (.pinnedTitle, _), (.appsTitle, _):
            index = 0
        case (.folder(let id), .on):
            guard let folder = folders.firstIndex(where: { $0.id == id }) else { return nil }
            // Below an open folder come its apps, so the next gap for a folder is after them.
            index = folder + (isLowerHalf ? 1 : 0)
        case (.folder(let id), .gap):
            guard let folder = folders.firstIndex(where: { $0.id == id }) else { return nil }
            index = folder + 1
        case (.app(let id), _):
            switch place(of: .app(id)) {
            case .folder(let folderID, _):
                guard let folder = folders.firstIndex(where: { $0.id == folderID }) else { return nil }
                index = folder + 1
            case .pinned: index = 0
            default: index = folders.count
            }
        }
        index = min(max(index, 0), folders.count)
        return SidebarDrop(parent: nil, position: .gap(foldersStart + index), place: .folders(index))
    }
}
