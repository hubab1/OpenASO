import Foundation

/// Whether Apple Ads can give the popularity of keywords.
enum AppleAdsPopularityAccess {
    case connected
    /// It was connected, and a person has to sign in again.
    case expired
    /// Apple doesn't accept the saved key any more.
    case refused
    case missing
}

/// The line above a page: what did not work, or what is missing. There is
/// never more than one.
enum AppDetailMessage: Equatable {
    /// The last refresh could not run at all.
    case refreshFailed(ErrorText)
    /// The page still shows what it read before.
    case readingFailed(ErrorText)
    case keywordsNotRefreshed(KeywordFailures)
    case appleAdsExpired
    case appleAdsRefused
    case popularityNotRefreshed(ErrorText)
    case informationNotRefreshed(ErrorText)
    case appleAdsMissing
    case ratingsNotRefreshed(ErrorText)

    /// What the keyword page has to say, the most important first.
    /// - Parameters:
    ///   - failures: Nil when there are none, or when a person closed their line.
    ///   - offersAppleAds: Whether the page may suggest to connect Apple Ads.
    static func forKeywords(
        problem: AppRefreshProblem?,
        loadError: ErrorText?,
        failures: KeywordFailures?,
        appleAds: AppleAdsPopularityAccess,
        offersAppleAds: Bool
    ) -> AppDetailMessage? {
        if let error = problem?.wholeRefresh { return .refreshFailed(error) }
        if let loadError { return .readingFailed(loadError) }
        if let failures { return .keywordsNotRefreshed(failures) }
        if appleAds == .expired { return .appleAdsExpired }
        if appleAds == .refused { return .appleAdsRefused }
        if let error = problem?.popularity { return .popularityNotRefreshed(error) }
        if let error = problem?.information { return .informationNotRefreshed(error) }
        return appleAds == .missing && offersAppleAds ? .appleAdsMissing : nil
    }

    static func forRatings(problem: AppRefreshProblem?) -> AppDetailMessage? {
        if let error = problem?.wholeRefresh { return .refreshFailed(error) }
        return (problem?.ratings).map(AppDetailMessage.ratingsNotRefreshed)
    }

    /// Whether a card in the sidebar says it too, and has told VoiceOver about it.
    var isInSidebar: Bool {
        switch self {
        case .refreshFailed, .keywordsNotRefreshed, .popularityNotRefreshed, .informationNotRefreshed,
             .ratingsNotRefreshed: true
        case .readingFailed, .appleAdsExpired, .appleAdsRefused, .appleAdsMissing: false
        }
    }
}
