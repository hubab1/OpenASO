import AppleAdsClient
import Foundation
import HTTPTypes
import OpenAPIRuntime
import Synchronization

struct AppleAdsPlatformAccount: Codable, Equatable, Identifiable, Sendable {
    let id: Int64
    let name: String
    let orgID: Int64?
    let roles: [String]
}

struct AppleAdsPlatformConnection: Codable, Equatable, Sendable {
    let userID: Int64?
    let orgID: Int64?
    let accounts: [AppleAdsPlatformAccount]
    let selectedAdAccountID: Int64

    func applying(to credentials: AppleAdsCredentials) -> AppleAdsCredentials {
        AppleAdsCredentials(
            clientID: credentials.clientID,
            teamID: credentials.teamID,
            keyID: credentials.keyID,
            privateKey: credentials.privateKey,
            orgID: orgID.map(String.init) ?? credentials.orgID,
            adAccountID: String(selectedAdAccountID)
        )
    }
}

struct AppleAdsPlatformCampaignSummary: Codable, Equatable, Identifiable, Sendable {
    let id: Int64
    let name: String
    let status: String?
    let displayStatus: String?
    let promotedObjectID: String?
    let modifiedAt: Date?
}

/// Some of the campaigns of an ad account, and how many it has in total.
struct AppleAdsPlatformCampaignPage: Equatable, Sendable {
    let campaigns: [AppleAdsPlatformCampaignSummary]
    /// Nil when Apple did not say it.
    let totalCount: Int?
}

struct AppleAdsSearchTermPopularity: Codable, Equatable, Identifiable, Sendable {
    let searchTerm: String
    let countryOrRegion: String
    let genre: String
    let week: String?
    let month: String?
    let rankInGenre: Int?
    let popularityInGenre: Int?
    let popularity1to100: Int?
    let popularity1to5: Int?

    var id: String {
        [countryOrRegion, normalizedSearchTerm, week ?? month ?? "", genre]
            .joined(separator: "|")
    }

    var normalizedSearchTerm: String {
        Self.normalized(searchTerm)
    }

    static func normalized(_ searchTerm: String) -> String {
        searchTerm.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

/// Apple's suggestion-context score is distinct from country-wide search popularity.
struct AppleAdsKeywordSuggestion: Codable, Equatable, Sendable {
    let keyword: String
    let suggestionScore: Int?
}

struct AppleAdsSearchTermPopularityWindow: Codable, Equatable, Sendable {
    let start: String
    let end: String

    /// The latest weeks that Apple has already published. A week ends on Saturday
    /// and comes out on the Monday after it, at 07:00 UTC.
    static func publishedWeeks(asOf date: Date, weekCount: Int) -> AppleAdsSearchTermPopularityWindow {
        recentCompletedWeeks(asOf: date.addingTimeInterval(-31 * 60 * 60), weekCount: weekCount)
    }

    static func recentCompletedWeeks(
        asOf date: Date,
        weekCount: Int = 4
    ) -> AppleAdsSearchTermPopularityWindow {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let startOfToday = calendar.startOfDay(for: date)
        let weekday = calendar.component(.weekday, from: startOfToday)
        let daysSinceCompletedSaturday = weekday == 7 ? 7 : weekday
        let end = calendar.date(
            byAdding: .day,
            value: -daysSinceCompletedSaturday,
            to: startOfToday
        )!
        let start = calendar.date(
            byAdding: .day,
            value: -(max(1, weekCount) * 7 - 1),
            to: end
        )!

        return AppleAdsSearchTermPopularityWindow(
            start: Self.dateString(start, calendar: calendar),
            end: Self.dateString(end, calendar: calendar)
        )
    }

    private static func dateString(_ date: Date, calendar: Calendar) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return String(
            format: "%04d-%02d-%02d",
            components.year ?? 0,
            components.month ?? 0,
            components.day ?? 0
        )
    }
}

struct AppleAdsPlatformCoverage: Codable, Equatable, Sendable {
    struct Family: Codable, Equatable, Identifiable, Sendable {
        let id: String
        let title: String
        let operationCount: Int
    }

