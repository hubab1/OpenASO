import Foundation

/// What the keyword page shows below its numbers.
enum KeywordPageContent: Equatable {
    case loading
    /// The database could not be read.
    case unreadable(ErrorText)
    /// The app has no keywords at all.
    case noKeywords
    /// It only has keywords in other countries.
    case noneInCountry(otherCount: Int)
    /// The search or the filters hide all keywords.
    case noMatches
    case table

    /// - Parameters:
    ///   - appKeywordCount: Nil until the keywords of the app were read.
    ///   - keywordCount: The keywords in the chosen country.
    ///   - matchCount: Those of them that match the search and the filters.
    init(appKeywordCount: Int?, loadError: ErrorText?, keywordCount: Int, matchCount: Int) {
        guard let appKeywordCount else {
            self = loadError.map(KeywordPageContent.unreadable) ?? .loading
            return
        }
        self = if appKeywordCount == 0 {
            .noKeywords
        } else if keywordCount == 0 {
            .noneInCountry(otherCount: appKeywordCount)
        } else if matchCount == 0 {
            .noMatches
        } else {
            .table
        }
    }
}

extension KeywordPageContent {
    /// "Otter has no keywords in Germany, but 4 in other countries."
    static func noneInCountryText(appName: String, country: String, otherCount: Int) -> String {
        let others = otherCount == 1 ? "1 in another country" : "\(otherCount.formatted()) in other countries"
        return "\(appName) has no keywords in \(country), but \(others)."
    }
}
