import Foundation
import Testing
@testable import OpenASO

@MainActor
struct AppleAdsWorkspaceModelTests {
    private let api = FakeAppleAdsPageAPI()
    private let store: AppleAdsCredentialStore
    private let model: AppleAdsPlatformWorkspaceModel

    init() throws {
        store = try makeAppleAdsCredentialStore()
        try store.saveAPICredentials(.sample)
        model = AppleAdsPlatformWorkspaceModel(api: api, credentialStore: store, appResolver: FakeAppResolver())
    }

    @Test
    func theAccountsAreLoadedOnce() async throws {
        model.connectionDidChange()
        #expect(model.accountsRequest == .running)
        #expect(model.isLoading)
        try await eventually { !model.accounts.isEmpty }

        model.connectionDidChange()

        #expect(model.accountsRequest == .idle)
        #expect(model.accounts.map(\.name) == ["First", "Second"])
        #expect(model.selectedAccountID == 1)
        #expect(api.requests == ["accounts"])
    }

    @Test
    func aTabLoadsItsListWhenItOpens() async throws {
        model.connectionDidChange()
        try await eventually { !model.accounts.isEmpty }

        model.tab = .campaigns
        try await eventually { model.campaigns.list != nil }
        model.tab = .apps
        try await eventually { model.apps.apps != nil }
        model.tab = .campaigns

        #expect(api.requests == ["accounts", "campaigns 0", "apps"])
        #expect(model.tabRequest == .idle)
    }

    @Test
    func aTabThatOpensDuringASearchStillLoads() async throws {
        api.hold("popularity")
        model.popularity.text = "meeting notes"
        model.popularity.search()

        model.tab = .campaigns
        try await eventually { model.campaigns.list != nil }
        #expect(model.popularity.request == .running)

        api.release("popularity")
        try await eventually { model.popularity.report != nil }
        #expect(model.campaigns.rows.count == 3)
    }

    @Test
    func anotherAccountStartsWithNewLists() async throws {
        model.connectionDidChange()
        model.tab = .campaigns
        try await eventually { !model.accounts.isEmpty && model.campaigns.list != nil }
        model.campaigns.searchText = "brand"
        model.popularity.text = "meeting notes"
        model.popularity.search()
        try await eventually { model.popularity.report != nil }

        model.selectAccount(2)

        #expect(store.apiCredentials.adAccountID == "2")
        #expect(model.campaigns.list == nil)
        #expect(model.campaigns.searchText.isEmpty)
        #expect(model.accounts.count == 2)
        // Popularity is the same for all ad accounts.
        #expect(model.popularity.report != nil)
        try await eventually { model.campaigns.list != nil }
        #expect(api.requests.filter { $0 == "campaigns 0" }.count == 2)
        #expect(api.requests.filter { $0 == "accounts" }.count == 1)
    }

    @Test
    func settingsShowTheSameAccountsAndCheck() async throws {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let model = AppleAdsPlatformWorkspaceModel(
            api: api, credentialStore: store, appResolver: FakeAppResolver(), now: { date }
        )
        model.connectionDidChange()
        try await eventually { !model.accounts.isEmpty }

        #expect(store.adAccounts == model.accounts)
        #expect(store.lastAPICheck == SavedKeyCheck(date: date))

        api.fail("accounts", with: OpenASOError.networkUnavailable)
        model.loadAccounts()
        try await eventually { model.accountsRequest.failure != nil }
        #expect(store.adAccounts.count == 2)
        #expect(store.lastAPICheck?.isAccepted == true)

        api.fail("accounts", with: OpenASOError.providerUnavailable("HTTP 401: invalid_client"))
        model.loadAccounts()
        try await eventually { model.accountsRequest.failure?.needsSettings == true }
        #expect(store.lastAPICheck?.isAccepted == false)
    }

    @Test
    func savedAccountsAreThereAtOnce() async throws {
        store.saveAdAccounts([AppleAdsPlatformAccount(id: 1, name: "First", orgID: 1, roles: [])])
        api.hold("accounts")
        model.connectionDidChange()
        #expect(model.accounts.map(\.name) == ["First"])

        api.release("accounts")
        try await eventually { model.accounts.count == 2 }
    }

