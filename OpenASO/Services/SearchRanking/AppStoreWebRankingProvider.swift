import Foundation

final class AppStoreWebRankingProvider: SearchRankingProvider {
    private let httpClient: any HTTPClient

    init(httpClient: any HTTPClient) {
        self.httpClient = httpClient
    }

    func search(
        keyword: String,
        storefrontCode: String,
        platform: AppPlatform,
        limit: Int
    ) async throws -> SearchRankingPage {
        let validatedRequest = try SearchRankingRequestValidator.validate(
            keyword: keyword,
            storefrontCode: storefrontCode,
            platform: platform,
            limit: limit
        )
        let request = try Self.urlRequest(for: validatedRequest)

        try Task.checkCancellation()
        let data = try await httpClient.searchData(for: request)
        try Task.checkCancellation()

        switch try AppStoreSearchPage.parse(data, request: validatedRequest) {
        case .complete(let items):
            return SearchRankingPage(items: items, source: .appStoreWeb)
        case .firstApps(let items):
            return SearchRankingPage(items: items, source: .appStoreWebFirst(items.count))
        case .appStoreIDs(let orderedAppStoreIDs):
            let items = try await hydrate(
                orderedAppStoreIDs: orderedAppStoreIDs,
                request: validatedRequest
            )
            return SearchRankingPage(items: items, source: .appStoreWeb)
        }
    }

    private func hydrate(
        orderedAppStoreIDs: [Int64],
        request: ValidatedSearchRankingRequest
    ) async throws -> [SearchRankingItem] {
        guard !orderedAppStoreIDs.isEmpty else { return [] }
        guard orderedAppStoreIDs.count <= SearchRankingCrawl.fullKeywordRankingLimit else {
            throw SearchRankingProviderError.responseFailure(.pageShapeChanged)
        }

        var components = URLComponents()
        components.scheme = "https"
        components.host = "itunes.apple.com"
        components.path = "/lookup"
        components.queryItems = [
            URLQueryItem(
                name: "id",
                value: orderedAppStoreIDs.map(String.init).joined(separator: ",")
            ),
            URLQueryItem(
                name: "entity",
                value: ITunesRankingSupport.entity(for: request.platform)
            ),
            URLQueryItem(name: "country", value: request.storefrontCode),
        ]
        guard let url = components.url else {
            throw SearchRankingProviderError.responseFailure(.pageShapeChanged)
        }

        var lookupRequest = URLRequest(url: url, timeoutInterval: 20)
        lookupRequest.setValue("application/json", forHTTPHeaderField: "Accept")

        try Task.checkCancellation()
        let data = try await httpClient.searchData(for: lookupRequest)
        try Task.checkCancellation()

        let payloads: [ITunesRankingPayload]
        do {
            payloads = try ITunesRankingSupport.decode(data)
        } catch {
            throw SearchRankingProviderError.responseFailure(.decodingFailed)
        }

        let requestedIDs = Set(orderedAppStoreIDs)
        var payloadByID: [Int64: ITunesRankingPayload] = [:]
        for payload in payloads {
            guard requestedIDs.contains(payload.trackId),
                  payload.trackId > 0,
                  payloadByID.updateValue(payload, forKey: payload.trackId) == nil else {
                throw SearchRankingProviderError.responseFailure(.malformedSearchResult)
            }
        }
        guard payloadByID.count == orderedAppStoreIDs.count else {
            throw SearchRankingProviderError.responseFailure(.lookupHydrationIncomplete)
        }

        try Task.checkCancellation()
        return try orderedAppStoreIDs.enumerated().map { index, appStoreID in
            guard let payload = payloadByID[appStoreID] else {
                throw SearchRankingProviderError.responseFailure(.lookupHydrationIncomplete)
            }
            return payload.searchRankingItem(
                position: index + 1,
                platform: request.platform
            )
        }
    }

    private static func urlRequest(
        for request: ValidatedSearchRankingRequest
    ) throws -> URLRequest {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "apps.apple.com"
        components.path = "/\(request.storefrontCode)/\(request.platform.appStorePathComponent)/search"
        components.queryItems = [URLQueryItem(name: "term", value: request.keyword)]

        guard let url = components.url else {
            throw SearchRankingProviderError.invalidStorefront(request.storefrontCode)
        }

        var urlRequest = URLRequest(url: url, timeoutInterval: 20)
        urlRequest.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
                + "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15",
            forHTTPHeaderField: "User-Agent"
        )
        urlRequest.setValue(
            "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
            forHTTPHeaderField: "Accept"
        )
        return urlRequest
    }
}
