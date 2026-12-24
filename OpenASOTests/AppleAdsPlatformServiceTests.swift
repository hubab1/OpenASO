import AppleAdsClient
import Foundation
import HTTPTypes
import OpenAPIRuntime
import Synchronization
import Testing
@testable import OpenASO

struct AppleAdsPlatformServiceTests {
    @Test
    func transportSendsPlatformRequestsThroughTheHTTPClient() async throws {
        let client = RecordingAppleAdsHTTPClient(
            statusCode: 200,
            headers: ["Content-Type": "application/json", "RateLimit-Remaining": "9"],
            body: Data(#"{"result":[]}"#.utf8)
        )
        let transport = AppleAdsHTTPClientTransport(httpClient: client)
        var request = HTTPRequest(method: .post, scheme: nil, authority: nil, path: "/campaigns/query?limit=1")
        request.headerFields[.authorization] = "Bearer token"
        request.headerFields[try #require(HTTPField.Name("X-AP-Context"))] = "adAccountId=42"

        let (response, body) = try await transport.send(
            request,
            body: HTTPBody(#"{"pagination":{}}"#),
            baseURL: try #require(URL(string: "https://api.ads.apple.com/v1")),
            operationID: "postCampaignsQuery"
        )

        let sent = try #require(client.recordedRequest)
        #expect(sent.url?.absoluteString == "https://api.ads.apple.com/v1/campaigns/query?limit=1")
        #expect(sent.httpMethod == "POST")
        #expect(sent.httpBody == Data(#"{"pagination":{}}"#.utf8))
        #expect(sent.httpBodyStream == nil)
        #expect(sent.value(forHTTPHeaderField: "Authorization") == "Bearer token")
        #expect(sent.value(forHTTPHeaderField: "X-AP-Context") == "adAccountId=42")
        #expect(sent.httpShouldHandleCookies == false)
        #expect(response.status == .ok)
        #expect(response.headerFields[try #require(HTTPField.Name("RateLimit-Remaining"))] == "9")
        let responseBody = try await Data(collecting: try #require(body), upTo: 1_000)
        #expect(responseBody == Data(#"{"result":[]}"#.utf8))
    }

    @Test
    func transportReturnsErrorStatusesForTheGeneratedClientToHandle() async throws {
        let client = RecordingAppleAdsHTTPClient(statusCode: 429, headers: [:], body: Data())
        let failedResponses = Mutex<[AppleAdsFailedResponse]>([])
        let transport = AppleAdsHTTPClientTransport(httpClient: client) { response in
            failedResponses.withLock { $0.append(response) }
        }

        let (response, _) = try await transport.send(
            HTTPRequest(method: .get, scheme: nil, authority: nil, path: "/me"),
            body: nil,
            baseURL: try #require(URL(string: "https://api.ads.apple.com/v1")),
            operationID: "getMe"
        )

        #expect(response.status.code == 429)
        #expect(client.recordedRequest?.httpBody == nil)
        #expect(failedResponses.withLock { $0.map(\.statusCode) } == [429])
    }

    @Test
    func aFailedResponseTellsWhatAppleWrites() {
        func text(_ statusCode: Int, _ body: String) -> String {
            AppleAdsFailedResponse(statusCode: statusCode, body: Data(body.utf8)).description
        }

        #expect(
            text(403, #"{"error":{"code":"FORBIDDEN","message":"No access to this ad account."}}"#)
                == "HTTP 403: No access to this ad account."
        )
        #expect(
            text(400, #"{"error":{"code":"INVALID","message":"Invalid request.","details":[{"code":"FIELD","message":"Unknown field."}]}}"#)
                == "HTTP 400: Invalid request. Unknown field."
        )
        #expect(text(404, #"{"code":"NOT_FOUND"}"#) == "HTTP 404: NOT_FOUND")
        #expect(text(502, "<html>Bad Gateway</html>") == "HTTP 502")
        #expect(text(500, "") == "HTTP 500")
    }

    @Test
    func clientErrorsBecomeTheErrorsOfTheApp() {
        func error(_ underlyingError: any Error, _ failedResponse: AppleAdsFailedResponse? = nil) -> OpenASOError {
            OfficialAppleAdsPlatformAPI.openASOError(
                for: ClientError(
                    operationID: "searchApps", operationInput: 0, causeDescription: "Unknown", underlyingError: underlyingError
                ),
                failedResponse: failedResponse
            )
        }
        let undocumented = CocoaError(.coderInvalidValue)

        #expect(error(URLError(.notConnectedToInternet)) == .networkUnavailable)
        #expect(error(OpenASOError.rateLimited) == .rateLimited)
        #expect(error(undocumented, AppleAdsFailedResponse(statusCode: 429, body: Data())) == .rateLimited)
        #expect(
            error(undocumented, AppleAdsFailedResponse(statusCode: 403, body: Data()))
                == .providerUnavailable("Apple Ads Platform API: HTTP 403")
        )
        #expect(
            error(AppleAdsAuthError(code: .tokenFetchFailed, message: "Network error fetching a token")) == .networkUnavailable
        )
        #expect(
            error(AppleAdsAuthError(code: .tokenFetchFailed, message: "HTTP 400 invalid_client"))
                == .providerUnavailable("Apple Ads Platform API: [tokenFetchFailed] HTTP 400 invalid_client")
        )
    }

    @Test
    func keywordSuggestionRequestKeepsAppMarketAndSeedWithoutRejectedSorting() throws {
        let request = OfficialAppleAdsPlatformAPI.keywordSuggestionsRequest(
            appStoreID: 123,
            countryCode: "GB",
            seedKeyword: " speech to text ",
            limit: 500,
            offset: 50
        )
        let object = try #require(JSONSerialization.jsonObject(
            with: JSONEncoder().encode(request)
        ) as? [String: Any])
        let filters = try #require(object["filters"] as? [[String: Any]])
        let byField = Dictionary(uniqueKeysWithValues: filters.compactMap { filter -> (String, [String])? in
            guard let field = filter["field"] as? String, let value = filter["value"] as? [String] else { return nil }
            return (field, value)
        })

