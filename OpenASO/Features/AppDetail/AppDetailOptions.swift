import Foundation
import Observation

/// What the person chose on the pages of an app in one window. Each view reads only what it
/// shows, so that typing in a search field leaves the rest alone.
@Observable
@MainActor
final class AppDetailOptions {
    var workspaceView = AppDetailWorkspaceView.keywords
    var ratingsSection = RatingsSection.overview
    /// The chosen country, the same on all pages.
    var storefront = StorefrontFilter.all
    /// What the keyword page searches for.
    var searchText = ""
    /// What the list of reviews searches for.
    var reviewSearchText = ""
    var keywordState = KeywordWorkspaceState()
    /// How far the rating history goes back.
    var ratingsPeriod = Period.last12Months
    var reviewFilters = ReviewFilterState()
    /// Shows the sheet "Add Keywords".
    var isAddingKeywords = false
    /// Counts up when the search field on screen should get the cursor.
    private(set) var searchRequest = 0
    @ObservationIgnored private var keywordTables: [Int64: KeywordTableState] = [:]

    /// The table of an app stays as it is while other apps are open.
    func keywordTable(for appStoreID: Int64) -> KeywordTableState {
        if let table = keywordTables[appStoreID] { return table }
        let table = KeywordTableState()
        keywordTables[appStoreID] = table
        return table
    }

    /// Nil stands for all countries.
    var storefrontCode: String? {
        get { storefront.storefrontCode }
        set {
            storefront = newValue.map { .storefront(code: $0, title: StorefrontCatalog.country($0).title) } ?? .all
        }
    }

    /// Puts the cursor into the search field.
    func search() {
        if workspaceView == .ratings {
            ratingsSection = .reviews
        }
        searchRequest += 1
    }
}

@Observable
@MainActor
final class KeywordTableState {
    var sortOrder = KeywordWorkspaceOptions().sortOrder
    /// The IDs of the selected keywords.
    var selection: Set<String> = []
}

enum AppDetailWorkspaceView: String, CaseIterable, Identifiable {
    case keywords
    case ratings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .keywords:
            return "Keywords"
        case .ratings:
            return "Ratings"
        }
    }
}

/// The two halves of the ratings page.
enum RatingsSection: CaseIterable, Identifiable {
    case overview
    case reviews

    var id: Self { self }

    var title: String {
        switch self {
        case .overview: "Overview"
        case .reviews: "Reviews"
        }
    }
}
