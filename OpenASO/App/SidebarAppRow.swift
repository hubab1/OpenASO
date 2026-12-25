import SwiftUI

/// One app. It updates alone when the pointer enters or its values change.
struct SidebarAppRow: View {
    @Environment(AppServices.self) private var services

    let app: TrackedApp
    let togglePinned: () -> Void

    @State private var isHovered = false

    /// Also the space for the button in the title "Apps".
    static let pinSize: CGFloat = 26

    var body: some View {
        HStack(spacing: 10) {
            AppIconView(
                appStoreID: app.appStoreID,
                preferredIconURLString: app.storeApp.iconURLString,
                reloadToken: services.appMetadataRefreshProgressStore.revision(for: app.appStoreID),
                size: 44,
                cornerRadius: 10
            )

            VStack(alignment: .leading, spacing: 3) {
                SidebarName(app.name)
                HStack(spacing: 5) {
                    SidebarAppStatusLine(appStoreID: app.appStoreID)
                        .captionText()
                    SidebarProblemSign(appStoreID: app.appStoreID)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.trailing, app.isPinned ? Self.pinSize + 6 : 0)
            // The pin of other apps lies over the end of the name, but only under the pointer.
            .mask(alignment: .trailing) {
                HStack(spacing: 0) {
                    Color.black
                    if showsPinOverText {
                        LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: 16)
                        Color.clear.frame(width: Self.pinSize)
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
        // As a value, VoiceOver would read it instead of the name.
        .accessibilityLabel { name in
            name
            if app.isPinned { Text("pinned") }
        }
        .accessibilityAction(named: app.isPinned ? "Unpin App" : "Pin App", togglePinned)
        .overlay(alignment: .trailing) {
            PinIconButton(
                isPinned: app.isPinned,
                isVisible: app.isPinned || isHovered,
                size: Self.pinSize,
                action: togglePinned
            )
            // VoiceOver has it as an action of the row.
            .accessibilityHidden(true)
        }
        .frame(maxHeight: .infinity)
        .contentShape(.rect)
        .onHover { isHovered = $0 }
    }

    private var showsPinOverText: Bool {
        isHovered && !app.isPinned
    }
}

/// A name in one line, with a tooltip only when its end is cut.
struct SidebarName: View {
    private let name: String

    init(_ name: String) {
        self.name = name
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            Text(name).fixedSize()
            Text(name).help(name)
        }
        .font(.headline)
        .lineLimit(1)
    }
}
