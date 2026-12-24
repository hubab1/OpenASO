import SwiftUI

/// A page or window that opens from the bottom of the sidebar.
struct SidebarRow<Accessory: View>: View {
    let title: String
    let systemImage: String
    var isOpen = false
    @ViewBuilder var accessory: Accessory

    @State private var isHovered = false

    var body: some View {
        HStack {
            Label {
                Text(title)
            } icon: {
                Image(systemName: systemImage)
                    .frame(width: 20)
            }
            Spacer()
            accessory
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
        .foregroundStyle(isOpen ? .primary : .secondary)
        .background(.primary.opacity(isOpen ? 0.1 : isHovered ? 0.06 : 0), in: .rect(cornerRadius: 8))
        .contentShape(.rect)
        .onHover { isHovered = $0 }
        .animation(.easeInOut(duration: 0.12), value: isHovered)
    }
}

extension SidebarRow where Accessory == EmptyView {
    init(title: String, systemImage: String, isOpen: Bool = false) {
        self.init(title: title, systemImage: systemImage, isOpen: isOpen) { EmptyView() }
    }
}