    @Test
    func anAccountThatIsGoneIsReplaced() async throws {
        var credentials = AppleAdsCredentials.sample
        credentials.adAccountID = "99"
        try store.saveAPICredentials(credentials)

        model.connectionDidChange()
        try await eventually { !model.accounts.isEmpty }

        #expect(model.selectedAccountID == 1)
    }

    @Test
    func nothingIsLoadedWithoutAKey() async throws {
        store.clearAPICredentials()

        model.connectionDidChange()
        model.tab = .campaigns

        #expect(!model.isConnected)
        #expect(model.campaigns.request == .idle)
        #expect(api.requests.isEmpty)

        try store.saveAPICredentials(.sample)
        model.connectionDidChange()
        try await eventually { !model.accounts.isEmpty && model.campaigns.list != nil }
    }

    @Test
    func aNewKeyDropsTheAnswerForTheOldOne() async throws {
        api.hold("accounts")
        model.connectionDidChange()
        var credentials = AppleAdsCredentials.sample
        credentials.keyID = "another key"
        credentials.adAccountID = "2"
        try store.saveAPICredentials(credentials)

        // The page is closed at the moment, so nobody has told the model yet.
        api.release("accounts")
        try await eventually { model.accountsRequest == .idle }
        #expect(model.accounts.isEmpty)
        #expect(store.apiCredentials == credentials)

        model.connectionDidChange()
        try await eventually { !model.accounts.isEmpty }
        #expect(model.selectedAccountID == 2)
    }

    @Test
    func aFailedSearchRunsAgainWithANewKey() async throws {
        api.fail("popularity", with: OpenASOError.providerUnavailable("HTTP 401: Unauthorized"))
        model.connectionDidChange()
        model.popularity.text = "meeting notes"
        model.popularity.search()
        try await eventually { model.popularity.request.failure != nil && !model.accounts.isEmpty }

        // The same key would fail again.
        model.connectionDidChange()
        #expect(model.popularity.request.failure != nil)

        api.succeed("popularity")
        var credentials = AppleAdsCredentials.sample
        credentials.keyID = "another key"
        try store.saveAPICredentials(credentials)
        model.connectionDidChange()
        try await eventually { model.popularity.report != nil }

        #expect(model.popularity.rows.map(\.term) == ["meeting notes"])
    }

    @Test
    func refreshLoadsTheOpenTabAgain() async throws {
        model.connectionDidChange()
        model.tab = .campaigns
        try await eventually { !model.accounts.isEmpty && model.campaigns.list != nil }

        model.refresh()
        try await eventually { !model.isLoading }

        #expect(api.requests.sorted() == ["accounts", "accounts", "campaigns 0", "campaigns 0"])
    }

    @Test
    func thereIsNothingToRefreshBeforeTheFirstSearch() async throws {
        model.connectionDidChange()
        try await eventually { !model.isLoading }
        #expect(!model.canRefresh)

        model.popularity.text = "meeting notes"
        model.popularity.search()
        #expect(!model.canRefresh)
        try await eventually { !model.isLoading }
        #expect(model.canRefresh)
    }

    @Test
    func thePageKeepsItsModelUntilTheAppQuits() {
        let services = AppServices.mocked(httpClient: PreviewHTTPClient())
        let otherServices = AppServices.mocked(httpClient: PreviewHTTPClient())

        let model = AppleAdsPlatformWorkspaceModel.model(for: services)

        #expect(AppleAdsPlatformWorkspaceModel.model(for: services) === model)
        #expect(AppleAdsPlatformWorkspaceModel.model(for: otherServices) !== model)
    }

    @Test
    func theAccountsCanFailWithoutTheTab() async throws {
        api.fail("accounts", with: OpenASOError.networkUnavailable)
        model.connectionDidChange()
        try await eventually { model.accountsRequest.failure != nil }
        #expect(model.tabRequest == .idle)

        api.succeed("accounts")
        model.loadAccounts()
        try await eventually { !model.accounts.isEmpty }
        #expect(model.accountsRequest == .idle)
    }
}
