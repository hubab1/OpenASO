import Foundation

/// What the page says when the list has no reviews, and what helps.
struct ReviewEmptyState: Equatable {
    enum Action: String {
        case refresh = "Refresh Reviews"
        case showAllCountries = "Show All Countries"
        case clearSearch = "Clear Search"
        case showAllReviews = "Show All Reviews"
    }

    let title: String
    var text: String?
    let systemImage: String
    let actions: [Action]

    init(filter: ReviewFilter, summary: ReviewSummary) {
        let country = filter.storefrontCode.map(Self.nameInSentence)

        if summary.totalCount == 0 {
            title = "No Reviews Yet"
            text = "A refresh loads the reviews from the App Store."
            systemImage = "text.bubble"
            actions = [.refresh]
        } else if let country, !summary.countryHasReviews {
            title = "No reviews in \(country) yet"
            systemImage = "text.bubble"
            actions = [.showAllCountries]
        } else if !filter.searchText.isEmpty {
            title = "No reviews contain “\(filter.searchText)”"
            systemImage = "magnifyingglass"
            if filter.hasConditions {
                text = "Period or stars also leave out reviews."
                actions = [.clearSearch, .showAllReviews]
            } else {
                text = country.map { "Only reviews in \($0) were searched." }
                actions = country == nil ? [.clearSearch] : [.clearSearch, .showAllCountries]
            }
        } else if filter.needsReply, filter.period == .allTime, filter.stars == .all {
            title = "No Reviews Need a Reply"
            text = country.map { "You answered all reviews in \($0)." } ?? "You answered all reviews."
            systemImage = "checkmark.bubble"
            actions = [.showAllReviews]
        } else {
            title = "No Matching Reviews"
            text = country.map { "Period or stars leave out all reviews in \($0)." } ?? "Period or stars leave out all reviews."
            systemImage = "line.3.horizontal.decrease.circle"
            actions = [.showAllReviews]
        }
    }

    /// "Germany", but "the United States".
    private static func nameInSentence(ofCountry code: String) -> String {
        let country = StorefrontCatalog.country(code)
        let codesWithArticle: Set = [
            "ae", "bs", "cd", "cg", "cz", "do", "fm", "gb", "gm", "ky", "mv", "nl", "ph", "sb", "sc", "tc", "us", "vg"
        ]
        return codesWithArticle.contains(country.code) ? "the \(country.name)" : country.name
    }
}

/// How far a refresh has come that brings reviews of the open app.
struct ReviewLoading: Equatable {
    let completed: Int
    let total: Int

    init?(_ refresh: AppRefreshProgress?, appStoreID: Int64) {
        guard let refresh, refresh.phase.isRunning, refresh.appStoreID == appStoreID else { return nil }
        let reviews = refresh.reviewsProgress
        guard reviews.status == .pending || reviews.status == .running else { return nil }
        completed = reviews.completed
        total = reviews.total
    }

    /// App Store Connect sends the reviews of all countries at once.
    var text: String {
        total > 1
            ? "Loading reviews, \(completed.formatted()) of \(DisplayText.count(total, "country", "countries"))"
            : "Loading reviews…"
    }
}