        #expect(byField["promotedObjectId"] == ["123"])
        #expect(byField["promotedObjectType"] == ["APPSTORE_APP"])
        #expect(byField["countriesOrRegions"] == ["GB"])
        #expect(byField["terms"] == ["speech to text"])
        #expect(object["sorting"] == nil)
        #expect((object["pagination"] as? [String: Int])?["pageSize"] == 50)
        #expect((object["pagination"] as? [String: Int])?["offset"] == 50)
    }

    @Test
    func appBasedKeywordSuggestionsDoNotInventASeed() throws {
        let request = OfficialAppleAdsPlatformAPI.keywordSuggestionsRequest(
            appStoreID: 123,
            countryCode: "US",
            seedKeyword: nil,
            limit: 10
        )
        #expect(request.filters?.contains { $0.field == "terms" } == false)
    }
    @Test
    func coverageAccountsForEveryGeneratedOperation() {
        let coverage = AppleAdsPlatformCoverage.current

        #expect(coverage.clientVersion == "1.109.0")
        #expect(coverage.baseURL == "https://api.ads.apple.com/v1")
        #expect(coverage.families.reduce(0) { $0 + $1.operationCount } == coverage.operationCount)
        #expect(coverage.operationCount == 99)
    }

    @Test
    func verifiedConnectionAppliesSelectedAdAccountWithoutLosingCredentials() {
        let credentials = AppleAdsCredentials(
            clientID: "client",
            teamID: "team",
            keyID: "key",
            privateKey: "private"
        )
        let connection = AppleAdsPlatformConnection(
            userID: 10,
            orgID: 20,
            accounts: [
                AppleAdsPlatformAccount(
                    id: 30,
                    name: "Primary",
                    orgID: 20,
                    roles: ["API Account Manager"]
                )
            ],
            selectedAdAccountID: 30
        )

        let applied = connection.applying(to: credentials)

        #expect(applied.clientID == credentials.clientID)
        #expect(applied.privateKey == credentials.privateKey)
        #expect(applied.orgID == "20")
        #expect(applied.adAccountID == "30")
        #expect(applied.isComplete)
    }

    @Test
    func completedWeeklyWindowUsesPreviousSaturdayAndFourFullWeeks() throws {
        let date = try #require(
            ISO8601DateFormatter().date(from: "2026-08-15T12:00:00Z")
        )

        let window = AppleAdsSearchTermPopularityWindow.recentCompletedWeeks(
            asOf: date,
            weekCount: 4
        )

        #expect(window.start == "2026-07-12")
        #expect(window.end == "2026-08-08")
    }

    @Test(arguments: [
        ("2026-12-20T12:00:00Z", "2026-12-12"), ("2026-12-21T06:59:59Z", "2026-12-12"),
        ("2026-12-21T07:00:00Z", "2026-12-19"), ("2026-12-26T12:00:00Z", "2026-12-19")
    ])
    func aWeekIsPublishedOnMondayMorning(date: String, lastDay: String) throws {
        let date = try #require(ISO8601DateFormatter().date(from: date))

        let window = AppleAdsSearchTermPopularityWindow.publishedWeeks(asOf: date, weekCount: 1)

        #expect(window.end == lastDay)
    }

    @Test
    func aLongPeriodStartsOnSunday() throws {
        let date = try #require(ISO8601DateFormatter().date(from: "2026-12-24T12:00:00Z"))

        let window = AppleAdsSearchTermPopularityWindow.publishedWeeks(asOf: date, weekCount: 65)

        #expect(window.start == "2025-09-21")
        #expect(window.end == "2026-12-19")
    }

    @Test
    func searchTermPopularityIdentityAndNormalizationAreStable() {
        let row = AppleAdsSearchTermPopularity(
            searchTerm: "  Focus  ",
            countryOrRegion: "US",
            genre: "Productivity",
            week: "2026-08-02",
            month: nil,
            rankInGenre: 3,
            popularityInGenre: 87,
            popularity1to100: 72,
            popularity1to5: 4
        )

        #expect(row.normalizedSearchTerm == "focus")
        #expect(row.id == "US|focus|2026-08-02|Productivity")
    }

    @Test
    func searchTermPopularityRequestOmitsRejectedGeneratedSortingProperty() throws {
        let request = try OfficialAppleAdsPlatformAPI.searchTermPopularityRequest(
            countryCode: "US",
            searchTerms: ["focus"],
            window: .init(start: "2026-07-12", end: "2026-08-08"),
            offset: 0,
            pageSize: 5_000
        )
        let data = try JSONEncoder().encode(request)
        let object = try #require(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )

        #expect(object["sorting"] == nil)
        #expect(String(decoding: data, as: UTF8.self).contains("\"order\"") == false)
    }

    @Test
    func campaignSummariesDecodeAppleFractionalSecondDates() throws {
        let data = Data(
            #"""
            [
              {
                "displayStatus": "ON_HOLD",
                "id": 1899370629,
                "modificationTime": "2026-08-06T17:28:28.018",
                "name": "China Search Results",
                "promotedObjectId": "6608976383",
                "status": "PAUSED"
              }
            ]
            """#.utf8
        )

        let campaign = try #require(
            OfficialAppleAdsPlatformAPI.campaignSummaries(
                fromEncodedObjects: data
            ).first
        )

        #expect(campaign.id == 1_899_370_629)
        #expect(campaign.name == "China Search Results")
        #expect(campaign.status == "PAUSED")
        #expect(campaign.displayStatus == "ON_HOLD")
        #expect(campaign.promotedObjectID == "6608976383")
        #expect(campaign.modifiedAt != nil)
    }

    @Test
    func credentialValidationRejectsPublicKeyBeforeVerification() {
        let credentials = AppleAdsCredentials(
            clientID: "client",
            teamID: "team",
            keyID: "key",
            privateKey: """
            -----BEGIN PUBLIC KEY-----
            cHVibGlj
            -----END PUBLIC KEY-----
            """
        )

        #expect(credentials.canVerify)
        #expect(credentials.privateKeyValidationIssue?.contains("public key") == true)
    }

    @Test
    func credentialValidationAcceptsPrivatePEMEnvelope() {
        let credentials = AppleAdsCredentials(
            clientID: "client",
            teamID: "team",
            keyID: "key",
            privateKey: """
            -----BEGIN PRIVATE KEY-----
            cHJpdmF0ZQ==
            -----END PRIVATE KEY-----
            """
        )

        #expect(credentials.privateKeyValidationIssue == nil)
    }

    @Test
    func environmentCredentialsLoadFromConfiguredDotEnvAndPrivateKeyFile() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(
            at: temporaryDirectory,
            withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let privateKeyURL = temporaryDirectory.appendingPathComponent("apple-ads-private-key.p8")
        let privateKey = """
        -----BEGIN PRIVATE KEY-----
        cHJpdmF0ZQ==
        -----END PRIVATE KEY-----
        """
        try privateKey.write(to: privateKeyURL, atomically: true, encoding: .utf8)

        let environmentURL = temporaryDirectory.appendingPathComponent(".env")
        try """
        APPLE_SEARCH_ADS_CLIENT_ID=client-from-file
        APPLE_SEARCH_ADS_TEAM_ID=team-from-file
        APPLE_SEARCH_ADS_KEY_ID=key-from-file
        APPLE_SEARCH_ADS_PRIVATE_KEY_PATH=\(privateKeyURL.path)
        APPLE_SEARCH_ADS_ORG_ID=20
        APPLE_ADS_PLATFORM_AD_ACCOUNT_ID=30
        """.write(to: environmentURL, atomically: true, encoding: .utf8)

        let credentials = EnvironmentAppleAdsCredentials.load(environment: [
            "OPENASO_ENV_FILE": environmentURL.path,
            "APPLE_SEARCH_ADS_CLIENT_ID": "client-from-process",
        ])

        #expect(credentials.clientID == "client-from-process")
        #expect(credentials.teamID == "team-from-file")
        #expect(credentials.keyID == "key-from-file")
        #expect(credentials.privateKey == privateKey)
        #expect(credentials.orgID == "20")
        #expect(credentials.adAccountID == "30")
    }

    @Test
    func environmentCredentialsDecodeEscapedPrivateKeyNewlines() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(
            at: temporaryDirectory,
            withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let environmentURL = temporaryDirectory.appendingPathComponent(".env")
        try #"APPLE_SEARCH_ADS_PRIVATE_KEY="-----BEGIN PRIVATE KEY-----\ncHJpdmF0ZQ==\n-----END PRIVATE KEY-----""#
            .write(to: environmentURL, atomically: true, encoding: .utf8)

        let credentials = EnvironmentAppleAdsCredentials.load(environment: [
            "OPENASO_ENV_FILE": environmentURL.path,
        ])

        #expect(credentials.privateKey == """
        -----BEGIN PRIVATE KEY-----
        cHJpdmF0ZQ==
        -----END PRIVATE KEY-----
        """)
    }

    @MainActor
    @Test
    func credentialStorePersistsAdAccountAndKeepsPrivateKeyInKeychain() throws {
        let suiteName = "com.thirdtech.openaso.tests.apple-ads-platform.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let keychain = InMemoryKeychainService()
        let namespace = AppNamespace(bundleIdentifier: suiteName)
        let credentials = AppleAdsCredentials(
            clientID: "client",
            teamID: "team",
            keyID: "key",
            privateKey: "private",
            orgID: "20",
            adAccountID: "30"
        )

        let store = AppleAdsCredentialStore(
            defaults: defaults,
            keychain: keychain,
            namespace: namespace,
            loadsEnvironmentCredentials: false
        )
        try store.saveAPICredentials(credentials)
        let reloaded = AppleAdsCredentialStore(
            defaults: defaults,
            keychain: keychain,
            namespace: namespace,
            loadsEnvironmentCredentials: false
        )

        #expect(reloaded.apiCredentials == credentials)
        #expect(defaults.string(forKey: "appleAds.adAccountID") == "30")
        #expect(defaults.string(forKey: "appleAds.privateKey") == nil)
    }

    @Test
    func mcpRegistryExposesOfficialClientReadTools() {
        let names = Set(OpenASOMCPServerFactory.availableTools.map(\.name))

        #expect(names.contains("apple_ads_platform_capabilities"))
        #expect(names.contains("apple_ads_platform_status"))
        #expect(names.contains("apple_ads_platform_search_apps"))
        #expect(names.contains("apple_ads_platform_list_campaigns"))
        #expect(names.contains("apple_ads_search_term_popularity"))
    }
}

private final class RecordingAppleAdsHTTPClient: HTTPClient, @unchecked Sendable {
    private let lock = NSLock()
    private let statusCode: Int
    private let headers: [String: String]
    private let body: Data
    private var storedRequest: URLRequest?

    init(statusCode: Int, headers: [String: String], body: Data) {
        self.statusCode = statusCode
        self.headers = headers
        self.body = body
    }

    var recordedRequest: URLRequest? {
        lock.withLock { storedRequest }
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        lock.withLock { storedRequest = request }
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: statusCode,
            httpVersion: nil,
            headerFields: headers
        )!
        return (body, response)
    }
}
