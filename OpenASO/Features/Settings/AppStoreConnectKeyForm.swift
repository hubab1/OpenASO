import Foundation
import Observation

/// The App Store Connect key while a person types, checks, replaces or removes it.
@MainActor
@Observable
final class AppStoreConnectKeyForm {
    var issuerID = ""
    var keyID = ""
    var privateKey = ""

    private(set) var isChecking = false
    /// The saved key stays in use until Apple has accepted the new one.
    private(set) var isReplacing = false
    /// Why the last attempt failed.
    private(set) var problem: ErrorText?

    var entered: AppStoreConnectCredentials {
        AppStoreConnectCredentials(issuerID: issuerID, keyID: keyID, privateKey: privateKey)
    }

    /// Saves the key only after Apple has accepted it.
    func connect(using services: AppServices) async {
        let credentials = entered.trimmed
        guard credentials.isComplete, !isChecking else { return }
        problem = nil
        isChecking = true
        defer { isChecking = false }
        do {
            try await services.appStoreConnectReviewService.validateCredentials(credentials)
        } catch {
            let refusal = KeyCheckProblem.appStoreConnect(error, credentials: credentials).text
            problem = ErrorText(
                "\(refusal.message) \(isReplacing ? "Your saved key was kept." : "Nothing was saved.")",
                details: refusal.details
            )
            return
        }
        do {
            try services.appStoreConnectCredentialStore.save(credentials, check: SavedKeyCheck(date: .now))
            clear()
            services.ownReviewDownload.start()
        } catch {
            problem = ErrorText(error)
        }
    }

    func checkSavedKey(using services: AppServices) async {
        let store = services.appStoreConnectCredentialStore
        guard store.hasCompleteCredentials, !isChecking else { return }
        problem = nil
        isChecking = true
        defer { isChecking = false }
        do {
            try await services.appStoreConnectReviewService.validateCredentials(store.credentials)
            store.recordCheck(SavedKeyCheck(date: .now))
        } catch {
            let refusal = KeyCheckProblem.appStoreConnect(error, credentials: store.credentials)
            if let check = refusal.savedCheck(at: .now) {
                store.recordCheck(check)
            } else {
                problem = refusal.text
            }
        }
    }

    func startReplacing(_ saved: AppStoreConnectCredentials) {
        clear()
        issuerID = saved.issuerID
        keyID = saved.keyID
        isReplacing = true
    }

    func removeKey(from store: AppStoreConnectCredentialStore) {
        store.clear()
        clear()
    }

    /// Forgets everything typed, also the text of the private key.
    func clear() {
        issuerID = ""
        keyID = ""
        privateKey = ""
        problem = nil
        isReplacing = false
    }

    func showProblem(_ problem: ErrorText?) {
        self.problem = problem
    }
}