    let clientVersion: String
    let baseURL: String
    let operationCount: Int
    let families: [Family]

    static let current = AppleAdsPlatformCoverage(
        clientVersion: "1.109.0",
        baseURL: "https://api.ads.apple.com/v1",
        operationCount: 99,
        families: [
            Family(id: "accounts", title: "Accounts & access", operationCount: 8),
            Family(id: "apps", title: "Apps & eligibility", operationCount: 6),
            Family(id: "maps", title: "Maps brands & locations", operationCount: 14),
            Family(id: "campaigns", title: "Campaigns & ad groups", operationCount: 13),
            Family(id: "targeting", title: "Keywords & targeting", operationCount: 17),
            Family(id: "creative", title: "Ads, creatives & assets", operationCount: 15),
            Family(id: "reporting", title: "Reports & impression share", operationCount: 12),
            Family(id: "optimization", title: "Insights, recommendations & suggestions", operationCount: 14),
        ]
    )
}

protocol AppleAdsPlatformAPI: Sendable {
    var coverage: AppleAdsPlatformCoverage { get }

    func verify(credentials: AppleAdsCredentials) async throws -> AppleAdsPlatformConnection

    func searchOwnedApps(
        named query: String?,
        using credentials: AppleAdsCredentials,
        limit: Int
    ) async throws -> [AppleAdsPromotedApp]

    func listCampaigns(
        using credentials: AppleAdsCredentials,
        limit: Int
    ) async throws -> [AppleAdsPlatformCampaignSummary]

    /// The campaigns after the first `offset` ones, those that changed last first.
    func campaignPage(
        using credentials: AppleAdsCredentials,
        offset: Int,
        limit: Int
    ) async throws -> AppleAdsPlatformCampaignPage

    func searchTermPopularity(
        for searchTerms: [String],
        countryOrRegion: String,
        window: AppleAdsSearchTermPopularityWindow,
        using credentials: AppleAdsCredentials
    ) async throws -> [AppleAdsSearchTermPopularity]

    func keywordSuggestions(
        appStoreID: Int64,
        countryOrRegion: String,
        seedKeyword: String?,
        limit: Int,
        offset: Int,
        using credentials: AppleAdsCredentials
    ) async throws -> [AppleAdsKeywordSuggestion]
}

extension AppleAdsPlatformAPI {
    /// For stand-ins that have all their campaigns at hand.
    func campaignPage(
        using credentials: AppleAdsCredentials,
        offset: Int,
        limit: Int
    ) async throws -> AppleAdsPlatformCampaignPage {
        let campaigns = try await listCampaigns(using: credentials, limit: .max)
        return AppleAdsPlatformCampaignPage(
            campaigns: Array(campaigns.dropFirst(offset).prefix(limit)),
            totalCount: campaigns.count
        )
    }
}

/// Sends generated client requests through the provider pipeline, so Platform API
/// calls share its pacing, retry, and refresh observation behavior.
struct AppleAdsHTTPClientTransport: ClientTransport {
    private static let maximumRequestBodyBytes = 5_000_000

    let httpClient: any HTTPClient
    /// Gets every answer that is not a success. The generated client does not pass on its status.
    var didFail: @Sendable (AppleAdsFailedResponse) -> Void = { _ in }

    func send(
        _ request: HTTPRequest,
        body: HTTPBody?,
        baseURL: URL,
        operationID: String
    ) async throws -> (HTTPResponse, HTTPBody?) {
        var urlRequest = try await Self.urlRequest(for: request, body: body, baseURL: baseURL)
        urlRequest.cachePolicy = .reloadIgnoringLocalCacheData
        urlRequest.httpShouldHandleCookies = false

        let (data, response) = try await httpClient.data(for: urlRequest)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw OpenASOError.unexpectedResponse
        }
        if !(200 ..< 300).contains(httpResponse.statusCode) {
            didFail(AppleAdsFailedResponse(statusCode: httpResponse.statusCode, body: data))
        }
        return (Self.response(from: httpResponse), HTTPBody(data))
    }

