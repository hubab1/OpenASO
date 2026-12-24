import Foundation

/// What OpenASO knows about the sign-in to Apple Ads, the way without a key.
enum AppleAdsConnectionState: Equatable {
    case notConnected
    case accountSelectionRequired
    case openingBrowser
    case detectingLinkedApp
    case validatingSession
    /// Signed in with an older version of OpenASO, which did not keep the date of the last check.
    case notChecked
    case connected(checkedAt: Date)
    case expiredSession
    /// Signed in, but nobody has told OpenASO which app belongs to the account.
    case noLinkedApps
    case apiIssue(ErrorText)

    var isBusy: Bool {
        switch self {
        case .openingBrowser, .detectingLinkedApp, .validatingSession: true
        default: false
        }
    }

    var isConnected: Bool {
        if case .connected = self { true } else { false }
    }

    /// Apple Ads answers only for an app of the account. Choosing another one can solve these two states.
    var asksForApp: Bool {
        switch self {
        case .noLinkedApps, .apiIssue: true
        default: false
        }
    }

    /// The state from what is saved, without a request to Apple.
    static func inferred(
        hasSession: Bool,
        requiresReconnect: Bool,
        hasApp: Bool,
        checkedAt: Date?
    ) -> AppleAdsConnectionState {
        guard hasSession else { return .notConnected }
        guard !requiresReconnect else { return .expiredSession }
        guard hasApp else { return .noLinkedApps }
        guard let checkedAt else { return .notChecked }
        return .connected(checkedAt: checkedAt)
    }

    /// Without the app that an expired sign-in used, the next sign-in would have to search for it again.
    static func shouldClearManualPopularityContext(after error: any Error) -> Bool {
        !(error is AppleAdsWebSessionExpiredError)
    }
}

/// What a failed attempt says about the sign-in to Apple Ads.
enum AppleAdsWebAccessFailure: Equatable {
    case state(AppleAdsConnectionState)
    /// Nothing new is known about the sign-in. Nil when the person stopped the attempt.
    case unchanged(ErrorText?)

    init(_ error: any Error) {
        self = switch error {
        case is AppleAdsWebSessionExpiredError:
            .state(.expiredSession)
        case is AppleAdsAppMissingError:
            .state(.noLinkedApps)
        case is AppleAdsPopularityMissingError:
            .state(.apiIssue(ErrorText(
                "Apple Ads sent no popularity. Your Apple Ads account may still need payment or tax details. "
                    + "Otherwise choose another one of your own apps.",
                details: error.localizedDescription
            )))
        case AppleAdsWebLoginError.explicitAccountRequired:
            .state(.accountSelectionRequired)
        case AppleAdsWebLoginError.timedOut:
            .unchanged(ErrorText("The sign-in took longer than five minutes. Start it again."))
        case AppleAdsWebLoginError.closedBeforeCapture, is CancellationError:
            .unchanged(nil)
        default:
            Self.failure(OpenASOError.map(error))
        }
    }

    private static func failure(_ error: OpenASOError) -> AppleAdsWebAccessFailure {
        switch error {
        case .networkUnavailable:
            .unchanged(ErrorText("OpenASO can't reach Apple. Check your internet connection, then try again."))
        case .rateLimited:
            .unchanged(ErrorText("Apple limits the requests at the moment. Try again in a few minutes."))
        case .providerUnavailable(let message) where message.contains("Keychain"):
            .unchanged(ErrorText(message))
        default:
            .state(.apiIssue(ErrorText(
                "Apple Ads didn't answer as expected. Try again later or choose another one of your own apps.",
                details: ErrorText.technicalDetails(of: error)
            )))
        }
    }
}
