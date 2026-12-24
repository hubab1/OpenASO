import Foundation
import Testing
@testable import OpenASO

struct AppleAdsFailureTests {
    private func failure(_ details: String) -> AppleAdsFailure {
        AppleAdsFailure(OpenASOError.providerUnavailable("Apple Ads Platform API: \(details)"))
    }

    @Test
    func anOfflineMacIsNotTheFaultOfTheKey() {
        let failure = AppleAdsFailure(URLError(.notConnectedToInternet))

        #expect(failure.text.message.contains("Check your internet connection"))
        #expect(!failure.needsSettings)
    }

    @Test
    func tooManyRequestsNeedAMinute() {
        let failure = AppleAdsFailure(OpenASOError.rateLimited)

        #expect(failure.text.message.contains("Wait a minute"))
        #expect(!failure.needsSettings)
    }

    @Test(arguments: [
        "[tokenFetchFailed] HTTP 400 {\"error\":\"invalid_client\"}", "HTTP 401: Unauthorized",
        "[jwtSigningFailed] Invalid private key"
    ])
    func aRejectedKeyLeadsToSettings(details: String) {
        let failure = failure(details)

        #expect(failure.text.message == "Apple Ads didn't accept your key. Check the Platform API in Settings.")
        #expect(failure.text.details?.hasSuffix(details) == true)
        #expect(failure.needsSettings)
    }

    @Test
    func aMissingRoleIsNamed() {
        let failure = failure("HTTP 403: No access to this ad account.")

        #expect(failure.text.message.contains("Check the role of its API user"))
        #expect(!failure.needsSettings)
    }

    @Test
    func aTechnicalTextIsOnlyInTheDetails() {
        let failure = failure("HTTP 500: Internal error")

        #expect(failure.text.message == "Apple Ads didn't answer as expected. Try again in a few minutes.")
        #expect(failure.text.details == "Apple Ads Platform API: HTTP 500: Internal error")
    }

    @Test
    func aTextOfTheAppIsShownAsItIs() {
        let failure = AppleAdsFailure(OpenASOError.providerUnavailable("Your key works, but it can't open an ad account."))

        #expect(failure.text == ErrorText("Your key works, but it can't open an ad account."))
    }
}
