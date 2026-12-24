import SwiftUI

struct SidebarFolderRow: View {
    let folder: AppFolder
    /// While the folder is closed, its row stands for the open app in it.
    let showsOpenApp: Bool

    @Environment(\.backgroundProminence) private var backgroundProminence

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "folder.fill")
                .foregroundStyle(
                    // A blue folder can't be seen on a blue selection.
                    backgroundProminence == .increased ? .white : SidebarFolderColor.color(for: folder.colorRaw)
                )
                .frame(width: 20)
            SidebarName(folder.name)
            Spacer(minLength: 0)
        }
        .frame(maxHeight: .infinity)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Self.accessibilityLabel(
            name: folder.name, isOpen: folder.isExpanded, showsOpenApp: showsOpenApp
        ))
    }

    static func accessibilityLabel(name: String, isOpen: Bool, showsOpenApp: Bool) -> String {
        let parts = [name, "folder", isOpen ? "open" : "closed", showsOpenApp && !isOpen ? "contains the open app" : nil]
        return parts.compactMap(\.self).joined(separator: ", ")
    }
}
