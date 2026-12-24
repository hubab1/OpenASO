import Foundation

/// What the person chose on the page "All Apps".
struct AllAppsOptions: Equatable {
    /// Nil since the last check.
    var period: Period?
    var searchText = ""
    /// Nil stands for all countries.
    var storefrontCode: String?
    /// Nil stands for all apps.
    var appStoreID: Int64?
    /// Lists only the keywords that did this.
    var change: KeywordChange?

    var hasFilters: Bool { self != AllAppsOptions(period: period) }

    /// The period stays, because its menu shows it.
    mutating func clearFilters() { self = AllAppsOptions(period: period) }

    fileprivate func matches(_ row: AllAppsRow) -> Bool {
        let searchText = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return (searchText.isEmpty || row.keyword.track.term.localizedStandardContains(searchText))
            && (storefrontCode == nil || storefrontCode == row.keyword.track.storefront)
            && (appStoreID == nil || appStoreID == row.app.id)
    }
}

/// What the page shows for a set of options.
struct AllAppsPage: Equatable {
    /// A number above the table. It lists exactly the keywords it counts.
    struct Figure: Identifiable, Equatable {
        let change: KeywordChange
        let count: Int
        /// The number without any filter. It decides how much room there is.
        let total: Int

        var id: KeywordChange { change }
    }

    let rows: [AllAppsRow]
    let figures: [Figure]
    /// The apps and countries in which something moved, for their menus.
    let apps: [AllAppsApp]
    let countryCounts: [String: Int]

    init(_ content: AllAppsContent, options: AllAppsOptions, sortOrder: [KeyPathComparator<AllAppsRow>]) {
        // The numbers leave out their own filter, so one click changes to another number.
        let matching = content.rows.filter(options.matches)
        rows = matching
            .filter { options.change == nil || options.change == $0.change }
            .sorted(using: sortOrder + Self.lastComparators)
        figures = [.up, .down, .droppedOut, .new].map { change in
            Figure(
                change: change,
                count: matching.count { $0.change == change },
                total: content.rows.count { $0.change == change }
            )
        }
        let appIDs = Set(content.rows.map(\.app.id))
        apps = content.apps.filter { appIDs.contains($0.id) || $0.id == options.appStoreID }
        countryCounts = content.rows.reduce(into: [:]) { $0[$1.keyword.track.storefront, default: 0] += 1 }
    }

    /// Rows with the same value keep one order.
    private static let lastComparators: [KeyPathComparator<AllAppsRow>] = [
        KeyPathComparator(\.appSortValue, comparator: .localizedStandard),
        KeyPathComparator(\.keywordSortValue, comparator: .localizedStandard),
        KeyPathComparator(\.countrySortValue, comparator: .localizedStandard),
        KeyPathComparator(\.id)
    ]
}