    private static func urlRequest(
        for request: HTTPRequest,
        body: HTTPBody?,
        baseURL: URL
    ) async throws -> URLRequest {
        guard let url = URL(string: baseURL.absoluteString + (request.path ?? "")) else {
            throw OpenASOError.unexpectedResponse
        }

        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = request.method.rawValue
        for field in request.headerFields {
            urlRequest.addValue(field.value, forHTTPHeaderField: field.name.rawName)
        }
        if let body {
            urlRequest.httpBody = try await Data(collecting: body, upTo: maximumRequestBodyBytes)
        }
        return urlRequest
    }

    private static func response(from response: HTTPURLResponse) -> HTTPResponse {
        var headerFields = HTTPFields()
        for (name, value) in response.allHeaderFields {
            guard let name = name as? String,
                  let value = value as? String,
                  let fieldName = HTTPField.Name(name) else { continue }
            headerFields.append(HTTPField(name: fieldName, value: value))
        }
        return HTTPResponse(
            status: HTTPResponse.Status(code: response.statusCode),
            headerFields: headerFields
        )
    }
}

/// An answer from Apple Ads that is not a success.
struct AppleAdsFailedResponse: CustomStringConvertible, Equatable, Sendable {
    let statusCode: Int
    /// What Apple writes about it.
    let message: String?

    init(statusCode: Int, body: Data) {
        self.statusCode = statusCode
        let decoder = JSONDecoder()
        let error = (try? decoder.decode(Components.Schemas.ErrorResponse.self, from: body))?.error
            ?? (try? decoder.decode(Components.Schemas._Error.self, from: body))
        let messages = [error?.message] + (error?.details ?? []).map(\.message)
        message = messages.compactMap { $0?.nilIfEmpty }.joined(separator: " ").nilIfEmpty ?? error?.code
    }

    var description: String {
        "HTTP \(statusCode)" + (message.map { ": \($0)" } ?? "")
    }
}

struct OfficialAppleAdsPlatformAPI: AppleAdsPlatformAPI {
    let coverage = AppleAdsPlatformCoverage.current
    private let httpClient: any HTTPClient

    init(httpClient: any HTTPClient = URLSessionHTTPClient()) {
        self.httpClient = httpClient
    }

    func keywordSuggestions(
        appStoreID: Int64,
        countryOrRegion: String,
        seedKeyword: String?,
        limit: Int,
        offset: Int,
        using credentials: AppleAdsCredentials
    ) async throws -> [AppleAdsKeywordSuggestion] {
        guard appStoreID > 0 else { throw OpenASOError.invalidAppStoreID }
        let credentials = try await credentialsWithAccount(try validated(credentials))
        let accountID = try requiredAdAccountID(from: credentials)
        let countryCode = countryOrRegion.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard countryCode.utf8.count == 2,
              countryCode.utf8.allSatisfy({ (65...90).contains($0) }) else {
            throw OpenASOError.providerUnavailable("Enter a two-letter Apple Ads country or region code.")
        }
        let limit = max(1, min(limit, 50))
        let request = Self.keywordSuggestionsRequest(
            appStoreID: appStoreID,
            countryCode: countryCode,
            seedKeyword: seedKeyword,
            limit: limit,
            offset: offset
        )
        return try await perform(credentials: credentials) { client in
            try Task.checkCancellation()
            let payload = try await client.queryKeywordSuggestions(
                headers: .init(xApContext: XApContext(adAccountID: accountID).rawValue),
                body: .json(request)
            ).ok.body.json
            if let error = payload.value1.error {
                throw OpenASOError.providerUnavailable(
                    "Apple Ads keyword suggestions: \(error.message ?? "The provider returned an error.")"
                )
            }
            var seen = Set<String>()
            return (payload.value2.result ?? []).compactMap { row in
                guard let keyword = row.text?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !keyword.isEmpty,
                      seen.insert(AppleAdsSearchTermPopularity.normalized(keyword)).inserted else { return nil }
                return AppleAdsKeywordSuggestion(
                    keyword: keyword,
                    suggestionScore: row.popularity.map(Int.init)
                )
            }
            .sorted { left, right in
                if left.suggestionScore != right.suggestionScore {
                    return (left.suggestionScore ?? -1) > (right.suggestionScore ?? -1)
                }
                return left.keyword < right.keyword
            }
            .prefix(limit)
            .map { $0 }
        }
    }

