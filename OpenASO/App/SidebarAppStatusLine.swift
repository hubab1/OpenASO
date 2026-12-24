import SwiftUI

/// The second line of an app in the sidebar.
struct SidebarAppStatusLine: View {
    @Environment(AppServices.self) private var services

    let appStoreID: Int64

    var body: some View {
        Text(Self.text(keywordCount: services.keywordWorkspaces.keywordCounts[appStoreID]))
    }

    static func text(keywordCount: Int?) -> String {
        switch keywordCount {
        // Keeps the space of the line until the keywords are counted.
        case nil: " "
        case 0: "No keywords yet"
        case let count?: DisplayText.count(count, "keyword")
        }
    }
}
