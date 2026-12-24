import Foundation

/// What refreshes could not update for an app. It belongs to that app, so that
/// it never shows up on the pages of another one. The page, the card in the
/// sidebar and the sign in the app's row all show this one value.
struct AppRefreshProblem: Equatable {
    /// The name of the app, for the card.
    private(set) var appName: String
    /// The keywords that got no new rank, by their IDs.
    private(set) var keywords: [String: ErrorText] = [:]
    /// How many keywords the refresh covered that found the failed ones.
    private(set) var keywordCount = 0
    /// Ratings or reviews of at least one country.
    private(set) var ratings: ErrorText?
    /// The countries without new ratings or reviews. Empty when nobody knows which ones they are.
    private(set) var ratingsCountries: Set<String> = []
    /// The popularity of at least one keyword.
    private(set) var popularity: ErrorText?
    /// Name, icon, price and other facts from the App Store. Only the daily refresh loads them.
    private(set) var information: ErrorText?
    /// Why the refresh could not run at all.
    private(set) var wholeRefresh: ErrorText?
    /// Comes from the daily refresh. Then the card "Last night" shows it.
    private(set) var isFromDailyRefresh = false

    init(_ error: any Error, appName: String = "") {
        self.appName = appName
        wholeRefresh = ErrorText(error)
    }

    /// Nil when everything worked.
    /// - Parameter previous: What did not work until now. The refresh may cover only a part of it.
    init?(_ result: AppDetailRefreshResult, of request: AppDetailRefreshRequest, after previous: AppRefreshProblem?) {
        appName = request.app.name
        let failedKeywords = result.keywordOutcomes.filter(\.failed).compactMap { outcome in
            outcome.error.map { (outcome.trackIdentityKey, ErrorText($0)) }
        }
        let failedRatings = result.ratingOutcomes.compactMap { outcome in outcome.error.map { (outcome.storefront, $0) } }
            + result.reviewOutcomes.compactMap { outcome in outcome.error.map { (outcome.storefront, $0) } }

        keywords = previous?.keywords ?? [:]
        request.trackIdentityKeys.forEach { keywords[$0] = nil }
        keywords.merge(failedKeywords) { $1 }
        keywordCount = max(keywords.count, request.trackIdentityKeys.count, previous?.keywordCount ?? 0)
        information = previous?.information
        popularity = previous?.popularity

        if request.refreshRatings || request.refreshReviews {
            // Another try of a few countries says nothing about the others.
            let checked = Set(request.storefrontSelection.codes).union(request.run?.storefronts ?? [])
            ratingsCountries = Set(failedRatings.map(\.0)).filter { StorefrontCatalog.definitionsByCode[$0] != nil }
                .union(previous?.ratingsCountries.subtracting(checked) ?? [])
            ratings = failedRatings.first.map { ErrorText($0.1) } ?? (ratingsCountries.isEmpty ? nil : previous?.ratings)
        } else {
            ratings = previous?.ratings
            ratingsCountries = previous?.ratingsCountries ?? []
        }

        let didRun = !result.keywordOutcomes.isEmpty || !result.ratingOutcomes.isEmpty || !result.reviewOutcomes.isEmpty
        if !didRun {
            wholeRefresh = result.firstError.map { ErrorText($0) }
        } else if !result.keywordOutcomes.isEmpty, request.refreshMetrics {
            // Popularity has no result of its own, only the first error of all.
            popularity = failedKeywords.isEmpty && failedRatings.isEmpty ? result.firstError.map { ErrorText($0) } : nil
        }
        if isEmpty { return nil }
    }

    /// - Parameter failure: What the daily refresh could not update.
    init(_ failure: FailedAppRefresh) {
        appName = failure.name
        isFromDailyRefresh = true
        let text = ErrorText(failure.message, details: failure.details)
        guard let parts = failure.parts else {
            wholeRefresh = text
            return
        }
        keywords = Dictionary(uniqueKeysWithValues: parts.keywordIDs.map { ($0, text) })
        keywordCount = keywords.count
        if parts.includesRatings {
            ratings = text
            ratingsCountries = parts.ratingsCountries
        }
        if parts.includesInformation { information = text }
    }

