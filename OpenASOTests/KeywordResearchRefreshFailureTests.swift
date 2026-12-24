import Foundation
import Testing
@testable import OpenASO

struct KeywordResearchRefreshFailureTests {
    private let project = makeProject()

    private func keyword(_ term: String) -> KeywordResearchKeywordSnapshot {
        makeKeyword(project: project, term: term)
    }

    @Test
    func theMessageCountsTheKeywords() {
        var failure = KeywordResearchRefreshFailure()
        #expect(failure.text == nil)

        failure.add(OpenASOError.unexpectedResponse, check: keyword("ai notetaker"))
        #expect(failure.text?.message == "The App Store didn't send results for “ai notetaker”.")

        failure.add(OpenASOError.providerUnavailable("Status 503"), check: keyword("voice memos"))
        #expect(failure.text?.message == "The App Store didn't send results for 2 keywords.")
        #expect(failure.text?.details == OpenASOError.unexpectedResponse.localizedDescription)
        #expect(failure.reasonToEndChecks == nil)

        failure.add(OpenASOError.unexpectedResponse, popularity: [keyword("ai notetaker")])
        #expect(
            failure.text?.message
                == "The App Store didn't send results for 2 keywords. Apple Ads didn't send popularity for “ai notetaker”."
        )
        #expect(!failure.endsPopularity)
    }

    @Test
    func tooManyRequestsEndTheChecks() {
        var failure = KeywordResearchRefreshFailure()
        failure.add(OpenASOError.rateLimited, check: keyword("one"))
        #expect(
            failure.reasonToEndChecks == "The App Store got too many requests. Wait a few minutes and try again."
        )

        failure.addSkipped(checks: [keyword("two"), keyword("three")])
        #expect(
            failure.text?.message
                == "The App Store got too many requests, so 3 keywords could not be checked. Wait a few minutes and try again."
        )
    }

    @Test
    func oneMessageIsEnoughWhenTheMacIsOffline() {
        var failure = KeywordResearchRefreshFailure()
        failure.add(OpenASOError.networkUnavailable, check: keyword("one"))
        failure.add(URLError(.notConnectedToInternet), popularity: [keyword("two")])
        failure.add(
            KeywordResearchMetricsIssue(code: .offline, message: "The same again."), popularity: keyword("one")
        )

        #expect(failure.text == ErrorText("Your Mac is offline. Connect to the internet and try again."))
        #expect(failure.reasonToEndChecks == failure.text?.message)
        #expect(failure.endsPopularity)
        #expect(failure.popularity.count == 2)
    }

    @Test
    func aMissingConnectionIsNoFailure() {
        var failure = KeywordResearchRefreshFailure()
        for code in [KeywordResearchMetricsIssueCode.missingSession, .reconnectRequired, .unsupportedStorefront] {
            failure.add(KeywordResearchMetricsIssue(code: code, message: "Text"), popularity: keyword("one"))
        }

        #expect(failure.isEmpty)
        #expect(!failure.endsPopularity)
    }

    @Test(arguments: [
        KeywordResearchMetricsIssueCode.missingContextApp, .configurationChanged, .offline, .rateLimited
    ])
    func problemsOfTheAccountEndTheRequestsForPopularity(code: KeywordResearchMetricsIssueCode) {
        var failure = KeywordResearchRefreshFailure()
        failure.add(KeywordResearchMetricsIssue(code: code, message: "Text"), popularity: keyword("one"))

        #expect(failure.endsPopularity)
    }

    @Test
    func theMessageGoesWithTheLastKeyword() {
        let first = keyword("one")
        let second = keyword("two")
        var failure = KeywordResearchRefreshFailure()
        failure.add(OpenASOError.rateLimited, check: first)
        failure.add(OpenASOError.unexpectedResponse, popularity: [first, second])

        failure.forget(checks: [first.id], popularity: [first.id])
        #expect(failure.text?.message == "Apple Ads didn't send popularity for “two”.")
        #expect(failure.reasonToEndChecks == nil)

        failure.forget(checks: [], popularity: [second.id])
        #expect(failure == KeywordResearchRefreshFailure())
    }
}