    static func keywordSuggestionsRequest(
        appStoreID: Int64,
        countryCode: String,
        seedKeyword: String?,
        limit: Int,
        offset: Int = 0
    ) -> Components.Schemas.RecommendationQueryRequest {
        var filters: [Components.Schemas.RecommendationFilterCondition] = [
            .init(field: "promotedObjectId", _operator: .equals, value: [String(appStoreID)]),
            .init(field: "promotedObjectType", _operator: .equals, value: ["APPSTORE_APP"]),
            .init(field: "countriesOrRegions", _operator: ._in, value: [countryCode]),
        ]
        if let seed = seedKeyword?.trimmingCharacters(in: .whitespacesAndNewlines), !seed.isEmpty {
            filters.append(.init(field: "terms", _operator: ._in, value: [seed]))
        }
        // The live suggestions endpoint rejects sorting by popularity. Sort the
        // bounded returned page locally, retaining the seed/request context.
        return .init(
            pagination: .init(offset: Int32(max(0, min(offset, 1_000))), pageSize: Int32(max(1, min(limit, 50)))),
            sorting: nil,
            filters: filters
        )
    }

    func verify(credentials: AppleAdsCredentials) async throws -> AppleAdsPlatformConnection {
        let credentials = try validated(credentials)

        return try await perform(credentials: credentials) { client in
            let mePayload = try await client.getMe().ok.body.json
            let aclPayload = try await client.getUserAcls().ok.body.json
            let accounts = (aclPayload.result?.acls ?? []).compactMap { acl -> AppleAdsPlatformAccount? in
                guard let account = acl.adAccount, let id = account.id else { return nil }
                return AppleAdsPlatformAccount(
                    id: id,
                    name: account.name?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
                        ?? "Ad account \(id)",
                    orgID: account.orgId,
                    roles: (acl.roles ?? []).sorted()
                )
            }
            .sorted { left, right in
                left.name.localizedCaseInsensitiveCompare(right.name) == .orderedAscending
            }

            guard !accounts.isEmpty else {
                throw OpenASOError.providerUnavailable(
                    "Your key works, but it can't open an ad account. Give its API user a role in Apple Ads."
                )
            }

            let requestedAccountID = Int64(credentials.adAccountID)
            let selectedAccountID = accounts.first(where: { $0.id == requestedAccountID })?.id
                ?? accounts[0].id

            return AppleAdsPlatformConnection(
                userID: mePayload.result?.userId,
                orgID: mePayload.result?.orgId ?? accounts.first?.orgID,
                accounts: accounts,
                selectedAdAccountID: selectedAccountID
            )
        }
    }

