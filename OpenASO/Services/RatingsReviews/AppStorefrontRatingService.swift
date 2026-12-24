import Foundation
import OSLog
import SwiftData

final class AppStorefrontRatingService: Sendable {
    private static let fetchConcurrency = 4
    private let fetcher: AppStorefrontRatingFetcher

    init(httpClient: HTTPClient) {
        self.fetcher = AppStorefrontRatingFetcher(httpClient: httpClient)
    }

    /// The ratings of apps in one country, by App Store ID.
    struct Country: Sendable {
        let code: String
        let outcomes: [Int64: AppStorefrontRatingRefreshOutcome]
    }

    /// Looks up the ratings of apps in one country after another. One request
    /// brings the ratings of all apps in a country.
    /// - Parameter handle: Gets every country as soon as it is there, one at a time.
    func checkRatings(
        of appStoreIDs: [Int64],
        in storefronts: [String],
        handle: (Country) async throws -> Void
    ) async throws {
        try await withThrowingTaskGroup(of: Country.self) { group in
            var remaining = storefronts[...]
            var offline: OpenASOError?

            func startNext() {
                guard let storefront = remaining.popFirst() else { return }
                group.addTask { [offline, fetcher] in
                    // Every other country would wait for the same connection.
                    if let offline { return Country(code: storefront, error: offline, appStoreIDs: appStoreIDs) }
                    return try await fetcher.ratings(of: appStoreIDs, in: storefront)
                }
            }

            for _ in 0..<Self.fetchConcurrency { startNext() }
            while let country = try await group.next() {
                try Task.checkCancellation()
                offline = offline ?? country.outcomes.values.lazy.compactMap(\.error).first(where: \.isOffline)
                try await handle(country)
                startNext()
            }
        }
    }

    func persist(
        _ outcome: AppStorefrontRatingRefreshOutcome, for storeApp: StoreApp, in modelContext: ModelContext
    ) throws {
        try persist([outcome], storeApps: [storeApp.appStoreID: storeApp], in: modelContext)
    }

    /// Stores the ratings of one country with one set of lookups.
    func persist(
        _ outcomes: [AppStorefrontRatingRefreshOutcome],
        storeApps: [Int64: StoreApp],
        in modelContext: ModelContext
    ) throws {
        try RatingHistoryStore.ingest(
            outcomes.compactMap { $0.result.map { .init($0) } }, storeApps: storeApps, in: modelContext
        )
    }
}

private extension AppStorefrontRatingService.Country {
    init(code: String, error: OpenASOError, appStoreIDs: [Int64]) {
        self.init(code: code, outcomes: Dictionary(uniqueKeysWithValues: appStoreIDs.map {
            ($0, AppStorefrontRatingRefreshOutcome(storefront: code, result: nil, error: error))
        }))
    }
}

private struct AppStorefrontRatingFetcher: Sendable {
    /// Apple answers with 200 apps at most.
    private static let lookupLimit = 200

    private let httpClient: HTTPClient

    init(httpClient: HTTPClient) {
        self.httpClient = httpClient
    }

    /// Fails only when it was stopped. Otherwise each app has an outcome.
    func ratings(of appStoreIDs: [Int64], in storefront: String) async throws -> AppStorefrontRatingService.Country {
        var outcomes: [Int64: AppStorefrontRatingRefreshOutcome] = [:]
        var canAskElsewhere = appStoreIDs.count == 1
        for ids in appStoreIDs.batches(of: Self.lookupLimit) {
            do {
                outcomes.merge(try await lookUp(ids, in: storefront)) { $1 }
            } catch {
                try Task.checkCancellation()
                let isAborted = error is CancellationError || (error as? URLError)?.code == .cancelled
                let error = OpenASOError.map(error)
                if isAborted || error.isOffline { canAskElsewhere = false }
                OpenASOLog.ratings.error(
                    "Ratings lookup failed storefront=\(storefront, privacy: .public) apps=\(ids.count, privacy: .public) error=\(error.fullDescription, privacy: .public)"
                )
                for id in ids {
                    outcomes[id] = AppStorefrontRatingRefreshOutcome(storefront: storefront, result: nil, error: error)
                }
            }
        }
        // For several apps this would be a request for each of them. The next refresh asks again.
        if canAskElsewhere, let id = appStoreIDs.first, let error = outcomes[id]?.error {
            outcomes[id] = try await appStorePageOutcome(of: id, in: storefront, after: error)
        }
        return AppStorefrontRatingService.Country(code: storefront, outcomes: outcomes)
    }

    private func lookUp(
        _ appStoreIDs: [Int64], in storefront: String
    ) async throws -> [Int64: AppStorefrontRatingRefreshOutcome] {
        let (data, _) = try await data(for: makeITunesLookupRequest(appStoreIDs: appStoreIDs, storefront: storefront))
        let results: [ITunesLookupRatingsPayload]
        do {
            results = try Self.decoder.decode(ITunesLookupRatingsResponse.self, from: data).results
        } catch {
            throw OpenASOError.decodingFailed
        }
        let resultsByID = Dictionary(results.compactMap { result in result.trackId.map { ($0, result) } }) { first, _ in first }
        guard resultsByID.keys.allSatisfy(appStoreIDs.contains) else { throw OpenASOError.unexpectedResponse }

        let observedAt = Date.now
        return Dictionary(uniqueKeysWithValues: appStoreIDs.map { id in
            guard let result = resultsByID[id] else {
                return (id, AppStorefrontRatingRefreshOutcome(
                    storefront: storefront, result: nil, error: nil,
                    unavailabilityReason: "App \(id) is not available in \(storefront.uppercased())."
                ))
            }
            guard let ratingCount = result.userRatingCount else {
                return (id, AppStorefrontRatingRefreshOutcome(
                    storefront: storefront, result: nil,
                    error: .unexpectedResponse.with(details: "The lookup has no rating count.")
                ))
            }
            return (id, AppStorefrontRatingRefreshOutcome(
                storefront: storefront,
                result: AppStorefrontRatingResult(
                    appStoreID: id,
                    storefront: storefront,
                    ratingCount: ratingCount,
                    averageRating: result.averageUserRating,
                    ratingCounts: nil,
                    observedAt: observedAt,
                    source: .iTunesSearch
                ),
                error: nil
            ))
        })
    }

