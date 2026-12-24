import CryptoKit
import Foundation
import Testing
@testable import OpenASO

/// Connecting with a key: checked with Apple first, saved only after that.
@MainActor
struct KeyFormTests {
    // MARK: App Store Connect

    @Test
    func anAcceptedKeyIsSavedWithTheDateOfTheCheck() async throws {
        var requests: [URLRequest] = []
        let services = makeServices { request in
            requests.append(request)
            return Self.answer(request, 200)
        }
        let form = filledIn(AppStoreConnectKeyForm())

        await form.connect(using: services)

        #expect(requests.count == 1)
        #expect(requests.first?.url?.path() == "/v1/apps")
        let store = services.appStoreConnectCredentialStore
        #expect(store.credentials.keyID == "2X9R4HXF34")
        #expect(store.lastCheck?.isAccepted == true)
        #expect(form.problem == nil)
        #expect(form.entered == AppStoreConnectCredentials(issuerID: "", keyID: "", privateKey: ""))
    }

    @Test
    func aRefusedKeyIsNotSavedAndStaysInTheForm() async throws {
        let services = makeServices { Self.answer($0, 401) }
        let form = filledIn(AppStoreConnectKeyForm())
        let typed = form.entered

        await form.connect(using: services)

        #expect(!services.appStoreConnectCredentialStore.hasCompleteCredentials)
        #expect(form.entered == typed)
        #expect(form.problem?.message.hasSuffix("Nothing was saved.") == true)
        #expect(form.problem?.details == "HTTP 401 from api.appstoreconnect.apple.com")
    }

    @Test
    func aRefusedKeyDoesNotReplaceTheWorkingOne() async throws {
        let services = makeServices { Self.answer($0, 401) }
        let store = services.appStoreConnectCredentialStore
        let working = AppStoreConnectCredentials(issuerID: "issuer", keyID: "WORKING", privateKey: "saved key")
        let check = SavedKeyCheck(date: Date(timeIntervalSince1970: 1_800_000_000))
        try store.save(working, check: check)
        let form = AppStoreConnectKeyForm()
        form.startReplacing(store.credentials)
        #expect(form.privateKey.isEmpty)
        form.privateKey = Self.privateKey

        await form.connect(using: services)

        #expect(store.credentials == working)
        #expect(store.lastCheck == check)
        #expect(form.isReplacing)
        #expect(form.problem?.message.hasSuffix("Your saved key was kept.") == true)
    }

