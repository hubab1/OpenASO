import Foundation
import Testing
@testable import OpenASO

struct OpenASOErrorTests {
    private static let offline = "Your Mac is offline. Connect to the internet and try again."
    private static let unreachable = "OpenASO can't reach Apple. Check your internet connection and try again."
    private static let blocked = "OpenASO can't connect. Check your internet connection and your firewall, then try again."
    private static let limited = "Apple is limiting requests. Try again in a few minutes."
    private static let serversFailed = "Apple has a problem with its servers. Try again in a few minutes."
    private static let pageChanged = "The App Store page has changed. Check for an OpenASO update."
    private static let unusable = "OpenASO got an answer it can't use. Try again in a few minutes."

    @Test(arguments: [
        (URLError(.notConnectedToInternet), offline, "NSURLErrorDomain -1009"),
        (URLError(.timedOut), unreachable, "NSURLErrorDomain -1001"),
        (URLError(.cannotFindHost), unreachable, "NSURLErrorDomain -1003"),
        (URLError(.cannotParseResponse), unusable, "NSURLErrorDomain -1017"),
        (POSIXError(.EPERM), blocked, "NSPOSIXErrorDomain 1"),
        (OpenASOError.status(429, from: "itunes.apple.com"), limited, "HTTP 429 from itunes.apple.com"),
        (OpenASOError.status(403, from: "apps.apple.com"), limited, "HTTP 403 from apps.apple.com"),
        (OpenASOError.status(503, from: "itunes.apple.com"), serversFailed, "HTTP 503 from itunes.apple.com"),
        (OpenASOError.status(400, from: "itunes.apple.com"), unusable, "HTTP 400 from itunes.apple.com"),
        (SearchRankingProviderError.responseFailure(.pageShapeChanged), pageChanged, "pageShapeChanged"),
        (SearchRankingProviderError.httpStatus(404), pageChanged, "HTTP 404"),
    ] as [(any Error, String, String)])
    func aSentenceSaysWhatHappenedAndTheCodeStaysInTheDetails(
        error: any Error,
        message: String,
        details: String
    ) throws {
        let text = ErrorText(error)

        #expect(text.message == message)
        #expect(try #require(text.details).hasPrefix(details))
        #expect(OpenASOError.map(error).localizedDescription == message)
    }

    @Test(arguments: [
        (.transport(code: -1009), .response(.pageShapeChanged), offline),
        (.response(.pageShapeChanged), .transport(code: -1009), offline),
        (.httpStatus(429), .transport(code: -1009), offline),
        (.response(.decodingFailed), .httpStatus(403), limited),
        (.httpStatus(503), .httpStatus(429), limited),
        (.transport(code: -1001), .httpStatus(503), serversFailed),
        (.response(.pageShapeChanged), .transport(code: -1001), unreachable),
        (.transport(code: nil), .response(.decodingFailed), unreachable),
        (.httpStatus(400), .response(.decodingFailed), pageChanged),
        (.provider, .other, unusable),
    ] as [(SearchRankingFailureCategory, SearchRankingFailureCategory, String)])
    func theMoreHelpfulCauseIsToldWhenBothSourcesFail(
        page: SearchRankingFailureCategory,
        search: SearchRankingFailureCategory,
        message: String
    ) {
        let error = SearchRankingProviderError.allProvidersFailed(
            primary: SearchRankingFailureContext(provider: .appStoreWeb, category: page),
            fallback: SearchRankingFailureContext(provider: .iTunesFallback, category: search)
        )

        #expect(ErrorText(error).message == message)
        #expect(error.localizedDescription == message)
    }

    @Test
    func theDetailsNameBothSources() {
        let error = SearchRankingProviderError.allProvidersFailed(
            primary: SearchRankingFailureContext(provider: .appStoreWeb, category: .response(.pageShapeChanged)),
            fallback: SearchRankingFailureContext(provider: .iTunesFallback, category: .httpStatus(429))
        )

        #expect(ErrorText(error).details == "pageShapeChanged from apps.apple.com, HTTP 429 from itunes.apple.com")
    }

    @Test @MainActor
    func aCheckWithoutInternetSaysThatTheMacIsOffline() async throws {
        let client = MockHTTPClient { _ in throw URLError(.notConnectedToInternet) }
        let provider = SearchRankingProviderFactory.makeProduction(httpClient: client)

        do {
            _ = try await provider.search(keyword: "notes", storefrontCode: "us", platform: .iphone, limit: 200)
            Issue.record("A check without internet must fail.")
        } catch {
            #expect(ErrorText(error).message == Self.offline)
            #expect(OpenASOError.map(error) == .networkUnavailable)
        }
    }

    @Test
    func aServiceThatIsNotFromAppleIsCalledByItsName() throws {
        let url = try #require(URL(string: "https://example.com/page"))
        let timeout = URLError(.timedOut, userInfo: [NSURLErrorFailingURLErrorKey: url])

        #expect(ErrorText(timeout).message
            == "OpenASO can't reach example.com. Check your internet connection and try again.")
        #expect(ErrorText(OpenASOError.status(500, from: "example.com")).message
            == "example.com has a problem with its servers. Try again in a few minutes.")
    }

    @Test
    func aRefusedAppStoreConnectKeySaysWhereToLook() {
        let host = "api.appstoreconnect.apple.com"

        #expect(ErrorText(OpenASOError.status(401, from: host)).message.contains("Check it in Settings."))
        #expect(ErrorText(OpenASOError.status(403, from: host)).message.contains("role"))
    }

    @Test
    func anErrorWithoutASentenceGetsOne() {
        struct UnknownError: Error {}

        let unknown = ErrorText(UnknownError())
        #expect(unknown.message == "OpenASO couldn't finish this. Try again.")
        #expect(unknown.details?.contains("UnknownError") == true)

        let status = ErrorText(OpenASOError.providerUnavailable("Apple Ads: HTTP 401"))
        #expect(status == ErrorText("OpenASO couldn't finish this. Try again.", details: "Apple Ads: HTTP 401"))
    }

    @Test
    func theSentenceOfAServiceStaysAsItIs() {
        let sentence = "Enter a reply before sending."

        #expect(ErrorText(OpenASOError.providerUnavailable(sentence)) == ErrorText(sentence))
    }

    @Test
    func errorsWithTheSameCauseAreEqual() {
        #expect(OpenASOError.offline == .networkUnavailable)
        #expect(OpenASOError.status(429, from: "itunes.apple.com") == .rateLimited)
        #expect(OpenASOError.offline != .rateLimited)
        #expect(OpenASOError.providerUnavailable("One") != .providerUnavailable("Two"))
    }

    @Test
    func theMCPServerGetsTheTechnicalTextToo() {
        let error = OpenASOMCPErrorDTO(OpenASOError.status(429, from: "itunes.apple.com"))

        #expect(error.code == "rate_limited")
        #expect(error.message == "\(Self.limited) Details: HTTP 429 from itunes.apple.com")
    }
}
