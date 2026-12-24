import Foundation

enum SearchRankingCrawl {
    static let fullKeywordRankingLimit = 200
}

struct ResolvedApp: Identifiable, Hashable, Sendable {
    let appStoreID: Int64
    let bundleID: String?
    let name: String
    let subtitle: String?
    let sellerName: String?
    let iconURLString: String?
    let releaseDate: Date?
    let currentVersionReleaseDate: Date?
    let version: String?
    let primaryGenreID: Int?
    let primaryGenreName: String?
    let supportedLanguageCodes: [String]
    let sellerURLString: String?
    let trackViewURLString: String?
    let screenshotURLs: [String]
    let ipadScreenshotURLs: [String]
    let appletvScreenshotURLs: [String]
    let defaultPlatform: AppPlatform

    init(
        appStoreID: Int64,
        bundleID: String?,
        name: String,
        subtitle: String? = nil,
        sellerName: String?,
        iconURLString: String? = nil,
        releaseDate: Date? = nil,
        currentVersionReleaseDate: Date? = nil,
        version: String? = nil,
        primaryGenreID: Int? = nil,
        primaryGenreName: String? = nil,
        supportedLanguageCodes: [String] = [],
        sellerURLString: String? = nil,
        trackViewURLString: String? = nil,
        screenshotURLs: [String] = [],
        ipadScreenshotURLs: [String] = [],
        appletvScreenshotURLs: [String] = [],
        defaultPlatform: AppPlatform
    ) {
        self.appStoreID = appStoreID
        self.bundleID = bundleID
        self.name = name
        self.subtitle = subtitle
        self.sellerName = sellerName
        self.iconURLString = iconURLString
        self.releaseDate = releaseDate
        self.currentVersionReleaseDate = currentVersionReleaseDate
        self.version = version
        self.primaryGenreID = primaryGenreID
        self.primaryGenreName = primaryGenreName
        self.supportedLanguageCodes = supportedLanguageCodes
        self.sellerURLString = sellerURLString
        self.trackViewURLString = trackViewURLString
        self.screenshotURLs = screenshotURLs
        self.ipadScreenshotURLs = ipadScreenshotURLs
        self.appletvScreenshotURLs = appletvScreenshotURLs
        self.defaultPlatform = defaultPlatform
    }

    var id: Int64 { appStoreID }
}

struct SearchRankingItem: Identifiable, Hashable, Sendable {
    var position: Int
    let appStoreID: Int64
    let bundleID: String?
    let name: String
    var subtitle: String?
    let sellerName: String?
    let iconURLString: String?
    let releaseDate: Date?
    let currentVersionReleaseDate: Date?
    let version: String?
    let primaryGenreID: Int?
    let primaryGenreName: String?
    let descriptionText: String?
    let releaseNotes: String?
    let supportedLanguageCodes: [String]
    let screenshotURLs: [String]
    let ipadScreenshotURLs: [String]
    let appletvScreenshotURLs: [String]
    let ratingCount: Int?
    let averageRating: Double?
    let platform: AppPlatform
    /// False for an app that is known only from the App Store's search page.
    /// The page has no category and no version, and its ratings are rounded
    /// ("4.8" and "15K"), so they must not end up in the rating history.
    let hasFullDetails: Bool

    init(
        position: Int,
        appStoreID: Int64,
        bundleID: String?,
        name: String,
        subtitle: String? = nil,
        sellerName: String?,
        iconURLString: String? = nil,
        releaseDate: Date? = nil,
        currentVersionReleaseDate: Date? = nil,
        version: String? = nil,
        primaryGenreID: Int? = nil,
        primaryGenreName: String? = nil,
        descriptionText: String? = nil,
        releaseNotes: String? = nil,
        supportedLanguageCodes: [String] = [],
        screenshotURLs: [String] = [],
        ipadScreenshotURLs: [String] = [],
        appletvScreenshotURLs: [String] = [],
        ratingCount: Int? = nil,
        averageRating: Double? = nil,
        platform: AppPlatform = .iphone,
        hasFullDetails: Bool = true
    ) {
        self.position = position
        self.appStoreID = appStoreID
        self.bundleID = bundleID
        self.name = name
        self.subtitle = subtitle
        self.sellerName = sellerName
        self.iconURLString = iconURLString
        self.releaseDate = releaseDate
        self.currentVersionReleaseDate = currentVersionReleaseDate
        self.version = version
        self.primaryGenreID = primaryGenreID
        self.primaryGenreName = primaryGenreName
        self.descriptionText = descriptionText
        self.releaseNotes = releaseNotes
        self.supportedLanguageCodes = supportedLanguageCodes
        self.screenshotURLs = screenshotURLs
        self.ipadScreenshotURLs = ipadScreenshotURLs
        self.appletvScreenshotURLs = appletvScreenshotURLs
        self.ratingCount = ratingCount
        self.averageRating = averageRating
        self.platform = platform
        self.hasFullDetails = hasFullDetails
    }

    var id: Int64 { appStoreID }
}

struct SearchRankingPage: Sendable {
    let items: [SearchRankingItem]
    let source: RankingSource
    let fallbackContext: SearchRankingFailureContext?

    init(
        items: [SearchRankingItem],
        source: RankingSource,
        fallbackContext: SearchRankingFailureContext? = nil
    ) {
        self.items = items
        self.source = source
        self.fallbackContext = fallbackContext
    }

    var resultCount: Int {
        items.count
    }
}

