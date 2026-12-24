import Foundation
import SwiftData

/// An app in OpenASO that a person can choose for Web Access.
struct AppleAdsOwnApp: Identifiable, Equatable, Sendable {
    let id: Int64
    let name: String

    /// All apps in the order of the sidebar.
    static func all(in modelContext: ModelContext) throws -> [AppleAdsOwnApp] {
        let apps = FetchDescriptor<TrackedApp>(sortBy: [
            SortDescriptor(\.sidebarSortOrder),
            SortDescriptor(\.appStoreID)
        ])
        return try modelContext.fetch(apps).map { AppleAdsOwnApp(id: $0.appStoreID, name: $0.storeApp.name) }
    }

    /// The App Store ID in a typed number or in a link to the App Store.
    static func id(in text: String) -> Int64? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = text.firstMatch(of: /\/id([0-9]+)/)?.1 ?? text[...]
        guard digits.allSatisfy({ ("0"..."9").contains($0) }), let id = Int64(digits), id > 0 else { return nil }
        return id
    }
}
