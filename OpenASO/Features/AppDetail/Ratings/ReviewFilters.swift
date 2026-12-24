import Foundation

/// What limits the list of reviews, besides the country and the search.
struct ReviewFilterState: Equatable {
    var period = Period.allTime
    var stars = ReviewStars.all
    /// Only reviews without an answer. This counts for the person's own apps alone.
    var needsReply = false

    /// The choice in the menu for the stars, in words: "1, 2 Stars" or "Needs Reply".
    func menuTitle(offersNeedsReply: Bool) -> String {
        guard offersNeedsReply, needsReply else { return stars.title }
        return stars == .all ? "Needs Reply" : "\(stars.title), Needs Reply"
    }
}

/// The ticked numbers of stars. Without a tick all of them count.
struct ReviewStars: Hashable, Sendable {
    static let all = ReviewStars([])
    static let oneAndTwo = ReviewStars([1, 2])

    let levels: Set<Int>

    init(_ levels: Set<Int>) {
        self.levels = levels.isSuperset(of: 1...5) ? [] : levels
    }

    func toggling(_ level: Int) -> ReviewStars {
        ReviewStars(levels.symmetricDifference([level]))
    }

    /// "All Stars", "1 Star" or "1, 2 Stars".
    var title: String {
        if levels.isEmpty { return "All Stars" }
        return levels.sorted().map(String.init).joined(separator: ", ") + (levels == [1] ? " Star" : " Stars")
    }
}

/// Which reviews the list shows.
struct ReviewFilter: Hashable, Sendable {
    let appStoreID: Int64
    /// Nil for all countries.
    var storefrontCode: String?
    var period = Period.allTime
    var stars = ReviewStars.all
    var needsReply = false
    var searchText = ""

    /// Whether the menus for period and stars leave something out.
    var hasConditions: Bool { period != .allTime || stars != .all || needsReply }
}

extension ReviewFilter {
    /// What the person chose for an app. The list and the exported file follow it.
    @MainActor
    init(appStoreID: Int64, storefrontCode: String?, options: AppDetailOptions, canReply: Bool) {
        self.init(
            appStoreID: appStoreID,
            storefrontCode: storefrontCode,
            period: options.reviewFilters.period,
            stars: options.reviewFilters.stars,
            needsReply: options.reviewFilters.needsReply && canReply,
            searchText: options.reviewSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }
}