    func searchOwnedApps(
        named query: String?,
        using credentials: AppleAdsCredentials,
        limit: Int = 50
    ) async throws -> [AppleAdsPromotedApp] {
        let credentials = try validated(credentials)
        let normalizedQuery = query?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let normalizedQuery, !normalizedQuery.isEmpty, normalizedQuery.count < 3 {
            throw OpenASOError.providerUnavailable(
                "Enter at least three characters to search Apple Ads apps."
            )
        }
        let resolvedCredentials = try await credentialsWithAccount(credentials)
        let accountID = try requiredAdAccountID(from: resolvedCredentials)
        let limit = max(1, min(limit, 1_000))

        return try await perform(credentials: resolvedCredentials) { client in
            var apps: [AppleAdsPromotedApp] = []
            // Apple may send fewer apps at once than asked for.
            while apps.count < limit {
                try Task.checkCancellation()
                let output = try await client.searchApps(
                    query: .init(
                        query: normalizedQuery?.nilIfEmpty,
                        returnOwnedApps: true,
                        offset: apps.isEmpty ? nil : Int32(apps.count),
                        limit: Int32(limit - apps.count)
                    ),
                    headers: .init(xApContext: XApContext(adAccountID: accountID).rawValue)
                )
                let payload = try output.ok.body.json
                apps += payload.value2.result.map {
                    AppleAdsPromotedApp(
                        adamId: $0.adamId,
                        appName: $0.appName,
                        developerName: $0.developerName,
                        countryOrRegionCodes: $0.countryOrRegionCodes
                    )
                }
                let totalCount = payload.value1.pagination?.totalCount ?? Int64(apps.count)
                if payload.value2.result.isEmpty || apps.count >= totalCount { break }
            }
            return apps
        }
    }

    func listCampaigns(
        using credentials: AppleAdsCredentials,
        limit: Int = 100
    ) async throws -> [AppleAdsPlatformCampaignSummary] {
        try await campaignPage(using: credentials, offset: 0, limit: limit).campaigns
    }

    func campaignPage(
        using credentials: AppleAdsCredentials,
        offset: Int,
        limit: Int
    ) async throws -> AppleAdsPlatformCampaignPage {
        let credentials = try await credentialsWithAccount(try validated(credentials))
        let accountID = try requiredAdAccountID(from: credentials)
        let pageSize = Int32(max(1, min(limit, 1_000)))

        return try await perform(credentials: credentials) { client in
            let output = try await client.postCampaignsQuery(
                headers: .init(xApContext: XApContext(adAccountID: accountID).rawValue),
                body: .json(.init(
                    sorting: [.init(field: "modificationTime", order: .desc)],
                    pagination: .init(pageSize: pageSize, offset: Int32(offset), fetchTotalCount: true)
                ))
            )
            let payload = try output.ok.body.json
            let encodedObjects = try JSONEncoder().encode(payload.value1.result ?? [])
            return AppleAdsPlatformCampaignPage(
                campaigns: try Self.campaignSummaries(fromEncodedObjects: encodedObjects),
                totalCount: payload.value1.pagination?.totalCount.map(Int.init)
            )
        }
    }

    static func campaignSummaries(
        fromEncodedObjects data: Data
    ) throws -> [AppleAdsPlatformCampaignSummary] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let value = try container.decode(String.self)
            let fractionalSeconds = Date.ParseStrategy(
                format: "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits)T\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\(second: .twoDigits).\(secondFraction: .fractional(3))",
                timeZone: .gmt
            )

