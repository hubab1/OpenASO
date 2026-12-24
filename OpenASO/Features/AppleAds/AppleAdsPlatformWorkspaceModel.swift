import Foundation
import Observation

/// The Apple Ads page: its tabs and the ad account they belong to.
@MainActor
@Observable
final class AppleAdsPlatformWorkspaceModel {
    enum Tab: String, CaseIterable, Identifiable {
        case popularity = "Search Popularity"
        case campaigns = "Campaigns"
        case apps = "Owned Apps"

        var id: Self { self }
    }

    var tab = Tab.popularity {
        didSet { loadTab() }
    }

    let popularity: AppleAdsPopularityModel
    let campaigns: AppleAdsCampaignsModel
    let apps: AppleAdsOwnedAppsModel

    /// The ad accounts that the key opens. Settings shows the same list.
    var accounts: [AppleAdsPlatformAccount] { credentialStore.adAccounts }
    private(set) var accountsRequest = AppleAdsRequest.idle

    @ObservationIgnored private var accountsTask: Task<Void, Never>?
    /// The saved accounts can be old, so the page asks for them once.
    @ObservationIgnored private var hasLoadedAccounts = false
    /// The key and the ad account that everything on the page belongs to.
    @ObservationIgnored private var usedCredentials: AppleAdsCredentials?
    private let api: any AppleAdsPlatformAPI
    private let credentialStore: AppleAdsCredentialStore
    private let now: () -> Date

    init(
        api: any AppleAdsPlatformAPI,
        credentialStore: AppleAdsCredentialStore,
        appResolver: any AppResolver,
        now: @escaping () -> Date = { .now }
    ) {
        self.api = api
        self.credentialStore = credentialStore
        self.now = now
        popularity = AppleAdsPopularityModel(api: api, credentialStore: credentialStore, now: now)
        campaigns = AppleAdsCampaignsModel(api: api, credentialStore: credentialStore, now: now)
        apps = AppleAdsOwnedAppsModel(api: api, credentialStore: credentialStore, appResolver: appResolver, now: now)
    }

    var isConnected: Bool { credentialStore.hasCompleteAPICredentials }

    var selectedAccountID: AppleAdsPlatformAccount.ID? {
        Int64(credentialStore.apiCredentials.adAccountID)
    }

    // MARK: - Connection

    /// Loads what is missing. The page calls this when it appears and when the key in Settings changes.
    func connectionDidChange() {
        let credentials = credentialStore.apiCredentials
        let hasSameKey = usedCredentials?.hasSameKey(as: credentials) ?? false
        let hasSameAccount = hasSameKey && usedCredentials?.adAccountID == credentials.adAccountID
        usedCredentials = credentials

        if !hasSameKey {
            accountsTask?.cancel()
            hasLoadedAccounts = false
            accountsRequest = .idle
        }
        if !hasSameAccount {
            campaigns.reset()
            apps.reset()
        }
        guard isConnected else { return }
        if !hasLoadedAccounts, accountsRequest == .idle { loadAccounts() }
        // The new key may be what the last search was missing.
        if !hasSameKey, popularity.request.failure != nil { popularity.repeatSearch() }
        loadTab()
    }

    /// Settings has found out that the key works after all. Nobody has to press Refresh here then.
    func keyWasAccepted() {
        guard accountsRequest.failure != nil else { return }
        refresh()
    }

    func selectAccount(_ id: AppleAdsPlatformAccount.ID) {
        guard id != selectedAccountID else { return }
        credentialStore.selectAdAccount(id)
        connectionDidChange()
    }

    func loadAccounts() {
        let credentials = credentialStore.apiCredentials
        accountsRequest = .running
        accountsTask?.cancel()
        accountsTask = Task {
            do {
                let connection = try await api.verify(credentials: credentials)
                guard !Task.isCancelled else { return }
                accountsRequest = .idle
                try use(connection, for: credentials)
            } catch {
                guard !Task.isCancelled else { return }
                accountsRequest = .failed(AppleAdsFailure(error))
                // Settings shows a key that Apple refused as well.
                if let check = KeyCheckProblem.appleAds(error).savedCheck(at: now()) {
                    credentialStore.recordAPICheck(check, of: credentials)
                }
            }
        }
    }

    private func use(_ connection: AppleAdsPlatformConnection, for credentials: AppleAdsCredentials) throws {
        // Settings can change the key while the answer for the old one is on its way.
        let currentCredentials = credentialStore.apiCredentials
        guard currentCredentials.hasSameKey(as: credentials) else { return }
        hasLoadedAccounts = true
        credentialStore.saveAdAccounts(connection.accounts)
        credentialStore.recordAPICheck(SavedKeyCheck(date: now()), of: credentials)
        guard currentCredentials == credentials, connection.applying(to: credentials) != credentials else { return }
        try credentialStore.saveAPICredentials(connection.applying(to: credentials))
        connectionDidChange()
    }

    // MARK: - Loading

    /// The last request of the open tab.
    var tabRequest: AppleAdsRequest {
        switch tab {
        case .popularity: popularity.request
        case .campaigns: campaigns.request
        case .apps: apps.request
        }
    }

    var isLoading: Bool {
        tabRequest == .running || accountsRequest == .running
    }

    /// Whether there is something on the open tab that can be loaded again.
    var canRefresh: Bool {
        !isLoading && (tab != .popularity || popularity.query != nil)
    }

    /// Repeats the last search or loads the list of the open tab again.
    func refresh() {
        loadAccounts()
        switch tab {
        case .popularity: popularity.repeatSearch()
        case .campaigns: campaigns.load()
        case .apps: apps.load()
        }
    }

    private func loadTab() {
        guard isConnected else { return }
        switch tab {
        case .popularity: break
        case .campaigns: campaigns.loadIfNeeded()
        case .apps: apps.loadIfNeeded()
        }
    }
}

extension AppleAdsPlatformWorkspaceModel {
    /// The app has one services object. Tests and previews make their own.
    private static let models = NSMapTable<AppServices, AppleAdsPlatformWorkspaceModel>.weakToStrongObjects()

    /// The model of the page. It lives until the app quits, so that search terms, results and
    /// lists are still there after another page was open or the window was closed.
    static func model(for services: AppServices) -> AppleAdsPlatformWorkspaceModel {
        if let model = models.object(forKey: services) { return model }
        let model = AppleAdsPlatformWorkspaceModel(
            api: services.appleAdsPlatformAPI,
            credentialStore: services.appleAdsCredentialStore,
            appResolver: services.appResolver
        )
        models.setObject(model, forKey: services)
        return model
    }
}

private extension AppleAdsCredentials {
    func hasSameKey(as other: AppleAdsCredentials) -> Bool {
        clientID == other.clientID
            && teamID == other.teamID
            && keyID == other.keyID
            && privateKey == other.privateKey
    }
}
