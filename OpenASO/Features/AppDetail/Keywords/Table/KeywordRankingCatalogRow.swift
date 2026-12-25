import Foundation

/// Everything that is saved about one app in a ranking list. Values of the shown country come first, then those of the
/// United States, then those that every country shares.
struct KeywordRankingCatalogRow: Identifiable, Sendable {
    let item: KeywordRankingListItem
    let storeApp: StoreAppDisplayValue?
    let storefrontMetadata: AppStorefrontMetadataDisplayValue?
    let usMetadata: AppStorefrontMetadataDisplayValue?
    let latestRating: RatingLatestDisplayValue?
    let newRatings: NewRatings
    let countryLanguage: CountryLanguageAnswer

    init(
        item: KeywordRankingListItem,
        storeApp: StoreAppDisplayValue?,
        storefrontMetadata: AppStorefrontMetadataDisplayValue?,
        usMetadata: AppStorefrontMetadataDisplayValue?,
        latestRating: RatingLatestDisplayValue?,
        newRatings: NewRatings,
        countryLanguageCode: String?
    ) {
        self.item = item
        self.storeApp = storeApp
        self.storefrontMetadata = storefrontMetadata
        self.usMetadata = usMetadata
        self.latestRating = latestRating
        self.newRatings = newRatings
        countryLanguage = CountryLanguageAnswer(
            appLanguageCodes: storeApp?.supportedLanguageCodes ?? [],
            countryLanguageCode: countryLanguageCode
        )
    }

    var id: Int64 { item.id }
    var position: Int { item.position }
    var appStoreID: Int64 { item.appStoreID }
    var appName: String {
        trimmed(storefrontMetadata?.name)
            ?? trimmed(usMetadata?.name)
            ?? trimmed(storeApp?.name)
            ?? item.name
    }
    var subtitle: String? {
        // An empty one is known to be missing in this country.
        if storefrontMetadata?.subtitle == "" { return trimmed(item.subtitle) }
        return trimmed(storefrontMetadata?.subtitle)
            ?? trimmed(usMetadata?.subtitle)
            ?? trimmed(storeApp?.subtitle)
            ?? trimmed(item.subtitle)
    }
    var sellerName: String {
        trimmed(storefrontMetadata?.sellerName)
            ?? trimmed(usMetadata?.sellerName)
            ?? trimmed(storeApp?.sellerName)
            ?? trimmed(item.sellerName)
            ?? "Unknown Seller"
    }
    var iconURLString: String? {
        storefrontMetadata?.iconURLString
            ?? usMetadata?.iconURLString
            ?? storeApp?.iconURLString
            ?? item.iconURLString
    }
    var ratingCount: Int? { latestRating?.ratingCount }
    var averageRating: Double? { latestRating?.averageRating }
    var releaseDate: Date? { storefrontMetadata?.releaseDate ?? usMetadata?.releaseDate ?? storeApp?.releaseDate }
    var currentVersionReleaseDate: Date? {
        storefrontMetadata?.currentVersionReleaseDate
            ?? usMetadata?.currentVersionReleaseDate
            ?? storeApp?.currentVersionReleaseDate
    }
    /// Only those of the shown country, because developers show other pictures in other countries.
    var screenshots: [AppStoreScreenshotDisplayValue] { storefrontMetadata?.screenshots ?? [] }

    private func trimmed(_ value: String?) -> String? {
        let trimmedValue = value?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let trimmedValue, !trimmedValue.isEmpty else {
            return nil
        }
        return trimmedValue
    }
}

/// One app of a ranking list, as the check found it.
struct KeywordRankingListItem: Identifiable, Sendable {
    let id: Int64
    let position: Int
    let appStoreID: Int64
    let name: String
    let subtitle: String?
    let sellerName: String?
    let iconURLString: String?

    init(
        id: Int64,
        position: Int,
        appStoreID: Int64,
        name: String,
        subtitle: String?,
        sellerName: String?,
        iconURLString: String? = nil
    ) {
        self.id = id
        self.position = position
        self.appStoreID = appStoreID
        self.name = name
        self.subtitle = subtitle
        self.sellerName = sellerName
        self.iconURLString = iconURLString
    }

    init(result: KeywordRankingAppSummary) {
        self.init(
            id: result.appStoreID,
            position: result.position,
            appStoreID: result.appStoreID,
            name: result.name,
            subtitle: result.subtitle,
            sellerName: result.sellerName
        )
    }
}

struct StoreAppDisplayValue: Sendable {
    let appStoreID: Int64
    let name: String
    let subtitle: String?
    let sellerName: String?
    let iconURLString: String?
    let supportedLanguageCodes: [String]
    let releaseDate: Date?
    let currentVersionReleaseDate: Date?

    init(_ storeApp: StoreApp) {
        self.appStoreID = storeApp.appStoreID
        self.name = storeApp.name
        self.subtitle = storeApp.subtitle
        self.sellerName = storeApp.sellerName
        self.iconURLString = storeApp.iconURLString
        self.supportedLanguageCodes = storeApp.supportedLanguageCodes
        self.releaseDate = storeApp.releaseDate
        self.currentVersionReleaseDate = storeApp.currentVersionReleaseDate
    }
}

struct AppStorefrontMetadataDisplayValue: Sendable {
    let appStoreID: Int64
    let name: String
    let subtitle: String?
    let sellerName: String?
    let iconURLString: String?
    let releaseDate: Date?
    let currentVersionReleaseDate: Date?
    let screenshots: [AppStoreScreenshotDisplayValue]
    /// False for apps that were only seen in search results. Those come without screenshots, also if the app has some.
    let includesDetails: Bool

    init(_ metadata: AppStorefrontMetadata, screenshots: [ListingScreenshot] = []) {
        self.appStoreID = metadata.appStoreID
        self.name = metadata.name
        self.subtitle = metadata.subtitle
        self.sellerName = metadata.sellerName
        self.iconURLString = metadata.iconURLString
        self.releaseDate = metadata.releaseDate
        self.currentVersionReleaseDate = metadata.currentVersionReleaseDate
        self.screenshots = screenshots.map {
            AppStoreScreenshotDisplayValue($0, appStoreID: metadata.appStoreID, storefront: metadata.storefront)
        }
        self.includesDetails = metadata.source != .appStoreWebSearch
    }
}

struct RatingLatestDisplayValue: Sendable {
    let appStoreID: Int64
    let ratingCount: Int?
    let averageRating: Double?

    init(_ latest: LatestAppRating) {
        self.appStoreID = latest.appStoreID
        self.ratingCount = latest.ratingCount
        self.averageRating = latest.exactAverageRating
    }
}
