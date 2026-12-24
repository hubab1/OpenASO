import Foundation
import SwiftData

/// Reads what Add App shows about the apps in the sidebar.
struct TrackedAppsReader: Sendable {
    let store: BackgroundModelStore?

    func appStoreIDs() async -> Set<Int64> {
        (try? await store?.read { context in
            Set(try context.fetch(FetchDescriptor<TrackedApp>()).map(\.appStoreID))
        }) ?? []
    }

    /// How many keywords all apps have in each country. Nil when there are none.
    func keywordCounts() async -> CountryCounts? {
        let counts = try? await store?.read { context in
            var descriptor = FetchDescriptor<TrackedAppKeyword>()
            descriptor.propertiesToFetch = [\.storefront]
            return try context.fetch(descriptor).reduce(into: [String: Int]()) { counts, keyword in
                counts[keyword.storefront, default: 0] += 1
            }
        }
        guard let counts, !counts.isEmpty else { return nil }
        return CountryCounts(title: "Keywords", values: counts)
    }
}
