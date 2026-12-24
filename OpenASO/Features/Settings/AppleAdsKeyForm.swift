import Foundation
import Observation

/// The key of the Apple Ads Platform API while a person types, checks, replaces or removes it.
@MainActor
@Observable
final class AppleAdsKeyForm {
    var clientID = ""
    var teamID = ""
    var keyID = ""
    var privateKey = ""

    private(set) var isChecking = false
    /// The saved key stays in use until Apple has accepted the new one.
    private(set) var isReplacing = false
    /// Why the last attempt failed.
    private(set) var problem: ErrorText?

    var entered: AppleAdsCredentials {
        AppleAdsCredentials(clientID: clientID, teamID: teamID, keyID: keyID, privateKey: privateKey)
    }

    /// Saves the key only after Apple has accepted it.
    func connect(using services: AppServices) async {
        var credentials = entered.trimmed
        guard credentials.canVerify, credentials.privateKeyValidationIssue == nil, !isChecking else { return }
        if isReplacing {
            credentials.adAccountID = services.appleAdsCredentialStore.apiCredentials.adAccountID
        }
        problem = nil
        isChecking = true
        defer { isChecking = false }
        let connection: AppleAdsPlatformConnection
        do {
            connection = try await services.appleAdsPlatformAPI.verify(credentials: credentials)
        } catch {
            let refusal = KeyCheckProblem.appleAds(error).text
            problem = ErrorText(
                "\(refusal.message) \(isReplacing ? "Your saved key was kept." : "Nothing was saved.")",
                details: refusal.details
            )
            return
        }
        do {
            try services.appleAdsCredentialStore.saveAPICredentials(
                connection.applying(to: credentials),
                adAccounts: connection.accounts,
                check: SavedKeyCheck(date: .now)
            )
            clear()
            services.refreshStaleKeywordPopularityAfterAppleAdsConnection()
        } catch {
            problem = ErrorText(error)
        }
    }

    func checkSavedKey(using services: AppServices) async {
        let store = services.appleAdsCredentialStore
        guard store.hasCompleteAPICredentials, !isChecking else { return }
        problem = nil
        isChecking = true
        defer { isChecking = false }
        do {
            let connection = try await services.appleAdsPlatformAPI.verify(credentials: store.apiCredentials)
            store.saveAdAccounts(connection.accounts)
            store.selectAdAccount(connection.selectedAdAccountID)
            store.recordAPICheck(SavedKeyCheck(date: .now))
            services.refreshStaleKeywordPopularityAfterAppleAdsConnection()
        } catch {
            let refusal = KeyCheckProblem.appleAds(error)
            if let check = refusal.savedCheck(at: .now) {
                store.recordAPICheck(check)
            } else {
                problem = refusal.text
            }
        }
    }

    func startReplacing(_ saved: AppleAdsCredentials) {
        clear()
        clientID = saved.clientID
        teamID = saved.teamID
        keyID = saved.keyID
        isReplacing = true
    }

    func removeKey(from store: AppleAdsCredentialStore) {
        store.clearAPICredentials()
        clear()
    }

    /// Forgets everything typed, also the text of the private key.
    func clear() {
        clientID = ""
        teamID = ""
        keyID = ""
        privateKey = ""
        problem = nil
        isReplacing = false
    }

    func showProblem(_ problem: ErrorText?) {
        self.problem = problem
    }
}
