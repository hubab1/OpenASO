import Foundation
import Observation

/// Signs in to Apple Ads with an Apple Account, checks the sign-in and signs out.
@MainActor
@Observable
final class AppleAdsWebAccess {
    private(set) var state: AppleAdsConnectionState
    /// Why the last attempt failed, when that says nothing about the sign-in itself.
    private(set) var problem: ErrorText?

    init(state: AppleAdsConnectionState = .notConnected) {
        self.state = state
    }

    /// Shows what is saved. A login Keychain that was locked at launch is read again.
    func load(from services: AppServices) {
        guard !state.isBusy else { return }
        let store = services.appleAdsWebSessionStore
        store.recoverSessionIfNeeded()
        state = .inferred(
            hasSession: store.hasSession,
            requiresReconnect: store.requiresReconnect,
            hasApp: services.settingsStore.popularityContextAppStoreID != nil,
            checkedAt: store.lastCheckedAt
        )
    }

    func signIn(using services: AppServices) async {
        await attempt(.openingBrowser, using: services) {
            _ = try await services.appleAdsWebSessionManager.refreshSession()
            try await findAppAndCheck(using: services)
        }
    }

    func check(using services: AppServices) async {
        await attempt(.detectingLinkedApp, using: services) {
            try await findAppAndCheck(using: services)
        }
    }

    /// Uses the sign-in that a person copied from another browser.
    /// - Returns: Whether the text contained a sign-in. The text can be thrown away then.
    func connect(withPastedText text: String, using services: AppServices) async -> Bool {
        guard !state.isBusy else { return false }
        do {
            _ = try services.appleAdsWebSessionManager.connectUsingPastedCookies(text)
        } catch {
            let reason = OpenASOError.map(error).localizedDescription
            problem = reason.contains("Keychain") ? ErrorText(reason) : ErrorText(
                "This text contains no Apple Ads sign-in. Repeat the steps on an Apple Ads page where you are signed in.",
                details: reason
            )
            return false
        }
        await check(using: services)
        return true
    }

    /// Popularity needs an app of the account. This one is used from now on, if Apple Ads accepts it.
    func use(appStoreID: Int64, using services: AppServices) async {
        await attempt(.validatingSession, using: services) {
            services.settingsStore.savePopularityContext(appStoreID: appStoreID, storefrontCode: nil)
            do {
                try await check(appStoreID: appStoreID, using: services)
            } catch {
                if AppleAdsConnectionState.shouldClearManualPopularityContext(after: error) {
                    services.settingsStore.clearPopularityContextAppStoreID()
                }
                throw error
            }
        }
    }

    /// Forgets the sign-in here and in the sign-in window, so that another Apple Account can be used.
    func signOut(
        using services: AppServices,
        removeWebsiteData: () async -> Void = { await AppleAdsWebLoginController.removeWebsiteData() }
    ) async {
        problem = nil
        services.appleAdsWebSessionStore.clear()
        services.settingsStore.clearPopularityContextAppStoreID()
        state = .notConnected
        await removeWebsiteData()
    }

    private func attempt(
        _ busyState: AppleAdsConnectionState,
        using services: AppServices,
        _ work: () async throws -> Void
    ) async {
        guard !state.isBusy else { return }
        problem = nil
        state = busyState
        do {
            try await work()
            let checkedAt = Date.now
            services.appleAdsWebSessionStore.recordCheck(at: checkedAt)
            state = .connected(checkedAt: checkedAt)
            services.refreshStaleKeywordPopularityAfterAppleAdsConnection()
        } catch {
            state = .notConnected
            load(from: services)
            switch AppleAdsWebAccessFailure(error) {
            case .state(let newState): state = newState
            case .unchanged(let text): problem = text
            }
        }
    }

    private func findAppAndCheck(using services: AppServices) async throws {
        if services.settingsStore.popularityContextAppStoreID == nil {
            state = .detectingLinkedApp
            let app = try await services.appleAdsWebSessionManager.resolveDefaultLinkedApp()
            services.settingsStore.savePopularityContext(
                appStoreID: app.adamId,
                storefrontCode: app.countryOrRegionCodes.first
            )
        }
        try await check(appStoreID: nil, using: services)
    }

    private func check(appStoreID: Int64?, using services: AppServices) async throws {
        state = .validatingSession
        _ = try await services.appleAdsWebSessionManager.validateSession(adamId: appStoreID)
    }
}
