import Foundation
import Observation

struct AppleAdsCredentials: Equatable, Sendable {
    var clientID: String
    var teamID: String
    var keyID: String
    var privateKey: String
    var orgID: String
    var adAccountID: String

    init(
        clientID: String,
        teamID: String,
        keyID: String,
        privateKey: String,
        orgID: String = "",
        adAccountID: String = ""
    ) {
        self.clientID = clientID
        self.teamID = teamID
        self.keyID = keyID
        self.privateKey = privateKey
        self.orgID = orgID
        self.adAccountID = adAccountID
    }

    var trimmed: AppleAdsCredentials {
        AppleAdsCredentials(
            clientID: clientID.trimmingCharacters(in: .whitespacesAndNewlines),
            teamID: teamID.trimmingCharacters(in: .whitespacesAndNewlines),
            keyID: keyID.trimmingCharacters(in: .whitespacesAndNewlines),
            privateKey: privateKey.trimmingCharacters(in: .whitespacesAndNewlines),
            orgID: orgID.trimmingCharacters(in: .whitespacesAndNewlines),
            adAccountID: adAccountID.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    var isComplete: Bool {
        let credentials = trimmed
        return !credentials.clientID.isEmpty
            && !credentials.teamID.isEmpty
            && !credentials.keyID.isEmpty
            && !credentials.privateKey.isEmpty
            && !credentials.adAccountID.isEmpty
    }

    var canVerify: Bool {
        let credentials = trimmed
        return !credentials.clientID.isEmpty
            && !credentials.teamID.isEmpty
            && !credentials.keyID.isEmpty
            && !credentials.privateKey.isEmpty
    }

    /// What Apple checks. The ad account can change without a new check.
    fileprivate var keyParts: [String] {
        [clientID, teamID, keyID, privateKey]
    }

    var privateKeyValidationIssue: String? {
        let key = trimmed.privateKey
        guard !key.isEmpty else { return nil }

        if key.contains("-----BEGIN PUBLIC KEY-----") {
            return "This is the public key, which goes into Apple Ads. Paste the text of private-key.pem here."
        }

        if key.contains("-----BEGIN ENCRYPTED PRIVATE KEY-----") {
            return "This key is protected with a password. Create one without a password, as described above."
        }

        let hasPKCS8PrivateKey = key.contains("-----BEGIN PRIVATE KEY-----")
            && key.contains("-----END PRIVATE KEY-----")
        let hasECPrivateKey = key.contains("-----BEGIN EC PRIVATE KEY-----")
            && key.contains("-----END EC PRIVATE KEY-----")
        guard hasPKCS8PrivateKey || hasECPrivateKey else {
            return "Paste the private key you created (private-key.pem), including the BEGIN and END lines."
        }

        return nil
    }
}

@MainActor
@Observable
final class AppleAdsCredentialStore {
    private enum DefaultsKey {
        static let clientID = "appleAds.clientID"
        static let teamID = "appleAds.teamID"
        static let keyID = "appleAds.keyID"
        static let orgID = "appleAds.orgID"
        static let adAccountID = "appleAds.adAccountID"
        static let adAccounts = "appleAds.adAccounts"
        static let lastCheck = "appleAds.lastCheck"
    }

    private let defaults: UserDefaults
    private let keychain: any KeychainService
    private let keychainItemPresence: KeychainItemPresenceStore
    private let keychainService: String
    private let privateKeyAccount = "private-key"
    private let webLoginKeychainService: String
    private let webLoginCredentialsAccount = "login-credentials"

    private(set) var apiCredentials: AppleAdsCredentials
    /// Nil for a key that was never checked, such as one that an older version saved.
    private(set) var lastAPICheck: SavedKeyCheck?
    /// The ad accounts that Apple listed at the last check.
    private(set) var adAccounts: [AppleAdsPlatformAccount]
    private(set) var webLoginCredentials: AppleAdsWebLoginCredentials

    init(
        defaults: UserDefaults = .openASOShared,
        keychain: any KeychainService = SystemKeychainService(),
        namespace: AppNamespace = .current,
        loadsEnvironmentCredentials: Bool = true
    ) {
        self.defaults = defaults
        self.keychain = keychain
        self.keychainService = namespace.keychainService("apple-ads")
        self.webLoginKeychainService = namespace.keychainService("apple-ads-web-login")
        let keychainItemPresence = KeychainItemPresenceStore(defaults: defaults)
        self.keychainItemPresence = keychainItemPresence
        let environment = loadsEnvironmentCredentials ? EnvironmentAppleAdsCredentials.load() : EnvironmentAppleAdsCredentials()
        self.apiCredentials = AppleAdsCredentials(
            clientID: defaults.string(forKey: DefaultsKey.clientID) ?? environment.clientID,
            teamID: defaults.string(forKey: DefaultsKey.teamID) ?? environment.teamID,
            keyID: defaults.string(forKey: DefaultsKey.keyID) ?? environment.keyID,
            privateKey: keychainItemPresence.contains(service: keychainService, account: privateKeyAccount)
                ? Self.readSecret(service: keychainService, account: privateKeyAccount, keychain: keychain) ?? environment.privateKey
                : environment.privateKey,
            orgID: defaults.string(forKey: DefaultsKey.orgID) ?? environment.orgID,
            adAccountID: defaults.string(forKey: DefaultsKey.adAccountID) ?? environment.adAccountID
        )
        self.lastAPICheck = defaults.codable(SavedKeyCheck.self, forKey: DefaultsKey.lastCheck)
        self.adAccounts = defaults.codable([AppleAdsPlatformAccount].self, forKey: DefaultsKey.adAccounts) ?? []
        self.webLoginCredentials = keychainItemPresence.contains(service: webLoginKeychainService, account: webLoginCredentialsAccount)
            ? Self.readWebLoginCredentials(
                service: webLoginKeychainService,
                account: webLoginCredentialsAccount,
                keychain: keychain
            ) ?? AppleAdsWebLoginCredentials(username: "", password: "")
            : AppleAdsWebLoginCredentials(username: "", password: "")
    }

    var hasCompleteAPICredentials: Bool {
        apiCredentials.canVerify
    }

    var hasWebLoginCredentials: Bool {
        webLoginCredentials.isComplete
    }

    /// Without `adAccounts` and `check`, those of the same key stay. The Apple Ads page saves the key again when
    /// a person chooses another ad account.
    func saveAPICredentials(
        _ credentials: AppleAdsCredentials,
        adAccounts: [AppleAdsPlatformAccount]? = nil,
        check: SavedKeyCheck? = nil
    ) throws {
        let trimmedCredentials = credentials.trimmed
        let isNewKey = trimmedCredentials.keyParts != apiCredentials.keyParts
        // The key comes first. When the Keychain refuses it, the IDs of the old key must stay as they are.
        try Self.saveSecret(
            trimmedCredentials.privateKey,
            service: keychainService,
            account: privateKeyAccount,
            keychain: keychain
        )
        keychainItemPresence.markPresent(service: keychainService, account: privateKeyAccount)
        defaults.set(trimmedCredentials.clientID, forKey: DefaultsKey.clientID)
        defaults.set(trimmedCredentials.teamID, forKey: DefaultsKey.teamID)
        defaults.set(trimmedCredentials.keyID, forKey: DefaultsKey.keyID)
        defaults.set(trimmedCredentials.orgID, forKey: DefaultsKey.orgID)
        defaults.set(trimmedCredentials.adAccountID, forKey: DefaultsKey.adAccountID)
        self.apiCredentials = trimmedCredentials
        if adAccounts != nil || isNewKey { saveAdAccounts(adAccounts ?? []) }
        if isNewKey { recordAPICheck(nil) }
        if check != nil { recordAPICheck(check) }
    }

    /// Keeps what Apple says about the key while other pages use it, so that Settings never claims something else.
    /// Answers for a key that was replaced in the meantime don't count.
    func recordAPICheck(_ check: SavedKeyCheck, of credentials: AppleAdsCredentials) {
        guard credentials.trimmed.keyParts == apiCredentials.keyParts else { return }
        recordAPICheck(check)
    }

    func recordAPICheck(_ check: SavedKeyCheck?) {
        var check = check
        if check?.isAccepted == true { check?.firstAcceptedAt = lastAPICheck?.worksSince }
        defaults.setCodable(check, forKey: DefaultsKey.lastCheck)
        lastAPICheck = check
    }

    func saveAdAccounts(_ accounts: [AppleAdsPlatformAccount]) {
        defaults.setCodable(accounts.isEmpty ? nil : accounts, forKey: DefaultsKey.adAccounts)
        adAccounts = accounts
    }

    func selectAdAccount(_ accountID: Int64) {
        defaults.set(String(accountID), forKey: DefaultsKey.adAccountID)
        apiCredentials.adAccountID = String(accountID)
    }

    func clearAPICredentials() {
        recordAPICheck(nil)
        saveAdAccounts([])
        defaults.removeObject(forKey: DefaultsKey.clientID)
        defaults.removeObject(forKey: DefaultsKey.teamID)
        defaults.removeObject(forKey: DefaultsKey.keyID)
        defaults.removeObject(forKey: DefaultsKey.orgID)
        defaults.removeObject(forKey: DefaultsKey.adAccountID)
        keychain.delete(service: keychainService, account: privateKeyAccount)
        keychainItemPresence.markAbsent(service: keychainService, account: privateKeyAccount)
        apiCredentials = AppleAdsCredentials(clientID: "", teamID: "", keyID: "", privateKey: "")
    }

    func saveWebLoginCredentials(_ credentials: AppleAdsWebLoginCredentials) throws {
        let trimmedCredentials = credentials.trimmed
        guard trimmedCredentials.isComplete else {
            throw OpenASOError.providerUnavailable("Enter your Apple Account and its password.")
        }

        let data = try JSONEncoder().encode(trimmedCredentials)
        do {
            try keychain.save(data, service: webLoginKeychainService, account: webLoginCredentialsAccount)
            keychainItemPresence.markPresent(service: webLoginKeychainService, account: webLoginCredentialsAccount)
            self.webLoginCredentials = trimmedCredentials
        } catch {
            throw OpenASOError.providerUnavailable("Your Keychain didn't accept the login. Unlock it and try again.")
        }
    }

    func clearWebLoginCredentials() {
        keychain.delete(service: webLoginKeychainService, account: webLoginCredentialsAccount)
        keychainItemPresence.markAbsent(service: webLoginKeychainService, account: webLoginCredentialsAccount)
        webLoginCredentials = AppleAdsWebLoginCredentials(username: "", password: "")
    }

    private static func saveSecret(
        _ secret: String,
        service: String,
        account: String,
        keychain: any KeychainService
    ) throws {
        let secretData = Data(secret.utf8)
        do {
            try keychain.save(secretData, service: service, account: account)
        } catch {
            throw OpenASOError.providerUnavailable("Your Keychain didn't accept the private key. Unlock it and try again.")
        }
    }

    private static func readSecret(service: String, account: String, keychain: any KeychainService) -> String? {
        guard let data = keychain.data(service: service, account: account) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func readWebLoginCredentials(
        service: String,
        account: String,
        keychain: any KeychainService
    ) -> AppleAdsWebLoginCredentials? {
        guard let data = keychain.data(service: service, account: account) else { return nil }
        return try? JSONDecoder().decode(AppleAdsWebLoginCredentials.self, from: data)
    }
}

struct EnvironmentAppleAdsCredentials {
    var clientID = ""
    var teamID = ""
    var keyID = ""
    var privateKey = ""
    var orgID = ""
    var adAccountID = ""

    static func load(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> EnvironmentAppleAdsCredentials {
        let environment = mergedEnvironment(processEnvironment: environment)
        let privateKey = value(
            for: ["APPLE_SEARCH_ADS_PRIVATE_KEY", "privateKey"],
            environment: environment
        )
            .replacingOccurrences(of: "\\r\\n", with: "\n")
            .replacingOccurrences(of: "\\n", with: "\n")
        let privateKeyPath = value(
            for: ["APPLE_SEARCH_ADS_PRIVATE_KEY_PATH"],
            environment: environment
        )

        return EnvironmentAppleAdsCredentials(
            clientID: value(for: ["APPLE_SEARCH_ADS_CLIENT_ID", "clientId"], environment: environment),
            teamID: value(for: ["APPLE_SEARCH_ADS_TEAM_ID", "teamId"], environment: environment),
            keyID: value(for: ["APPLE_SEARCH_ADS_KEY_ID", "keyId"], environment: environment),
            privateKey: privateKey.isEmpty ? privateKeyContents(at: privateKeyPath) : privateKey,
            orgID: value(for: ["APPLE_SEARCH_ADS_ORG_ID", "orgId"], environment: environment),
            adAccountID: value(
                for: ["APPLE_ADS_PLATFORM_AD_ACCOUNT_ID", "APPLE_SEARCH_ADS_AD_ACCOUNT_ID", "adAccountId"],
                environment: environment
            )
        )
    }

    private static func mergedEnvironment(
        processEnvironment: [String: String]
    ) -> [String: String] {
        var environment = environmentFileValues(
            at: processEnvironment["OPENASO_ENV_FILE"]
        )
        for (key, value) in processEnvironment where !value.isEmpty {
            environment[key] = value
        }
        return environment
    }

    private static func environmentFileValues(at path: String?) -> [String: String] {
        guard let path, !path.isEmpty,
              let contents = try? String(contentsOfFile: path, encoding: .utf8)
        else {
            return [:]
        }

        return contents.split(whereSeparator: \.isNewline).reduce(into: [:]) { values, line in
            var entry = line.trimmingCharacters(in: .whitespaces)
            guard !entry.isEmpty, !entry.hasPrefix("#") else { return }
            if entry.hasPrefix("export ") {
                entry.removeFirst("export ".count)
            }
            guard let separator = entry.firstIndex(of: "=") else { return }

            let key = entry[..<separator].trimmingCharacters(in: .whitespaces)
            var value = entry[entry.index(after: separator)...].trimmingCharacters(in: .whitespaces)
            if value.count >= 2,
               let first = value.first,
               let last = value.last,
               (first == "\"" && last == "\"") || (first == "'" && last == "'") {
                value.removeFirst()
                value.removeLast()
            }
            guard !key.isEmpty else { return }
            values[key] = value
        }
    }

    private static func privateKeyContents(at path: String) -> String {
        guard !path.isEmpty else { return "" }
        return (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
    }

    private static func value(
        for names: [String],
        environment: [String: String]
    ) -> String {
        for name in names {
            if let value = environment[name], !value.isEmpty {
                return value
            }
        }
        return ""
    }
}