    private func appStorePageOutcome(
        of appStoreID: Int64, in storefront: String, after lookupError: OpenASOError
    ) async throws -> AppStorefrontRatingRefreshOutcome {
        do {
            let (data, response) = try await data(for: makeAppStoreRequest(appStoreID: appStoreID, storefront: storefront))
            let result = try parseAppStorePageRatings(
                data: data, appStoreID: appStoreID, storefront: storefront, finalURL: response.url
            )
            return AppStorefrontRatingRefreshOutcome(storefront: storefront, result: result, error: nil)
        } catch {
            try Task.checkCancellation()
            let mismatch = error as? AppStorefrontRatingStorefrontMismatch
            let pageError = mismatch.map {
                OpenASOError.unexpectedResponse(ErrorText(
                    "The App Store answered for another country. Try again in a few minutes.",
                    details: $0.localizedDescription
                ))
            } ?? OpenASOError.map(error)
            // The lookup is the main source. Its problem says more than a page without star counts.
            let isUnreadable = (error as? OpenASOError) == .decodingFailed
            return AppStorefrontRatingRefreshOutcome(
                storefront: storefront, result: nil, error: isUnreadable ? lookupError : pageError
            )
        }
    }

    private func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try Task.checkCancellation()
        let (data, response) = try await httpClient.data(for: request)
        try Task.checkCancellation()
        guard let response = response as? HTTPURLResponse else { throw OpenASOError.unexpectedResponse }
        guard (200 ..< 300).contains(response.statusCode) else {
            throw OpenASOError.status(response.statusCode, from: request.url?.host())
        }
        return (data, response)
    }

    private func parseAppStorePageRatings(
        data: Data,
        appStoreID: Int64,
        storefront normalizedStorefront: String,
        finalURL: URL?
    ) throws -> AppStorefrontRatingResult {
        guard let html = String(data: data, encoding: .utf8) else {
            OpenASOLog.ratings.error(
                "Ratings response was not UTF-8 storefront=\(normalizedStorefront, privacy: .public) appStoreID=\(appStoreID, privacy: .public) bytes=\(data.count, privacy: .public)"
            )
            throw OpenASOError.decodingFailed
        }

        let parser = AppStorefrontRatingParser()
        if let actualStorefront = parser.storefrontCode(html: html, responseURL: finalURL),
           actualStorefront != normalizedStorefront {
            throw AppStorefrontRatingStorefrontMismatch(
                expected: normalizedStorefront,
                actual: actualStorefront,
                finalURL: finalURL?.absoluteString
            )
        }

        guard let counts = parser.ratingCounts(in: html) else {
            OpenASOLog.ratings.error(
                "Ratings parser found no values storefront=\(normalizedStorefront, privacy: .public) appStoreID=\(appStoreID, privacy: .public) htmlBytes=\(data.count, privacy: .public) sample=\(String(html.prefix(240)), privacy: .private)"
            )
            throw OpenASOError.decodingFailed
        }
        OpenASOLog.ratings.debug(
            "Parsed ratings storefront=\(normalizedStorefront, privacy: .public) appStoreID=\(appStoreID, privacy: .public) ratingCount=\(counts.total.map(String.init) ?? "nil", privacy: .public) averageRating=\(counts.average.map { String(format: "%.2f", $0) } ?? "nil", privacy: .public)"
        )

        return AppStorefrontRatingResult(
            appStoreID: appStoreID,
            storefront: normalizedStorefront,
            ratingCount: counts.total,
            averageRating: counts.average,
            ratingCounts: counts,
            observedAt: .now,
            source: .appStorePage
        )
    }

    private func makeITunesLookupRequest(appStoreIDs: [Int64], storefront: String) throws -> URLRequest {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "itunes.apple.com"
        components.path = "/lookup"
        components.queryItems = [
            URLQueryItem(name: "id", value: appStoreIDs.map(String.init).joined(separator: ",")),
            URLQueryItem(name: "country", value: storefront)
        ]

        guard let url = components.url else {
            throw OpenASOError.unexpectedResponse
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue("application/json,text/javascript,*/*;q=0.8", forHTTPHeaderField: "Accept")
        return request
    }

    private func makeAppStoreRequest(appStoreID: Int64, storefront: String) throws -> URLRequest {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "apps.apple.com"
        components.path = "/\(storefront)/app/id\(appStoreID)"
        components.queryItems = [
            URLQueryItem(name: "l", value: "en-US")
        ]

        guard let url = components.url else {
            throw OpenASOError.unexpectedResponse
        }

        var request = URLRequest(url: url)
        request.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_6) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15",
            forHTTPHeaderField: "User-Agent"
        )
        request.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        return request
    }
}

private struct AppStorefrontRatingStorefrontMismatch: LocalizedError {
    let expected: String
    let actual: String
    let finalURL: String?

    var errorDescription: String? {
        "The App Store served \(actual.uppercased()) ratings for \(expected.uppercased())."
    }
}

private extension AppStorefrontRatingFetcher {
    static let decoder = JSONDecoder()
}

extension OpenASOError {
    /// Whether this Mac has no connection at all, so that asking again can't help.
    var isOffline: Bool { self == .offline && errorDescription == Self.offline.errorDescription }
}
