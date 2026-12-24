import SwiftUI

struct SidebarSectionTitle<Accessory: View>: View {
    let title: String
    @ViewBuilder var accessory: Accessory

    var body: some View {
        HStack {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.caption)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            accessory
        }
        .frame(height: 28)
        .frame(maxHeight: .infinity, alignment: .bottom)
    }
}

extension SidebarSectionTitle where Accessory == EmptyView {
    init(title: String) {
        self.init(title: title) { EmptyView() }
    }
}

struct SidebarNewFolderButton: View {
    let action: () -> Void

    var body: some View {
        Button("New Folder", systemImage: "folder.badge.plus", action: action)
            .labelStyle(.iconOnly)
            .iconHitArea()
            .buttonStyle(.borderless)
            .help("New Folder")
    }
}