    /// Without a popularity any more, or with another reason.
    func updating(popularity: ErrorText?) -> AppRefreshProblem? {
        var problem = self
        problem.popularity = popularity
        return problem.isEmpty ? nil : problem
    }

    var withoutInformation: AppRefreshProblem? {
        var problem = self
        problem.information = nil
        return problem.isEmpty ? nil : problem
    }

    private var isEmpty: Bool {
        keywords.isEmpty && ratings == nil && popularity == nil && information == nil && wholeRefresh == nil
    }

    /// One of the reasons, for the page on screen.
    func reason(on page: AppDetailWorkspaceView) -> ErrorText? {
        switch page {
        case .keywords: wholeRefresh ?? keywords.min { $0.key < $1.key }?.value ?? popularity ?? information
        case .ratings: wholeRefresh ?? ratings
        }
    }

    /// What is left when a person closes the line on one page. Nil when that was all.
    func closed(on page: AppDetailWorkspaceView) -> AppRefreshProblem? {
        var problem = self
        problem.wholeRefresh = nil
        switch page {
        case .keywords:
            problem.keywords = [:]
            problem.popularity = nil
            problem.information = nil
        case .ratings:
            problem.ratings = nil
            problem.ratingsCountries = []
        }
        return problem.isEmpty ? nil : problem
    }
}

// MARK: - In the card

extension AppRefreshProblem {
    /// "4 of 36 keywords could not be updated". Counts, but gives no reason.
    var summary: String {
        if wholeRefresh != nil { return "Could not be updated" }
        var parts: [String] = []
        if !keywords.isEmpty {
            let count = keywords.count == keywordCount
                ? DisplayText.count(keywordCount, "keyword")
                : "\(keywords.count.formatted()) of \(DisplayText.count(keywordCount, "keyword"))"
            parts.append(count)
        }
        if ratings != nil {
            let countries = ratingsCountries.count
            let text = switch countries {
            case 0: "ratings and reviews"
            case 1: "ratings in \(CountryNames.inSentence(ratingsCountries.first ?? ""))"
            default: "ratings in \(DisplayText.count(countries, "country", "countries"))"
            }
            parts.append(text)
        }
        if popularity != nil { parts.append("popularity") }
        if information != nil { parts.append("App Store information") }
        let text = parts.englishList
        return "\(text.prefix(1).uppercased())\(text.dropFirst()) could not be updated"
    }

    /// What did not work and why, for a tooltip.
    var fullText: String { ([summary] + reasons.map(\.message)).joinedSentences }

    /// Each reason once.
    var reasons: [ErrorText] {
        let all = [wholeRefresh] + keywords.sorted { $0.key < $1.key }.map(\.value) + [ratings, popularity, information]
        return all.compactMap(\.self).reduce(into: []) { reasons, reason in
            if !reasons.contains(where: { $0.message == reason.message }) { reasons.append(reason) }
        }
    }

    /// The parts that "Try Again" loads.
    var failedParts: [AppRefreshPart] {
        if wholeRefresh != nil { return [.all] }
        var parts: [AppRefreshPart] = []
        if !keywords.isEmpty { parts.append(.keywords(Set(keywords.keys))) }
        if ratings != nil { parts.append(.ratings(ratingsCountries)) }
        if popularity != nil { parts.append(.popularity) }
        if information != nil { parts.append(.information) }
        return parts
    }
}

/// A part of what a refresh loads for an app.
enum AppRefreshPart: Equatable, Sendable {
    case all
    case keywords(Set<String>)
    /// Ratings and reviews of these countries. Empty for the countries of the app.
    case ratings(Set<String>)
    case popularity
    case information
}
