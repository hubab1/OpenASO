import Foundation

/// An app in the table of a ranking list, with everything its cells show.
struct KeywordRankingTableRow: Identifiable, Equatable, Sendable {
    /// The App Store ID.
    let id: Int64
    let rank: Int
    let name: String
    /// The subtitle, or the developer of an app without one.
    let detail: String
    let sellerName: String
    let iconURLString: String?
    /// Counts how often the App Store info of the app was refreshed while OpenASO runs.
    let revision: UInt64
    let tag: AppTag?
    let isTicked: Bool
    let ratingCount: Int?
    let averageRating: Double?
    let price: RankedAppPriceResult?
    let newRatings: NewRatings
    let countryLanguage: CountryLanguageAnswer
    let releaseDate: Date?
    let updateDate: Date?
    /// Nil while they are not read from the store yet.
    let screenshots: [AppStoreScreenshotDisplayValue]?
    /// Whether the App Store page of the app was read. Search results come without screenshots.
    let hasPageDetails: Bool

    var newRatingCount: Int? { newRatings.total }
    var languageSortValue: Int? { countryLanguage.sortValue }

    var priceAmount: Decimal? {
        switch price?.value {
        case .free: 0
        case .paid(let amount, _, _): amount
        case .unavailable, nil: nil
        }
    }

    /// For the search field above the list. It only looks at what the row shows, so that every result explains itself.
    func matches(_ searchText: String) -> Bool {
        let searchText = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return searchText.isEmpty || [name, detail].contains { $0.localizedStandardContains(searchText) }
    }
}
