import Foundation
import Testing
@testable import OpenASO

struct AppleAdsConnectionStateTests {
    private let checkedAt = Date(timeIntervalSince1970: 1_700_000_000)

    // MARK: Saved state

    @Test
    func anExpiredSignInIsShownAsExpiredAlthoughItIsStillSaved() {
        #expect(state(requiresReconnect: true) == .expiredSession)
    }

    @Test
    func withoutASignInNothingIsConnected() {
        #expect(state(hasSession: false, requiresReconnect: true) == .notConnected)
    }

    @Test
    func aSignInWithoutAnAppAsksForTheApp() {
        #expect(state(hasApp: false) == .noLinkedApps)
    }

    @Test
    func onlyACheckedSignInIsConnected() {
        #expect(state(checkedAt: checkedAt) == .connected(checkedAt: checkedAt))
        #expect(state(checkedAt: nil) == .notChecked)
    }

    @Test
    func typedExpiryRetainsManualPopularityContext() {
        #expect(
            !AppleAdsConnectionState.shouldClearManualPopularityContext(
                after: AppleAdsWebSessionExpiredError()
            )
        )
        #expect(
            AppleAdsConnectionState.shouldClearManualPopularityContext(
                after: OpenASOError.appNotFound
            )
        )
    }

    @Test
    func reconnectRequirementOverridesFreshAndStalePopularityIndicators() {
        let updatedAt = Date(timeIntervalSince1970: 1_700_000_000)
        let reconnectState = KeywordPopularityIndicatorState.reconnectRequired(
            message: KeywordPopularityIndicatorState.reconnectRequiredDetail
        )

        #expect(
            KeywordPopularityIndicatorState.none
                .overridingForAppleAdsReconnectRequirement(true) == reconnectState
        )
        #expect(
            KeywordPopularityIndicatorState.stale(lastUpdatedAt: updatedAt)
                .overridingForAppleAdsReconnectRequirement(true) == reconnectState
        )
        #expect(
            KeywordPopularityIndicatorState.stale(lastUpdatedAt: updatedAt)
                .overridingForAppleAdsReconnectRequirement(false) == .stale(lastUpdatedAt: updatedAt)
        )
        #expect(
            KeywordPopularityIndicatorState.unavailable(message: "Popularity unavailable in this storefront.")
                .overridingForAppleAdsReconnectRequirement(true)
                == .unavailable(message: "Popularity unavailable in this storefront.")
        )
    }

    // MARK: Failed attempts

    @Test
    func anEndedSignInIsExpired() {
        #expect(AppleAdsWebAccessFailure(AppleAdsWebSessionExpiredError()) == .state(.expiredSession))
    }

    @Test
    func anAccountWithoutCampaignsAsksForTheApp() {
        #expect(AppleAdsWebAccessFailure(AppleAdsAppMissingError()) == .state(.noLinkedApps))
    }

    @Test(arguments: ["HTTP 500", "HTTP 403"])
    func otherAnswersOfAppleAdsKeepTheirTechnicalTextBehindDetails(answer: String) {
        guard case .state(.apiIssue(let text)) = AppleAdsWebAccessFailure(OpenASOError.providerUnavailable(answer))
        else {
            Issue.record("Expected a problem with Apple Ads")
            return
        }

        #expect(!text.message.contains("HTTP"))
        #expect(text.details == answer)
    }

    @Test
    func closingTheSignInWindowChangesNothing() {
        #expect(AppleAdsWebAccessFailure(AppleAdsWebLoginError.closedBeforeCapture) == .unchanged(nil))
        #expect(AppleAdsWebAccessFailure(CancellationError()) == .unchanged(nil))
    }

    @Test
    func aSlowSignInCanBeStartedAgain() {
        #expect(AppleAdsWebAccessFailure(AppleAdsWebLoginError.timedOut)
            == .unchanged(ErrorText("The sign-in took longer than five minutes. Start it again.")))
    }

    @Test
    func theAppleAccountOfThisMacIsNotUsedByItself() {
        #expect(AppleAdsWebAccessFailure(AppleAdsWebLoginError.explicitAccountRequired)
            == .state(.accountSelectionRequired))
    }

    @Test
    func withoutInternetOrAKeychainTheSignInIsNotCalledBroken() {
        for error in [
            OpenASOError.networkUnavailable,
            .rateLimited,
            .providerUnavailable("Your Keychain didn't accept the sign-in. Unlock it and try again.")
        ] {
            guard case .unchanged(let text) = AppleAdsWebAccessFailure(error) else {
                Issue.record("\(error) says nothing about the sign-in")
                continue
            }
            #expect(text != nil)
        }
    }

    private func state(
        hasSession: Bool = true,
        requiresReconnect: Bool = false,
        hasApp: Bool = true,
        checkedAt: Date? = nil
    ) -> AppleAdsConnectionState {
        .inferred(
            hasSession: hasSession,
            requiresReconnect: requiresReconnect,
            hasApp: hasApp,
            checkedAt: checkedAt
        )
    }
}
