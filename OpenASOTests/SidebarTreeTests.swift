import Foundation
import Testing
@testable import OpenASO

/// The order of the apps and folders in the sidebar.
struct SidebarTreeTests {
    private let first = UUID()
    private let second = UUID()

    /// Pinned: 1, 2. First folder: 3, 4. Second folder, closed: 5. Without a folder: 6, 7.
    private var tree: SidebarTree {
        SidebarTree(
            apps: [
                app(7, position: 1), app(6, position: 0), app(5, in: second, position: 0),
                app(4, in: first, position: 1), app(3, in: first, position: 0),
                app(2, isPinned: true, position: 5), app(1, in: first, isPinned: true, position: 9)
            ],
            folders: [.init(id: first, isOpen: true), .init(id: second, isOpen: false)],
            pinnedOrder: [1, 2]
        )
    }

    private func app(
        _ id: Int64, name: String = "App", in folder: UUID? = nil, isPinned: Bool = false, position: Int
    ) -> SidebarTree.App {
        SidebarTree.App(id: id, name: name, folderID: folder, isPinned: isPinned, position: position)
    }

    // MARK: - Rows

    @Test
    func pinnedAppsAreListedOnceAtTheTop() {
        #expect(tree.topLevel == [
            .pinnedTitle, .app(1), .app(2), .appsTitle, .folder(first), .folder(second), .app(6), .app(7)
        ])
        #expect(tree.children(of: .folder(first)) == [.app(3), .app(4)])
        #expect(tree.children(of: .app(6)).isEmpty)
    }

    @Test
    func withoutPinnedAppsThereIsNoPinnedTitle() {
        let tree = SidebarTree(apps: [app(1, position: 0)], folders: [], pinnedOrder: [1, 9])
        #expect(tree.topLevel == [.appsTitle, .app(1)])
    }

    @Test
    func appsAtTheSamePlaceAreSortedByName() {
        let apps = [app(1, name: "b", position: 0), app(2, name: "A", position: 0), app(3, name: "b", position: 0)]
        #expect(SidebarTree(apps: apps, folders: [], pinnedOrder: []).withoutFolder == [2, 1, 3])
    }

    @Test
    func newlyPinnedAppsComeLast() {
        let apps = [app(1, isPinned: true, position: 0), app(2, isPinned: true, position: 1), app(3, isPinned: true, position: 2)]
        #expect(SidebarTree(apps: apps, folders: [], pinnedOrder: [3]).pinned == [3, 1, 2])
    }

    @Test
    func anAppInAMissingFolderIsStillShown() {
        let tree = SidebarTree(apps: [app(1, in: UUID(), position: 0)], folders: [], pinnedOrder: [])
        #expect(tree.withoutFolder == [1])
    }

    @Test
    func aClosedFolderStandsForItsApps() {
        #expect(tree.shownItem(forApp: 3) == .app(3))
        #expect(tree.shownItem(forApp: 5) == .folder(second))
        // It is pinned, so its folder has nothing to do with it.
        #expect(tree.shownItem(forApp: 1) == .app(1))
        #expect(tree.shownItem(forApp: 6) == .app(6))
        #expect(tree.shownItem(forApp: 99) == nil)
    }

    @Test
    func theNextAppOpensAfterADeletion() {
        #expect(tree.neighbor(ofApp: 1) == 2)
        #expect(tree.neighbor(ofApp: 2) == 3)
        #expect(tree.neighbor(ofApp: 4) == 5)
        #expect(tree.neighbor(ofApp: 7) == 6)
        #expect(SidebarTree(apps: [app(1, position: 0)], folders: [], pinnedOrder: []).neighbor(ofApp: 1) == nil)
    }

    // MARK: - Moving

    @Test(arguments: [(0, [6, 7]), (1, [6, 7]), (2, [7, 6])])
    func theIndexCountsTheListBeforeTheMove(index: Int, result: [Int64]) {
        var tree = tree
        tree.move(.app(6), to: .withoutFolder(index))
        #expect(tree.withoutFolder == result)
    }

    @Test
    func appsMoveIntoAndOutOfFolders() {
        var tree = tree
        tree.move(.app(6), to: .folder(first, 1))
        #expect(tree.folders[0].apps == [3, 6, 4])
        #expect(tree.withoutFolder == [7])
        tree.move(.app(3), to: .withoutFolder(1))
        #expect(tree.folders[0].apps == [6, 4])
        #expect(tree.withoutFolder == [7, 3])
        tree.move(.app(4), to: .folder(second, 1))
        #expect(tree.folders[1].apps == [5, 4])
        tree.move(.app(4), to: .pinned(0))
        #expect(tree.pinned == [4, 1, 2])
        #expect(tree.folders[1].apps == [5])
        tree.move(.app(1), to: .folder(first, 1))
        #expect(tree.pinned == [4, 2])
        #expect(tree.folders[0].apps == [6, 1])
    }

    @Test
    func foldersMove() {
        var tree = tree
        tree.move(.folder(first), to: .folders(2))
        #expect(tree.folders.map(\.id) == [second, first])
        #expect(tree.folders[1].apps == [3, 4])
        tree.move(.folder(first), to: .folders(0))
        #expect(tree == self.tree)
        // Folders can't go anywhere else.
        tree.move(.folder(first), to: .pinned(0))
        #expect(tree == self.tree)
    }

    @Test
    func theMenuMovesOneRowUpOrDown() throws {
        var tree = tree
        #expect(tree.placeForStep(.app(6), up: true) == nil)
        #expect(tree.placeForStep(.app(7), up: false) == nil)
        #expect(tree.placeForStep(.app(5), up: false) == nil)
        #expect(tree.placeForStep(.appsTitle, up: true) == nil)
        tree.move(.app(6), to: try #require(tree.placeForStep(.app(6), up: false)))
        #expect(tree.withoutFolder == [7, 6])
        tree.move(.app(4), to: try #require(tree.placeForStep(.app(4), up: true)))
        #expect(tree.folders[0].apps == [4, 3])
        tree.move(.folder(first), to: try #require(tree.placeForStep(.folder(first), up: false)))
        #expect(tree.folders.map(\.id) == [second, first])
        tree.move(.app(2), to: try #require(tree.placeForStep(.app(2), up: true)))
        #expect(tree.pinned == [2, 1])
    }

    // MARK: - Dragging

    private func drop(
        _ item: SidebarItem, on parent: SidebarItem? = nil, _ position: SidebarDrop.Position, isLowerHalf: Bool = false
    ) -> SidebarDrop? {
        tree.drop(item, on: parent, at: position, isLowerHalf: isLowerHalf)
    }

    @Test
    func anAppOnAFolderGoesToItsEnd() {
        #expect(drop(.app(6), on: .folder(first), .on) == .init(parent: .folder(first), position: .on, place: .folder(first, 2)))
        #expect(drop(.app(6), on: .folder(first), .gap(1)) == .init(
            parent: .folder(first), position: .gap(1), place: .folder(first, 1)
        ))
    }

    /// The gaps between the rows without a parent, from the top of the list to its end.
    @Test(arguments: [
        (0, 1, SidebarTree.Place.pinned(0)), (1, 1, .pinned(0)), (2, 2, .pinned(1)), (3, 3, .pinned(2)),
        (4, 6, .withoutFolder(0)), (5, 6, .withoutFolder(0)), (6, 6, .withoutFolder(0)), (7, 7, .withoutFolder(1)),
        (8, 8, .withoutFolder(2))
    ])
    func anAppLandsInTheNearestGap(gap: Int, shownGap: Int, place: SidebarTree.Place) {
        #expect(drop(.app(3), .gap(gap)) == .init(parent: nil, position: .gap(shownGap), place: place))
    }

    @Test
    func anAppOnAnotherAppLandsNextToIt() {
        #expect(drop(.app(7), on: .app(3), .on)?.place == .folder(first, 0))
        #expect(drop(.app(7), on: .app(3), .on, isLowerHalf: true)?.place == .folder(first, 1))
        #expect(drop(.app(3), on: .app(7), .on, isLowerHalf: true) == .init(
            parent: nil, position: .gap(8), place: .withoutFolder(2)
        ))
        #expect(drop(.app(3), on: .app(1), .on)?.place == .pinned(0))
    }

    @Test
    func anAppBelowTheLastRowBecomesTheLastOne() {
        #expect(drop(.app(3), .on) == .init(parent: nil, position: .gap(8), place: .withoutFolder(2)))
    }

    @Test
    func foldersStayBetweenTheTitleAndTheApps() {
        for (gap, place) in [(0, 0), (4, 0), (5, 1), (6, 2), (8, 2)] {
            #expect(drop(.folder(first), .gap(gap)) == .init(parent: nil, position: .gap(4 + place), place: .folders(place)))
        }
        // A folder never goes into another one.
        #expect(drop(.folder(second), on: .folder(first), .on)?.place == .folders(0))
        #expect(drop(.folder(second), on: .folder(first), .on, isLowerHalf: true)?.place == .folders(1))
        #expect(drop(.folder(second), on: .folder(first), .gap(1))?.place == .folders(1))
        #expect(drop(.folder(first), on: .app(7), .on)?.place == .folders(2))
        #expect(drop(.pinnedTitle, .gap(0)) == nil)
    }

    @Test
    func withoutPinnedAppsTheGapsStartAtTheTitle() {
        let tree = SidebarTree(apps: [app(1, position: 0)], folders: [.init(id: first, isOpen: true)], pinnedOrder: [])
        #expect(tree.drop(.app(1), on: nil, at: .gap(0), isLowerHalf: false) == .init(
            parent: nil, position: .gap(2), place: .withoutFolder(0)
        ))
    }
}
