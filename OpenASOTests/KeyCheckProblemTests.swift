import CryptoKit
import Foundation
import Testing
@testable import OpenASO

struct KeyCheckProblemTests {
    private let date = Date(timeIntervalSince1970: 1_800_000_000)

    // MARK: App Store Connect

    @Test
    func aRefusedAppStoreConnectKeyIsRemembered() {
        let problem = appStoreConnect(OpenASOError.providerUnavailable("HTTP 401"))

        #expect(problem.isAboutKey)
        #expect(problem.text.message.contains("Issuer ID, the Key ID and the file belong together"))
        #expect(problem.savedCheck(at: date) == SavedKeyCheck(
            date: date, problem: problem.text.message, details: "HTTP 401"
        ))
    }

    @Test
    func aKeyWithTooFewRightsNamesTheRole() {
        let problem = appStoreConnect(OpenASOError.providerUnavailable("HTTP 403"))

        #expect(problem.isAboutKey)
        #expect(problem.text.message.contains("role"))
    }

    @Test
    func textThatIsNoKeyAsksForTheWholeFile() {
        let credentials = AppStoreConnectCredentials(issuerID: "issuer", keyID: "key", privateKey: "abc")
        let problem = KeyCheckProblem.appStoreConnect(OpenASOError.unexpectedResponse, credentials: credentials)

        #expect(problem.isAboutKey)
        #expect(problem.text.message.contains(".p8 file"))
    }

    @Test(arguments: [
        OpenASOError.networkUnavailable, .rateLimited, .providerUnavailable("HTTP 500"), .unexpectedResponse
    ])
    func problemsOfAppleOrTheInternetSayNothingAboutTheKey(error: OpenASOError) {
        #expect(!appStoreConnect(error).isAboutKey)
        #expect(appStoreConnect(error).savedCheck(at: date) == nil)
        #expect(!KeyCheckProblem.appleAds(error).isAboutKey)
        #expect(KeyCheckProblem.appleAds(error).savedCheck(at: date) == nil)
    }

    // MARK: Apple Ads

    @Test
    func aRefusedAppleAdsKeyIsRecognised() {
        for text in [
            "Apple Ads Platform API: [tokenFetchFailed] Token endpoint returned HTTP 400: {\"error\":\"invalid_client\"}",
            "Apple Ads Platform API: HTTP 401"
        ] {
            let problem = KeyCheckProblem.appleAds(OpenASOError.providerUnavailable(text))
            #expect(problem.isAboutKey)
            #expect(problem.text.message.contains("three IDs"))
            #expect(problem.text.details == text)
        }
    }

    @Test
    func aUserWithoutAPIAccessLearnsWhoCanGiveIt() {
        let problem = KeyCheckProblem.appleAds(OpenASOError.providerUnavailable("Apple Ads Platform API: HTTP 403"))

        #expect(problem.text.message.contains("administrator"))
    }

    @Test
    func anUnreadableAppleAdsKeyAsksForTheWholeText() {
        let problem = KeyCheckProblem.appleAds(OpenASOError.providerUnavailable(
            "Apple Ads Platform API: [jwtSigningFailed] Failed to parse EC private key"
        ))

        #expect(problem.isAboutKey)
        #expect(problem.text.message.contains("private-key.pem"))
    }

    @Test
    func aFailedTokenRequestWithoutInternetIsNotTheKeysFault() {
        let problem = KeyCheckProblem.appleAds(OpenASOError.providerUnavailable(
            "Apple Ads Platform API: [tokenFetchFailed] Network error while fetching access token"
        ))

        #expect(!problem.isAboutKey)
        #expect(problem.text.message.contains("internet connection"))
    }

    @Test
    func numbersInsideOtherNumbersAreNoStatusCodes() {
        let problem = KeyCheckProblem.appleAds(OpenASOError.providerUnavailable("Request 74013 failed with HTTP 500"))

        #expect(!problem.isAboutKey)
    }

    private func appStoreConnect(_ error: OpenASOError) -> KeyCheckProblem {
        KeyCheckProblem.appStoreConnect(error, credentials: AppStoreConnectCredentials(
            issuerID: "issuer", keyID: "key", privateKey: P256.Signing.PrivateKey().pemRepresentation
        ))
    }
}
