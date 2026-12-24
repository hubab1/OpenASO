import SwiftUI

extension RootSidebarView {
    func folderLabel(for folder: AppFolder) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "folder.fill")
                .foregroundStyle(SidebarFolderColor.color(for: folder.colorRaw))

            Text(folder.name)
                .font(.headline)
                .lineLimit(1)
        }
        .contextMenu {
            Button("Rename") {
                folderPendingRename = folder
                folderName = folder.name
                isPresentingRenameFolder = true
            }

            Button("Delete Folder", role: .destructive) {
                folderPendingDeletion = folder
            }
        }
    }
}
