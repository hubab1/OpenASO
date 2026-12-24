import Foundation

protocol SearchRankingProvider: Sendable {
    func search(keyword: String, storefrontCode: String, platform: AppPlatform, limit: Int) async throws -> SearchRankingPage
}

extension SearchRankingProvider {
    /// For a list that is shown and not saved. If only the first apps of the
    /// App Store's page could be loaded, it returns them. It still fails when
    /// the list has to tell the rank of an app that is not among them, because
    /// that app can stand further down.
    func searchForList(
        keyword: String,
        storefrontCode: String,
        platform: AppPlatform,
        limit: Int,
        rankOf appStoreID: Int64? = nil
    ) async throws -> SearchRankingPage {
        do {
            return try await search(
                keyword: keyword,
                storefrontCode: storefrontCode,
                platform: platform,
                limit: limit
            )
        } catch SearchRankingProviderError.restUnavailable(let page, _)
            where appStoreID == nil || page.items.contains(where: { $0.appStoreID == appStoreID }) {
            return page
        }
    }
}

extension HTTPClient {
    /// The body of a good answer. A bad one keeps its status, because the
    /// status decides which cause is told when both sources fail.
    func searchData(for request: URLRequest) async throws -> Data {
        let (data, response) = try await data(for: request)
        guard let response = response as? HTTPURLResponse else {
            throw SearchRankingProviderError.responseFailure(.nonHTTPResponse)
        }
        guard (200 ..< 300).contains(response.statusCode) else {
            throw SearchRankingProviderError.httpStatus(response.statusCode)
        }
        return data
    }
}

extension URLComponents {
    /// `queryItems` leaves "+" as it is, and Apple reads that as a space: a
    /// search for "c++" would find the apps for "c".
    mutating func setSearch(_ items: [URLQueryItem]) {
        queryItems = items
        percentEncodedQuery = percentEncodedQuery?.replacing("+", with: "%2B")
    }
}

enum SearchRankingProviderFactory {
    static func makeProduction(httpClient: any HTTPClient) -> any SearchRankingProvider {
        PrimaryFallbackSearchRankingProvider(
            primary: AppStoreWebRankingProvider(httpClient: httpClient),
            fallback: ITunesSearchFallbackProvider(httpClient: httpClient)
        )
    }
}