    @Test
    func withoutInternetNothingTypedIsLost() async throws {
        let services = makeServices { _ in throw URLError(.notConnectedToInternet) }
        let form = filledIn(AppStoreConnectKeyForm())
        let typed = form.entered

        await form.connect(using: services)

        #expect(form.entered == typed)
        #expect(!form.isChecking)
        #expect(form.problem?.message
            == "OpenASO can't reach Apple. Check your internet connection, then try again. Nothing was saved.")
    }

    @Test
    func aKeyOfAnOlderVersionIsNotCheckedYetUntilItIsChecked() async throws {
        var statusCode = 401
        let services = makeServices { Self.answer($0, statusCode) }
        let store = services.appStoreConnectCredentialStore
        try store.save(filledIn(AppStoreConnectKeyForm()).entered)
        #expect(store.lastCheck == nil)
        let form = AppStoreConnectKeyForm()

        await form.checkSavedKey(using: services)
        #expect(store.lastCheck?.isAccepted == false)
        #expect(store.lastCheck?.problem?.contains("didn't accept this key") == true)

        statusCode = 200
        await form.checkSavedKey(using: services)
        #expect(store.lastCheck?.isAccepted == true)
        #expect(store.hasCompleteCredentials)
    }

    @Test
    func aCheckWithoutInternetKeepsTheLastResult() async throws {
        let services = makeServices { _ in throw URLError(.notConnectedToInternet) }
        let store = services.appStoreConnectCredentialStore
        let check = SavedKeyCheck(date: Date(timeIntervalSince1970: 1_800_000_000))
        try store.save(filledIn(AppStoreConnectKeyForm()).entered, check: check)
        let form = AppStoreConnectKeyForm()

        await form.checkSavedKey(using: services)

        #expect(store.lastCheck == check)
        #expect(form.problem?.message.contains("can't reach Apple") == true)
    }

    @Test
    func removingAKeyForgetsTheKeyAndItsCheck() throws {
        let services = makeServices { Self.answer($0, 200) }
        let store = services.appStoreConnectCredentialStore
        try store.save(filledIn(AppStoreConnectKeyForm()).entered, check: SavedKeyCheck(date: .now))

        AppStoreConnectKeyForm().removeKey(from: store)

        #expect(!store.hasCompleteCredentials)
        #expect(store.credentials.issuerID.isEmpty)
        #expect(store.lastCheck == nil)
    }

    // MARK: Apple Ads

    @Test
    func anAcceptedAppleAdsKeyIsSavedWithItsAccounts() async throws {
        let services = makeServices(appleAds: StaticAppleAdsPlatformAPI(apps: []))
        let form = filledIn(AppleAdsKeyForm())

        await form.connect(using: services)

        let store = services.appleAdsCredentialStore
        #expect(store.hasCompleteAPICredentials)
        #expect(store.lastAPICheck?.isAccepted == true)
        #expect(store.adAccounts.map { String($0.id) } == [store.apiCredentials.adAccountID])
        #expect(form.privateKey.isEmpty)
    }

    @Test
    func aRefusedAppleAdsKeyDoesNotReplaceTheWorkingOne() async throws {
        let error = OpenASOError.providerUnavailable("Token endpoint returned HTTP 400: {\"error\":\"invalid_client\"}")
        let services = makeServices(appleAds: FailingSearchPopularityAPI(error: error))
        let store = services.appleAdsCredentialStore
        let working = AppleAdsCredentials(
            clientID: "client", teamID: "team", keyID: "key", privateKey: "saved key", orgID: "10", adAccountID: "11"
        )
        try store.saveAPICredentials(working, check: SavedKeyCheck(date: .now))
        let form = AppleAdsKeyForm()
        form.startReplacing(store.apiCredentials)
        #expect(form.privateKey.isEmpty)
        form.privateKey = Self.privateKey

        await form.connect(using: services)

        #expect(store.apiCredentials == working)
        #expect(store.lastAPICheck?.isAccepted == true)
        #expect(form.isReplacing)
        #expect(form.problem?.message.hasSuffix("Your saved key was kept.") == true)
    }

    @Test
    func aPublicKeyIsNotAccepted() async throws {
        let services = makeServices(appleAds: StaticAppleAdsPlatformAPI(apps: []))
        let form = filledIn(AppleAdsKeyForm())
        form.privateKey = "-----BEGIN PUBLIC KEY-----\nabc\n-----END PUBLIC KEY-----"

        await form.connect(using: services)

        #expect(form.entered.privateKeyValidationIssue?.contains("public key") == true)
        #expect(!services.appleAdsCredentialStore.hasCompleteAPICredentials)
    }

    @Test
    func aRefusedSavedAppleAdsKeyStaysSaved() async throws {
        let error = OpenASOError.providerUnavailable("(401 invalid_client)")
        let services = makeServices(appleAds: FailingSearchPopularityAPI(error: error))
        let store = services.appleAdsCredentialStore
        try store.saveAPICredentials(filledIn(AppleAdsKeyForm()).entered)

        await AppleAdsKeyForm().checkSavedKey(using: services)

        #expect(store.hasCompleteAPICredentials)
        #expect(store.lastAPICheck?.isAccepted == false)
        #expect(store.lastAPICheck?.details?.contains("invalid_client") == true)
    }

    /// The Apple Ads page saves the same key again when a person changes the ad account there.
    @Test
    func anotherAdAccountKeepsTheCheckOfTheKeyAndANewKeyDoesNot() throws {
        let store = makeServices().appleAdsCredentialStore
        let accounts = [
            AppleAdsPlatformAccount(id: 11, name: "Example Ltd", orgID: 10, roles: []),
            AppleAdsPlatformAccount(id: 12, name: "Example Inc", orgID: 10, roles: [])
        ]
        let check = SavedKeyCheck(date: Date(timeIntervalSince1970: 1_800_000_000))
        var credentials = filledIn(AppleAdsKeyForm()).entered
        try store.saveAPICredentials(credentials, adAccounts: accounts, check: check)

        credentials.adAccountID = "12"
        try store.saveAPICredentials(credentials)
        #expect(store.lastAPICheck == check)
        #expect(store.adAccounts == accounts)

        credentials.keyID = "another key"
        try store.saveAPICredentials(credentials)
        #expect(store.lastAPICheck == nil)
        #expect(store.adAccounts.isEmpty)
    }

    @Test
    func checkResultsAndAccountsSurviveARestart() throws {
        let suiteName = "key.form.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let keychain = InMemoryKeychainService()
        let accounts = [AppleAdsPlatformAccount(id: 11, name: "Example Ltd", orgID: 10, roles: [])]
        let check = SavedKeyCheck(date: Date(timeIntervalSince1970: 1_800_000_000), problem: "Refused", details: "401")
        try AppStoreConnectCredentialStore(defaults: defaults, keychain: keychain)
            .save(filledIn(AppStoreConnectKeyForm()).entered, check: check)
        try AppleAdsCredentialStore(defaults: defaults, keychain: keychain, loadsEnvironmentCredentials: false)
            .saveAPICredentials(filledIn(AppleAdsKeyForm()).entered, adAccounts: accounts, check: check)

        let ads = AppleAdsCredentialStore(defaults: defaults, keychain: keychain, loadsEnvironmentCredentials: false)
        #expect(AppStoreConnectCredentialStore(defaults: defaults, keychain: keychain).lastCheck == check)
        #expect(ads.lastAPICheck == check)
        #expect(ads.adAccounts == accounts)
        let saved = try #require(defaults.persistentDomain(forName: suiteName))
        #expect(!saved.isEmpty)
        #expect(!saved.values.contains { "\($0)".contains("PRIVATE KEY") })
    }

    // MARK: Samples

    private static let privateKey = P256.Signing.PrivateKey().pemRepresentation

    private static func answer(_ request: URLRequest, _ statusCode: Int) -> (Data, URLResponse) {
        (Data(#"{"data":[]}"#.utf8), makeHTTPURLResponse(url: request.url!, statusCode: statusCode))
    }

    private func makeServices(
        appleAds: (any AppleAdsPlatformAPI)? = nil,
        _ handler: @escaping (URLRequest) throws -> (Data, URLResponse) = { answer($0, 200) }
    ) -> AppServices {
        AppServices.mocked(httpClient: MockHTTPClient(handler: handler), appleAdsPlatformAPI: appleAds)
    }

    private func filledIn(_ form: AppStoreConnectKeyForm) -> AppStoreConnectKeyForm {
        form.issuerID = "57246542-96fe-1a63-e053-0824d011072a"
        form.keyID = "2X9R4HXF34"
        form.privateKey = Self.privateKey
        return form
    }

    private func filledIn(_ form: AppleAdsKeyForm) -> AppleAdsKeyForm {
        form.clientID = "SEARCHADS.sample-client"
        form.teamID = "SEARCHADS.sample-team"
        form.keyID = "sample-key"
        form.privateKey = Self.privateKey
        return form
    }
}
