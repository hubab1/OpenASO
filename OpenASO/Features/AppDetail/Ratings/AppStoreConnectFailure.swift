import CryptoKit
import Foundation

/// Why App Store Connect did not do what it was asked for, and whether Settings can help.
struct AppStoreConnectFailure: Equatable, Sendable {
    let text: ErrorText
    /// Another try would fail in the same way until somebody changes the saved key.
    let isAboutKey: Bool

    init(_ error: any Error) {
        let original = ErrorText(error)
        let details = original.details ?? original.message
        let isUnreadableKey = error is CryptoKitError || error is CryptoKitASN1Error
            || details.contains("private key must be")

        if isUnreadableKey || details.contains("HTTP 401") {
            self.init("App Store Connect didn't accept your key. Check it in Settings.", details: details, isAboutKey: true)
        } else if details.contains("HTTP 403") {
            self.init(
                "App Store Connect refused access with your key. Its role may be too low, "
                    + "or the Account Holder has to accept a new agreement.",
                details: details, isAboutKey: true
            )
        } else {
            switch OpenASOError.map(error) {
            case .networkUnavailable:
                self.init("App Store Connect can't be reached. Check your internet connection and try again.")
            case .rateLimited:
                self.init("App Store Connect gets too many requests at the moment. Try again in a few minutes.")
            case .appNotFound:
                self.init("App Store Connect can't find this review. The customer may have deleted it.")
            default:
                self.init("App Store Connect didn't answer as expected. Try again in a few minutes.", details: details)
            }
        }
    }

    private init(_ message: String, details: String? = nil, isAboutKey: Bool = false) {
        text = ErrorText(message, details: details)
        self.isAboutKey = isAboutKey
    }
}
