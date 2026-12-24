import SwiftUI

extension RootSidebarView {
    var header: some View {
        HStack {
            Text("Apps")
                .font(.headline)
                .foregroundStyle(.secondary)

            Spacer()

            Button {
                folderName = suggestedFolderName
                selectedFolderColorRaw = SidebarFolderColor.defaultColor.rawValue
                isPresentingNewFolder = true
            } label: {
                Image(systemName: "folder.badge.plus")
            }
            .buttonStyle(.borderless)
            .help("New Folder")
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .dropDestination(for: String.self) { items, _ in
            moveDraggedApps(items, to: nil, before: nil)
        }
    }

    var appList: some View {
        Group {
            if isEmpty {
                // The page next to the sidebar shows the first steps.
                Color.clear
            } else {
                ScrollViewReader { scrollView in
                    List(selection: listSelection) {
                        ForEach(appFolders) { folder in
                            DisclosureGroup(
                                isExpanded: Binding(
                                    get: { folder.isExpanded },
                                    set: { isExpanded in
                                        folder.isExpanded = isExpanded
                                        saveSidebarChanges()
                                    }
                                )
                            ) {
                                ForEach(sortedApps(in: folder)) { trackedApp in
                                    appRow(for: trackedApp)
                                }
                            } label: {
                                folderLabel(for: folder)
                            }
                            .dropDestination(for: String.self) { items, _ in
                                moveDraggedApps(items, to: folder, before: nil)
                            }
                        }

                        ForEach(unfiledApps) { trackedApp in
                            appRow(for: trackedApp)
                        }
                    }
                    .listStyle(.sidebar)
                    .modifier(SidebarScrolling(scrollView: scrollView))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var listSelection: Binding<TrackedApp?> {
        Binding {
            navigation.listSelection
        } set: { app in
            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            withTransaction(transaction) { navigation.listSelection = app }
        }
    }

    var unfiledApps: [TrackedApp] {
        sortedApps(in: nil)
    }

    func sortedApps(in folder: AppFolder?) -> [TrackedApp] {
        trackedApps
            .filter { trackedApp in
                guard !deletedAppIDs.contains(trackedApp.persistentModelID) else { return false }
                return switch (trackedApp.folder, folder) {
                case (nil, nil):
                    true
                case let (trackedFolder?, folder?):
                    trackedFolder.id == folder.id
                default:
                    false
                }
            }
            .sorted { first, second in
                if first.isPinned != second.isPinned {
                    return first.isPinned && !second.isPinned
                }

                if first.sidebarSortOrder == second.sidebarSortOrder {
                    let nameComparison = first.name.localizedCaseInsensitiveCompare(second.name)
                    if nameComparison != .orderedSame {
                        return nameComparison == .orderedAscending
                    }

                    return first.appStoreID < second.appStoreID
                }
                return first.sidebarSortOrder < second.sidebarSortOrder
            }
    }

    func moveDraggedApps(_ draggedAppIDs: [String], to folder: AppFolder?, before targetApp: TrackedApp?) -> Bool {
        guard !draggedAppIDs.isEmpty else {
            return false
        }

        let draggedApps = draggedAppIDs.compactMap { draggedAppID -> TrackedApp? in
            guard let appStoreID = Int64(draggedAppID) else {
                return nil
            }
            return trackedApps.first { $0.appStoreID == appStoreID }
        }
        guard !draggedApps.isEmpty else {
            return false
        }

        var destinationApps = sortedApps(in: folder)
            .filter { destinationApp in
                !draggedApps.contains { $0.persistentModelID == destinationApp.persistentModelID }
            }

        let insertionIndex: Int
        if let targetApp, let targetIndex = destinationApps.firstIndex(where: { $0.persistentModelID == targetApp.persistentModelID }) {
            insertionIndex = targetIndex
        } else {
            insertionIndex = destinationApps.endIndex
        }

        destinationApps.insert(contentsOf: draggedApps, at: insertionIndex)

        for draggedApp in draggedApps {
            draggedApp.folder = folder
        }

        normalizeSidebarOrder(for: destinationApps)
        normalizeSidebarOrder(for: sortedApps(in: nil))
        for appFolder in appFolders {
            normalizeSidebarOrder(for: sortedApps(in: appFolder))
        }

        saveSidebarChanges()
        return true
    }

    private func normalizeSidebarOrder(for apps: [TrackedApp]) {
        for (index, app) in apps.enumerated() {
            app.sidebarSortOrder = index
        }
    }
}
