import Foundation

/// Whether a list on the Apple Ads page waits for an answer, and why it did not get one.
enum AppleAdsRequest: Equatable, Sendable {
    /// Not asked yet, or answered.
    case idle
    case running
    case failed(AppleAdsFailure)

    var failure: AppleAdsFailure? {
        if case .failed(let failure) = self { failure } else { nil }
    }
}

/// Why Apple Ads did not answer, in plain words.
struct AppleAdsFailure: Equatable, Sendable {
    let text: ErrorText
    /// Trying again does not help before the key in Settings is changed.
    let needsSettings: Bool

    init(_ error: any Error) {
        switch OpenASOError.map(error) {
        case .networkUnavailable:
            text = ErrorText("Your Mac can't reach Apple Ads. Check your internet connection and try again.")
            needsSettings = false
        case .rateLimited:
            text = ErrorText("Apple Ads gets too many requests right now. Wait a minute and try again.")
            needsSettings = false
        case .providerUnavailable(let details) where Self.rejectsKey(details):
            text = ErrorText("Apple Ads didn't accept your key. Check the Platform API in Settings.", details: details)
            needsSettings = true
        case .providerUnavailable(let details) where details.contains("HTTP 403"):
            text = ErrorText("Your key has no access to this ad account. Check the role of its API user in Apple Ads.", details: details)
            needsSettings = false
        case .providerUnavailable(let message) where !message.hasPrefix(OfficialAppleAdsPlatformAPI.technicalErrorPrefix):
            text = ErrorText(message)
            needsSettings = false
        case let error:
            text = ErrorText(
                "Apple Ads didn't answer as expected. Try again in a few minutes.",
                details: error.localizedDescription
            )
            needsSettings = false
        }
    }

    private static func rejectsKey(_ details: String) -> Bool {
        ["invalid_client", "HTTP 401", "jwtSigningFailed"].contains(where: details.contains)
    }
}
