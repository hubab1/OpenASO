import AppKit
import Observation

/// What the person chose on the pages of an app in one window. Each view reads only what it
/// shows, so that typing in a search field leaves the rest alone.
@Observable
@MainActor
final class AppDetailOptions {
    @ObservationIgnored weak var pageAnchor: NSView?

    var workspaceView = AppDetailWorkspaceView.keywords {
        willSet {
            // On macOS 15, disabling a focused segmented picker can make AppKit
            // search for the next key view forever during SwiftUI's update.
            guard newValue != workspaceView, let window = pageAnchor?.window,
                  let picker = window.firstResponder as? NSSegmentedControl,
                  let content = window.contentView, picker.isDescendant(of: content) else { return }
            window.makeFirstResponder(nil)
        }
    }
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
    /// Count up when the search field of a page should get the cursor.
    private(set) var keywordSearchRequest = 0
    private(set) var reviewSearchRequest = 0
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

    /// Puts the cursor into the search field of the page on screen.
    func search() {
        switch workspaceView {
        case .keywords:
            keywordSearchRequest += 1
        case .ratings:
            ratingsSection = .reviews
            reviewSearchRequest += 1
        }
    }

    // MARK: - Search and filters

    /// What limits the list of keywords, for the line above the table.
    var keywordFilterTags: [KeywordFilterTag] {
        KeywordFilterTag.all(searchText: searchText, state: keywordState)
    }

    func remove(_ tag: KeywordFilterTag) {
        if tag.kind == .search {
            searchText = ""
        } else {
            keywordState.remove(tag.kind)
        }
    }

    func clearKeywordFilters() {
        searchText = ""
        keywordState.resetFilters()
    }

    /// Lists the keywords whose last check failed, and all of them.
    func showFailedChecks() {
        clearKeywordFilters()
        keywordState.showsOnlyFailedChecks = true
    }

    /// The next app starts with its complete lists. Country and periods stay,
    /// because their menus show them.
    func clearForNextApp() {
        clearKeywordFilters()
        reviewSearchText = ""
        reviewFilters = ReviewFilterState(period: reviewFilters.period)
    }
}

@Observable
@MainActor
final class KeywordTableState {
    var sortOrder = KeywordTableColumn.defaultSortOrder
    /// The IDs of the selected keywords.
    var selection: Set<String> = []
    /// Asks the table to scroll to the first of them.
    var revealsSelection = false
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
