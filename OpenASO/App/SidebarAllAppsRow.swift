import SwiftUI

/// Leads to the page over all apps. With a single app there is nothing to compare.
struct SidebarAllAppsRow: View {
    @Environment(AppServices.self) private var services
    @Environment(MainNavigation.self) private var navigation

    var body: some View {
        if services.keywordWorkspaces.hasSeveralAppsWithKeywords {
            let isOpen = navigation.page == .allApps

            Button {
                navigation.open(.allApps)
            } label: {
                SidebarRow(title: "All Apps", systemImage: "square.grid.2x2", isOpen: isOpen)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isOpen ? .isSelected : [])
            .help("What Moved in All Your Apps")
            .padding(.horizontal, 16)
            .padding(.top, 8)
        }
    }
}

extension KeywordWorkspaceStore {
    var hasSeveralAppsWithKeywords: Bool {
        keywordCounts.values.count { $0 > 0 } > 1
    }
}
