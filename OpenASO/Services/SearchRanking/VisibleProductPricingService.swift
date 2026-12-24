import Foundation

struct VisibleProductPrice: Equatable, Hashable, Sendable {
    let name: String
    let displayPrice: String
}

struct VisibleProductPriceResult: Equatable, Hashable, Sendable {
    let appStoreID: Int64
    let storefrontCode: String
    /// Empty only when the App Store page says that the app sells no purchases.
    let products: [VisibleProductPrice]
    let observedAt: Date
    let isPotentiallyIncomplete: Bool
    let isTruncated: Bool
}

enum VisibleProductPricingError: LocalizedError, Equatable, Sendable {
    case invalidAppStoreID
    case invalidStorefront
    case malformedResponse
    /// The page says that the app sells purchases, but has no list that can be read.
    case unreadablePurchases

    var errorDescription: String? {
        switch self {
        case .invalidAppStoreID:
            "The App Store ID is invalid."
        case .invalidStorefront:
            "Choose a country with an App Store."
        case .malformedResponse:
            "OpenASO couldn't read the App Store page. Try again later."
        case .unreadablePurchases:
            "OpenASO couldn't read the purchases on the App Store page. Try again later or look at the page."
        }
    }
}

/// Finds the in-app purchases that Apple lists on public App Store pages.
actor VisibleProductPricingService {
    static let maximumProductCount = 20
    static let defaultFreshnessInterval: TimeInterval = 6 * 60 * 60

    private struct CacheKey: Hashable {
        let appStoreID: Int64
        let storefrontCode: String
    }

    private struct CacheEntry {
        let result: VisibleProductPriceResult
        let fetchedAt: Date
    }

    private let httpClient: any HTTPClient
    private let freshnessInterval: TimeInterval
    private let now: @Sendable () -> Date
    private var cache: [CacheKey: CacheEntry] = [:]

    init(
        httpClient: any HTTPClient,
        freshnessInterval: TimeInterval = VisibleProductPricingService.defaultFreshnessInterval,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.httpClient = httpClient
        self.freshnessInterval = max(0, freshnessInterval)
        self.now = now
    }

    func products(
        for appStoreID: Int64,
        storefrontCode: String,
        forceRefresh: Bool = false
    ) async throws -> VisibleProductPriceResult {
        guard appStoreID > 0 else {
            throw VisibleProductPricingError.invalidAppStoreID
        }
        let storefront = try Self.validatedStorefrontCode(storefrontCode)
        let key = CacheKey(appStoreID: appStoreID, storefrontCode: storefront)
        let requestDate = now()

        if !forceRefresh,
           let entry = cache[key],
           requestDate.timeIntervalSince(entry.fetchedAt) < freshnessInterval {
            return entry.result
        }

        let request = try Self.request(
            appStoreID: appStoreID,
            storefrontCode: storefront
        )
        try Task.checkCancellation()
        let data = try await validatedData(for: request, using: httpClient)
        try Task.checkCancellation()

        var seenProducts = Set<VisibleProductPrice>()
        let products = try AppStorePurchaseReader.purchases(on: data, of: appStoreID)
            .filter { seenProducts.insert($0).inserted }
        let result = VisibleProductPriceResult(
            appStoreID: appStoreID,
            storefrontCode: storefront,
            products: Array(products.prefix(Self.maximumProductCount)),
            observedAt: requestDate,
            isPotentiallyIncomplete: true,
            isTruncated: products.count > Self.maximumProductCount
        )
        cache[key] = CacheEntry(result: result, fetchedAt: requestDate)
        return result
    }

    private static func request(
        appStoreID: Int64,
        storefrontCode: String
    ) throws -> URLRequest {
        // Asks for the English page, because a purchase then has the same name in every country.
        // The prices stay those of the country, written the way Apple writes them there.
        guard let url = URL(
            string: "https://apps.apple.com/\(storefrontCode)/app/id\(appStoreID)?l=en"
        ) else {
            throw VisibleProductPricingError.malformedResponse
        }

        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
                + "AppleWebKit/605.1.15 (KHTML, like Gecko) "
                + "Version/17.0 Safari/605.1.15",
            forHTTPHeaderField: "User-Agent"
        )
        request.setValue(
            "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
            forHTTPHeaderField: "Accept"
        )
        return request
    }

    private static func validatedStorefrontCode(
        _ storefrontCode: String
    ) throws -> String {
        let normalizedCode = StorefrontCatalog.normalizedStorefrontCode(storefrontCode)
        guard normalizedCode.count == 2,
              normalizedCode.unicodeScalars.allSatisfy(
                CharacterSet.lowercaseLetters.contains
              ) else {
            throw VisibleProductPricingError.invalidStorefront
        }
        return normalizedCode
    }
}
