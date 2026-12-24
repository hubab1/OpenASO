import Foundation

/// Why a key could not be checked, in plain words.
struct KeyCheckProblem: Equatable {
    let text: ErrorText
    /// Whether the key was refused. Without internet, for example, nothing new is known about the key.
    let isAboutKey: Bool

    /// The result to keep for a saved key. Nil when the check found out nothing about it.
    func savedCheck(at date: Date) -> SavedKeyCheck? {
        isAboutKey ? SavedKeyCheck(date: date, problem: text.message, details: text.details) : nil
    }

    static func appStoreConnect(_ error: any Error, credentials: AppStoreConnectCredentials) -> KeyCheckProblem {
        let details = ErrorText.technicalDetails(of: error)
        guard (try? credentials.jwt.signed()) != nil else {
            return KeyCheckProblem(
                "OpenASO can't read this private key. Paste the whole text of the .p8 file, "
                    + "including the BEGIN and END lines.",
                details: details
            )
        }
        if mentions(["401", "unauthorized"], in: error) {
            return KeyCheckProblem(
                "Apple didn't accept this key. Check that the Issuer ID, the Key ID and the file belong together "
                    + "and that the key was not revoked.",
                details: details
            )
        }
        if mentions(["403", "forbidden"], in: error) {
            return KeyCheckProblem(
                "Apple refused access with this key. Its role may be too low, or the Account Holder has to accept "
                    + "a new agreement in App Store Connect.",
                details: details
            )
        }
        return answerMissing(error, from: "App Store Connect", details: details)
    }

    static func appleAds(_ error: any Error) -> KeyCheckProblem {
        let details = ErrorText.technicalDetails(of: error)
        if mentions(["jwtSigningFailed", "Failed to parse EC private key"], in: error) {
            return KeyCheckProblem(
                "OpenASO can't read this private key. Paste the whole text of private-key.pem, "
                    + "including the BEGIN and END lines.",
                details: details
            )
        }
        if mentions(["invalid_client", "401", "unauthorized"], in: error) {
            return KeyCheckProblem(
                "Apple didn't accept this key. Check that the three IDs and the private key belong together.",
                details: details
            )
        }
        if mentions(["403", "forbidden"], in: error) {
            return KeyCheckProblem(
                "Apple refused access with this key. Ask an administrator of your Apple Ads account to give your "
                    + "user API access.",
                details: details
            )
        }
        if mentions(["no accessible ad accounts"], in: error) {
            return KeyCheckProblem(
                "Apple accepted the key, but your user has no ad account. Finish the setup of your account in "
                    + "Apple Ads, then try again.",
                details: details
            )
        }
        return answerMissing(error, from: "Apple Ads", details: details)
    }

    private init(_ message: String, details: String) {
        text = ErrorText(message, details: details)
        isAboutKey = true
    }

    private init(notAboutKey text: ErrorText) {
        self.text = text
        isAboutKey = false
    }

    /// The internet connection or Apple's server is the problem, not the key.
    private static func answerMissing(
        _ error: any Error, from service: String, details: String
    ) -> KeyCheckProblem {
        let isOffline = OpenASOError.map(error) == .networkUnavailable
            || mentions(["NSURLErrorDomain", "Network error", "Failed to read token response"], in: error)
        if isOffline {
            return KeyCheckProblem(notAboutKey: ErrorText(
                "OpenASO can't reach Apple. Check your internet connection, then try again."
            ))
        }
        if OpenASOError.map(error) == .rateLimited || mentions(["429"], in: error) {
            return KeyCheckProblem(notAboutKey: ErrorText(
                "Apple limits the requests at the moment. Try again in a few minutes."
            ))
        }
        return KeyCheckProblem(notAboutKey: ErrorText(
            "\(service) didn't answer as expected. Try again in a few minutes.", details: details
        ))
    }

    /// The services report most problems as text, so the text decides. Numbers must stand alone.
    private static func mentions(_ words: [String], in error: any Error) -> Bool {
        let text = "\(error) \(OpenASOError.map(error).localizedDescription)"
        return words.contains { word in
            text.range(of: "(?<![0-9A-Za-z])\(word)(?![0-9A-Za-z])", options: [.regularExpression, .caseInsensitive]) != nil
        }
    }
}

private extension AppStoreConnectCredentials {
    var jwt: AppStoreConnectJWT {
        let credentials = trimmed
        return AppStoreConnectJWT(
            issuerID: credentials.issuerID, keyID: credentials.keyID, privateKey: credentials.privateKey
        )
    }
}