            if let date = try? Date(value, strategy: fractionalSeconds) {
                return date
            }
            if let date = try? Date(value, strategy: .iso8601) {
                return date
            }
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Invalid Apple Ads date: \(value)"
            )
        }

        let campaigns = try decoder.decode([Components.Schemas.Campaign].self, from: data)
        return campaigns.compactMap { campaign in
            guard let id = campaign.id else { return nil }
            return AppleAdsPlatformCampaignSummary(
                id: id,
                name: campaign.name?.nilIfEmpty ?? "Campaign \(id)",
                status: campaign.status?.value1.rawValue,
                displayStatus: campaign.displayStatus?.value1.rawValue,
                promotedObjectID: campaign.promotedObjectId,
                modifiedAt: campaign.modificationTime
            )
        }
    }

    func searchTermPopularity(
        for searchTerms: [String],
        countryOrRegion: String,
        window: AppleAdsSearchTermPopularityWindow,
        using credentials: AppleAdsCredentials
    ) async throws -> [AppleAdsSearchTermPopularity] {
        let credentials = try await credentialsWithAccount(try validated(credentials))
        let accountID = try requiredAdAccountID(from: credentials)
        let countryCode = countryOrRegion
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        guard countryCode.count == 2 else {
            throw OpenASOError.providerUnavailable(
                "Enter a two-letter Apple Ads country or region code."
            )
        }

        let terms = Self.uniqueSearchTerms(searchTerms)
        guard !terms.isEmpty else { return [] }

        return try await perform(credentials: credentials) { client in
            var allRows: [AppleAdsSearchTermPopularity] = []
            for batch in terms.chunkedForAppleAds(maximumCount: 100) {
                try Task.checkCancellation()
                var offset = 0
                let pageSize = 5_000

                while true {
                    try Task.checkCancellation()
                    let output = try await client.searchTermPopularityQuery(
                        .init(
                            headers: .init(
                                xApContext: XApContext(adAccountID: accountID).rawValue
                            ),
                            body: .json(try Self.searchTermPopularityRequest(
                                countryCode: countryCode,
                                searchTerms: batch,
                                window: window,
                                offset: offset,
                                pageSize: pageSize
                            ))
                        )
                    )
                    let payload = try output.ok.body.json
                    let rows = payload.result?.rows ?? []
                    allRows.append(contentsOf: rows.compactMap { row in
                        guard let searchTerm = row.searchTerm?.trimmingCharacters(
                            in: .whitespacesAndNewlines
                        ), !searchTerm.isEmpty,
                              let returnedCountry = row.countryOrRegion?.trimmingCharacters(
                                in: .whitespacesAndNewlines
                              ), !returnedCountry.isEmpty
                        else { return nil }

                        return AppleAdsSearchTermPopularity(
                            searchTerm: searchTerm,
                            countryOrRegion: returnedCountry.uppercased(),
                            genre: row.genre?.trimmingCharacters(in: .whitespacesAndNewlines)
                                ?? "",
                            week: row.week,
                            month: row.month,
                            rankInGenre: row.rankInGenre,
                            popularityInGenre: row.searchPopularityInGenre,
                            popularity1to100: row.searchPopularity1to100,
                            popularity1to5: row.searchPopularity1to5
                        )
                    })

                    let totalCount = payload.pagination?.totalCount ?? rows.count
                    offset += rows.count
                    if rows.isEmpty || offset >= totalCount || rows.count < pageSize {
                        break
                    }
                }
            }

            return allRows.sorted(by: Self.searchTermPopularityOrdering)
        }
    }

    static func searchTermPopularityRequest(
        countryCode: String,
        searchTerms: [String],
        window: AppleAdsSearchTermPopularityWindow,
        offset: Int,
        pageSize: Int
    ) throws -> Components.Schemas.SearchTermPopularityQueryRequest {
        .init(
            filters: [
                .init(
                    field: "countryOrRegion",
                    _operator: .equals,
                    value: try OpenAPIValueContainer(unvalidatedValue: countryCode)
                ),
                .init(
                    field: "searchTerm",
                    _operator: ._in,
                    value: try OpenAPIValueContainer(unvalidatedValue: searchTerms)
                ),
            ],
            // AppleAdsClient 1.109.0 encodes generated sort items with an `order`
            // property that the live endpoint rejects. Its documented default order
            // is sufficient for pagination, and rows are sorted locally before return.
            sorting: nil,
            timeRange: .init(
                start: window.start,
                end: window.end,
                timeZone: .utc,
                granularity: .weeklySunSat
            ),
            pagination: .init(offset: offset, pageSize: pageSize)
        )
    }

    private func credentialsWithAccount(
        _ credentials: AppleAdsCredentials
    ) async throws -> AppleAdsCredentials {
        if Int64(credentials.adAccountID) != nil {
            return credentials
        }
        return try await verify(credentials: credentials).applying(to: credentials)
    }

    private func requiredAdAccountID(from credentials: AppleAdsCredentials) throws -> Int64 {
        guard let accountID = Int64(credentials.adAccountID), accountID > 0 else {
            throw OpenASOError.providerUnavailable(
                "Verify Apple Ads Platform credentials to select an ad account."
            )
        }
        return accountID
    }

    private func validated(_ credentials: AppleAdsCredentials) throws -> AppleAdsCredentials {
        let credentials = credentials.trimmed
        guard credentials.canVerify else {
            throw OpenASOError.providerUnavailable(
                "Enter the Apple Ads client ID, team ID, key ID, and private key."
            )
        }
        return credentials
    }

    private func perform<Result>(
        credentials: AppleAdsCredentials,
        operation: (Client) async throws -> Result
    ) async throws -> Result {
        let configuration = AppleAdsClient.Configuration(
            clientId: credentials.clientID,
            authMode: .key(
                teamId: credentials.teamID,
                keyId: credentials.keyID,
                privateKeyPEM: credentials.privateKey
            )
        )

        let failedResponse = Mutex<AppleAdsFailedResponse?>(nil)
        let transport = AppleAdsHTTPClientTransport(httpClient: httpClient) { response in
            failedResponse.withLock { $0 = response }
        }

        do {
            return try await AppleAdsClient.withClient(
                configuration: configuration,
                transport: transport,
                body: operation
            )
        } catch let error as OpenASOError {
            throw error
        } catch {
            if Task.isCancelled {
                throw CancellationError()
            }
            throw Self.openASOError(for: error, failedResponse: failedResponse.withLock { $0 })
        }
    }

    /// Tells an offline Mac and too many requests from everything else, which keeps its technical text.
    static func openASOError(
        for error: any Error,
        failedResponse: AppleAdsFailedResponse? = nil
    ) -> OpenASOError {
        let details: String
        switch (error as? ClientError)?.underlyingError ?? error {
        case let error as OpenASOError:
            return error
        case let error as URLError:
            return .map(error)
        case let error as AppleAdsAuthError:
            // Nobody looked at the key yet when the request for it did not get through.
            if error.message.hasPrefix("Network error") { return .networkUnavailable }
            details = error.description
        case let error:
            if failedResponse?.statusCode == 429 { return .rateLimited }
            details = failedResponse?.description ?? error.localizedDescription
        }
        return .providerUnavailable("\(technicalErrorPrefix)\(details)")
    }

    /// Starts the texts that come from Apple's client or server.
    static let technicalErrorPrefix = "Apple Ads Platform API: "

    private static func uniqueSearchTerms(_ searchTerms: [String]) -> [String] {
        var seen: Set<String> = []
        return searchTerms.compactMap { searchTerm in
            let trimmed = searchTerm.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            let normalized = AppleAdsSearchTermPopularity.normalized(trimmed)
            guard seen.insert(normalized).inserted else { return nil }
            return trimmed
        }
    }

    private static func searchTermPopularityOrdering(
        _ left: AppleAdsSearchTermPopularity,
        _ right: AppleAdsSearchTermPopularity
    ) -> Bool {
        if left.countryOrRegion != right.countryOrRegion {
            return left.countryOrRegion < right.countryOrRegion
        }
        if left.normalizedSearchTerm != right.normalizedSearchTerm {
            return left.normalizedSearchTerm < right.normalizedSearchTerm
        }
        if left.week != right.week {
            return (left.week ?? "") > (right.week ?? "")
        }
        if left.genre != right.genre {
            return left.genre < right.genre
        }
        return (left.rankInGenre ?? .max) < (right.rankInGenre ?? .max)
    }
}

private extension Array {
    func chunkedForAppleAds(maximumCount: Int) -> [[Element]] {
        guard maximumCount > 0 else { return [self] }
        return stride(from: 0, to: count, by: maximumCount).map {
            Array(self[$0 ..< Swift.min($0 + maximumCount, count)])
        }
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
