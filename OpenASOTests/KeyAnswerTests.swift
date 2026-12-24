import CryptoKit
import Foundation
import SwiftData
import Testing
@testable import OpenASO

/// Every page that uses a saved key tells Settings what Apple said about it.
@MainActor
struct KeyAnswerTests {
    private let refusal = OpenASOError.providerUnavailable("HTTP 401: Unauthorized")
    private let start = Date(timeIntervalSince1970: 2_000_000_000)

    // MARK: - Apple Ads

    @Test
    func aKeyWorksSinceTheFirstOfSeveralGoodChecks() throws {
        let store = try makeAppleAdsCredentialStore()
        try store.saveAPICredentials(.sample, check: SavedKeyCheck(date: start))
        store.recordAPICheck(SavedKeyCheck(date: start + 60))
        store.recordAPICheck(SavedKeyCheck(date: start + 120))
        #expect(store.lastAPICheck?.date == start + 120)
        #expect(store.lastAPICheck?.worksSince == start)

        store.recordAPICheck(SavedKeyCheck(date: start + 180, problem: "No."))
        #expect(store.lastAPICheck?.worksSince == nil)
        store.recordAPICheck(SavedKeyCheck(date: start + 240))
        #expect(store.lastAPICheck?.worksSince == start + 240)

        var newKey = AppleAdsCredentials.sample
        newKey.keyID = "new"
        try store.saveAPICredentials(newKey, check: SavedKeyCheck(date: start + 300))
        #expect(store.lastAPICheck?.worksSince == start + 300)
        store.recordAPICheck(SavedKeyCheck(date: start + 360, problem: "No."), of: .sample)
        #expect(store.lastAPICheck?.isAccepted == true)
    }

    @Test
    func theAppleAdsPageKeepsTheAnswerAboutTheKey() async throws {
        let api = FakeAppleAdsPageAPI()
        let store = try makeAppleAdsCredentialStore()
        try store.saveAPICredentials(.sample)
        let model = AppleAdsPlatformWorkspaceModel(api: api, credentialStore: store, appResolver: FakeAppResolver())

        api.fail("accounts", with: refusal)
        model.connectionDidChange()
        try await eventually { model.accountsRequest.failure != nil }
        #expect(store.lastAPICheck?.isAccepted == false)

        api.fail("accounts", with: OpenASOError.networkUnavailable)
        model.loadAccounts()
        try await eventually { model.accountsRequest.failure?.needsSettings == false }
        #expect(store.lastAPICheck?.isAccepted == false)

        // The check in Settings worked.
        api.succeed("accounts")
        model.keyWasAccepted()
        try await eventually { !model.accounts.isEmpty }
        #expect(store.lastAPICheck?.isAccepted == true)
        #expect(store.adAccounts == model.accounts)

        let requests = api.requests
        model.keyWasAccepted()
        #expect(api.requests == requests)
    }

    @Test
    func aRefreshOfPopularityKeepsTheAnswerAboutTheKey() async throws {
        let api = FakeAppleAdsPageAPI()
        let container = try ModelContainerFactory.makeModelContainer(isStoredInMemoryOnly: true)
        let services = AppServices.mocked(
            httpClient: MockHTTPClient { _ in throw URLError(.notConnectedToInternet) },
            modelContainer: container, appleAdsPlatformAPI: api
        )
        let store = services.appleAdsCredentialStore
        try store.saveAPICredentials(.sample, check: SavedKeyCheck(date: start))
        #expect(services.keywordPopularityAccess == .connected)

        let context = ModelContext(container)
        let app = TrackedApp(appStoreID: 1, bundleID: nil, name: "App", sellerName: nil, defaultPlatform: .iphone)
        context.insert(app)
        let query = KeywordQuery(term: "meeting notes", storefront: "US", platform: .iphone)
        context.insert(query)
        let track = TrackedAppKeyword(
            term: query.term, storefront: "US", platform: .iphone, trackedApp: app, query: query
        )
        context.insert(track)
        try context.save()
        func refresh() async throws {
            _ = try await services.keywordMetricsService.refreshMetricsBatch(
                for: [track.identityKey], using: BackgroundModelStore(modelContainer: container)
            )
        }

        api.fail("popularity", with: OpenASOError.providerUnavailable("HTTP 403: Forbidden"))
        try await refresh()
        #expect(services.keywordPopularityAccess == .connected)

        api.fail("popularity", with: refusal)
        try await refresh()
        #expect(store.lastAPICheck?.isAccepted == false)
        #expect(services.keywordPopularityAccess == .refused)

        api.succeed("popularity")
        try await refresh()
        #expect(services.keywordPopularityAccess == .connected)
    }

    // MARK: - App Store Connect

    @Test
    func theRatingsPageKeepsTheAnswerAboutTheKey() async throws {
        var status = 401
        let defaults = try #require(UserDefaults(suiteName: "KeyAnswerTests-\(UUID().uuidString)"))
        let store = AppStoreConnectCredentialStore(defaults: defaults, keychain: InMemoryKeychainService())
        try store.save(AppStoreConnectCredentials(
            issuerID: "issuer", keyID: "key", privateKey: P256.Signing.PrivateKey().pemRepresentation
        ))
        let service = AppStoreConnectReviewService(
            httpClient: MockHTTPClient { request in
                (Data(#"{ "data": [] }"#.utf8), makeHTTPURLResponse(url: request.url!, statusCode: status))
            },
            credentialStore: store, defaults: defaults
        )

        await #expect(throws: OpenASOError.self) {
            try await service.resolveApp(bundleID: "com.example.app")
        }
        #expect(store.lastCheck?.isAccepted == false)

        status = 503
        await #expect(throws: OpenASOError.self) {
            try await service.resolveApp(bundleID: "com.example.app")
        }
        #expect(store.lastCheck?.isAccepted == false)

        // The app of somebody else, but the key works.
        status = 200
        await #expect(throws: OpenASOError.appNotFound) {
            try await service.resolveApp(bundleID: "com.example.app")
        }
        #expect(store.lastCheck?.isAccepted == true)

        // The answer from before is still known. It says nothing new.
        let refused = SavedKeyCheck(date: start, problem: "No.")
        store.recordCheck(refused)
        await #expect(throws: OpenASOError.appNotFound) {
            try await service.resolveApp(bundleID: "com.example.app")
        }
        #expect(store.lastCheck == refused)
    }
}