enum SearchRankingResponseFailure: String, Equatable, Sendable {
    case serializedServerDataMissing
    case decodingFailed
    case nonHTTPResponse
    case requestIntentMissing
    case requestIntentAmbiguous
    case pageShapeChanged
    case authoritativeShelfMissing
    case authoritativeShelfAmbiguous
    case malformedSearchResult
    case lookupHydrationIncomplete
}

enum SearchRankingFailureCategory: Equatable, Sendable {
    case transport(code: Int?)
    case httpStatus(Int)
    case response(SearchRankingResponseFailure)
    case provider
    case other
}

struct SearchRankingFailureContext: Equatable, Sendable {
    enum Provider: String, Equatable, Sendable {
        case appStoreWeb
        case iTunesFallback
    }

    let provider: Provider
    let category: SearchRankingFailureCategory
}

enum SearchRankingProviderError: LocalizedError, Sendable {
    case invalidStorefront(String)
    case invalidLimit
    case httpStatus(Int)
    case responseFailure(SearchRankingResponseFailure)
    case fallbackUnavailable(platform: AppPlatform, primary: SearchRankingFailureContext)
    /// The App Store's page gave its first apps, but the search service that
    /// knows the others failed. This is not a finished check: an app that is
    /// missing among the first apps can stand further down.
    case restUnavailable(firstApps: SearchRankingPage, cause: SearchRankingFailureContext)
    case allProvidersFailed(
        primary: SearchRankingFailureContext,
        fallback: SearchRankingFailureContext
    )

    var errorDescription: String? {
        cause.errorDescription
    }

    /// Why there are no ranks, for the person who waits for them.
    var cause: OpenASOError {
        switch self {
        case .invalidStorefront(let code):
            .providerUnavailable(
                "“\(code.uppercased())” isn't a country of the App Store. "
                    + "Remove the keyword and add it again with a country from the list."
            )
        case .invalidLimit:
            .providerUnavailable("Ask for 1 to \(SearchRankingCrawl.fullKeywordRankingLimit) results.")
        case .httpStatus(let status):
            SearchRankingFailureCategory.httpStatus(status).cause.error.with(details: "HTTP \(status)")
        case .responseFailure(let failure):
            SearchRankingFailureCategory.response(failure).cause.error.with(details: failure.rawValue)
        case .fallbackUnavailable(_, let failure), .restUnavailable(_, let failure):
            failure.category.cause.error.with(details: failure.technicalText)
        case .allProvidersFailed(let primary, let fallback):
            (primary.category.cause.order <= fallback.category.cause.order ? primary : fallback)
                .category.cause.error
                .with(details: "\(primary.technicalText), \(fallback.technicalText)")
        }
    }
}

private extension SearchRankingFailureCategory {
    /// If both sources failed, the cause with the lower order is told: first
    /// what a person can change, then what passes after a while, and last what
    /// needs an update of the app.
    var cause: (order: Int, error: OpenASOError) {
        switch self {
        case .transport(URLError.Code.notConnectedToInternet.rawValue):
            (1, .offline)
        // The App Store also answers with 403 when it gets too many requests.
        case .httpStatus(429), .httpStatus(403):
            (2, .rateLimited)
        case .httpStatus(500...):
            (3, .serversFailed)
        case .transport:
            (4, .networkUnavailable)
        // A search always has an address, whatever the keyword is.
        case .response, .httpStatus(404):
            (5, .decodingFailed)
        case .httpStatus, .provider, .other:
            (6, .unexpectedResponse)
        }
    }
}

private extension SearchRankingFailureContext {
    /// "HTTP 429 from itunes.apple.com"
    var technicalText: String {
        let problem = switch category {
        case .transport(let code): code.map { "NSURLErrorDomain \($0)" } ?? "No connection"
        case .httpStatus(let status): "HTTP \(status)"
        case .response(let failure): failure.rawValue
        case .provider, .other: "Unknown problem"
        }
        let host = switch provider {
        case .appStoreWeb: "apps.apple.com"
        case .iTunesFallback: "itunes.apple.com"
        }
        return "\(problem) from \(host)"
    }
}

struct ValidatedSearchRankingRequest: Sendable {
    let keyword: String
    let storefrontCode: String
    let platform: AppPlatform
    let limit: Int
}

enum SearchRankingRequestValidator {
    static func validate(
        keyword: String,
        storefrontCode: String,
        platform: AppPlatform,
        limit: Int
    ) throws -> ValidatedSearchRankingRequest {
        let normalizedKeyword = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedKeyword.isEmpty else {
            throw OpenASOError.emptyQuery
        }

        let normalizedStorefront = StorefrontCatalog.normalizedStorefrontCode(storefrontCode)
        // The list is empty when the app was started through a link to its
        // executable. Then two letters have to be enough.
        let isCountry = StorefrontCatalog.definitions.isEmpty
            ? normalizedStorefront.wholeMatch(of: #/[a-z]{2}/#) != nil
            : StorefrontCatalog.definitionsByCode[normalizedStorefront] != nil
        guard isCountry else {
            throw SearchRankingProviderError.invalidStorefront(storefrontCode)
        }

        guard (1 ... SearchRankingCrawl.fullKeywordRankingLimit).contains(limit) else {
            throw SearchRankingProviderError.invalidLimit
        }

        return ValidatedSearchRankingRequest(
            keyword: normalizedKeyword,
            storefrontCode: normalizedStorefront,
            platform: platform,
            limit: limit
        )
    }
}
